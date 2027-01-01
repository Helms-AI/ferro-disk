import Darwin
import FerroDiskIndexing
import FerroDiskScanner
import FerroDiskSentinel
import Foundation

private let usage = """
ferrodisk-indexer: keeps FerroDisk's disk index up to date. It only reads your files.

  serve                          Run the service (macOS starts this for you)
  status [--json]                Show what the service is doing
  pause | resume                 Stop or continue indexing
  priority low|balanced|high     Set how hard it works
  rebuild [volume]               Scan a volume again from the start
  save                           Write current results to disk now

  --directory <path>             Use another data folder, for testing
"""

private func serve(_ paths: IndexServicePaths) async {
    // A second copy must not take the first one's socket.
    if (try? await IndexServiceClient(paths: paths).status()) != nil {
        fputs("ferrodisk-indexer: the service is already running\n", stderr)
        return
    }
    let contents = Bundle.main.executableURL?.deletingLastPathComponent().deletingLastPathComponent()
    let service = IndexService(paths: paths, build: contents.flatMap { IndexServiceBuild.identifier(inContents: $0) })
    let server = SentinelIpcServer(socketURL: paths.socket, priority: .userInitiated) { await service.handle($0) }
    do {
        try server.start()
    } catch {
        fputs("ferrodisk-indexer: could not open \(paths.socket.path): \(error.localizedDescription)\n", stderr)
        exit(1)
    }
    signal(SIGTERM, SIG_IGN)
    signal(SIGINT, SIG_IGN)
    let sources = [SIGTERM, SIGINT].map { DispatchSource.makeSignalSource(signal: $0, queue: .global()) }
    let stopped = AsyncStream<Void> { continuation in
        for source in sources {
            source.setEventHandler { continuation.finish() }
            source.resume()
        }
    }
    let (asked, finish) = AsyncStream<Bool>.makeStream()
    let work = Task.detached(priority: .utility) {
        await service.run()
        finish.yield(false)
    }
    let listener = Task.detached {
        for await _ in stopped {}
        finish.yield(true)
    }
    var wasAsked = true
    for await value in asked {
        wasAsked = value
        break
    }
    // Keeps the signal sources alive until here. Without this, no signal arrives.
    sources.forEach { $0.cancel() }
    listener.cancel()
    work.cancel()
    await work.value
    server.stop()
    await service.shutDown()
    // launchd starts the helper again after a failure, but not after a normal stop.
    if !wasAsked { exit(EX_TEMPFAIL) }
}

private func show(_ status: IndexServiceStatus, asJSON: Bool) throws {
    if asJSON {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        print(String(decoding: try encoder.encode(status), as: UTF8.self))
        return
    }
    let uptime = max(1, Date().timeIntervalSince(status.startedAt))
    print("State      \(status.state.label)")
    print("Priority   \(status.settings.priority.label)")
    print(String(format: "CPU        %.1f%% of one core on average", status.cpuSeconds / uptime * 100))
    print("Memory     \(MangoByteFormat.format(status.residentBytes))")
    print("Process    \(status.pid), version \(status.version)")
    for volume in status.volumes {
        let progress = volume.checkProgress.map { String(format: ", checking folders %.1f%%", $0 * 100) } ?? ""
        let work = volume.isBuilding ? ", first scan" : volume.isCatchingUp ? ", catching up" : progress
        print("Volume     \(volume.rootPath): \(volume.totalFiles.formatted()) files\(work)")
    }
}

private func control(_ arguments: [String], _ paths: IndexServicePaths) async throws {
    let client = IndexServiceClient(paths: paths)
    let value = arguments.dropFirst().first { !$0.hasPrefix("--") }
    let status: IndexServiceStatus
    switch arguments[0] {
    case "status": status = try await client.status()
    case "pause": status = try await client.pause()
    case "resume": status = try await client.resume()
    case "save": status = try await client.save()
    case "rebuild": status = try await client.rebuild(volume: value)
    case "priority":
        guard let priority = value.flatMap(ScanPriority.init(rawValue:)) else { throw IndexServiceError.invalidPriority }
        status = try await client.setPriority(priority)
    default:
        fputs(usage + "\n", stderr)
        exit(2)
    }
    try show(status, asJSON: arguments.contains("--json"))
}

var arguments = Array(CommandLine.arguments.dropFirst())
var paths = IndexServicePaths()
if let option = arguments.firstIndex(of: "--directory"), option + 1 < arguments.count {
    paths = IndexServicePaths(directory: URL(fileURLWithPath: arguments[option + 1], isDirectory: true))
    arguments.removeSubrange(option...(option + 1))
}
switch arguments.first {
case nil, "help", "--help", "-h": print(usage)
case "--version": print("ferrodisk-indexer \(IndexService.version)")
case "serve": await serve(paths)
default:
    do {
        try await control(arguments, paths)
    } catch SentinelIpcError.socketConnectFailed {
        fputs("The index service is not running. Turn it on in FerroDisk, under Settings > Scanning.\n", stderr)
        exit(1)
    } catch {
        fputs("\(error.localizedDescription)\n", stderr)
        exit(1)
    }
}
