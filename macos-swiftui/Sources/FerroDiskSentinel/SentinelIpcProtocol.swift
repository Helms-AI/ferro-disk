import Darwin
import FerroDiskIdentity
import Foundation

// MARK: - Local Unix Domain Socket JSON-RPC 2.0 IPC (0600 Owner-Only)

public struct SentinelDaemonStatus: Codable, Sendable, Equatable {
    public let pid: Int
    public let rssBytes: Int64
    public let cpuPercent: Double
    public let isEnabled: Bool
    public let globalMode: SentinelGlobalMode
    public let serviceStatus: SentinelServiceRegistrationStatus
    public let indexRevision: UInt64
    public let profileCount: Int
    public let enabledProfileCount: Int
    public let pendingProposalCount: Int
    public let headroom: SentinelHeadroomStatus?
    public let recentAnomalies: [SentinelVelocityAnomaly]
    public let uptimeSeconds: Int
    public let pausedReason: String?

    public init(
        pid: Int,
        rssBytes: Int64,
        cpuPercent: Double,
        isEnabled: Bool,
        globalMode: SentinelGlobalMode,
        serviceStatus: SentinelServiceRegistrationStatus,
        indexRevision: UInt64,
        profileCount: Int,
        enabledProfileCount: Int,
        pendingProposalCount: Int,
        headroom: SentinelHeadroomStatus?,
        recentAnomalies: [SentinelVelocityAnomaly],
        uptimeSeconds: Int,
        pausedReason: String?
    ) {
        self.pid = pid
        self.rssBytes = max(0, rssBytes)
        self.cpuPercent = max(0, cpuPercent)
        self.isEnabled = isEnabled
        self.globalMode = globalMode
        self.serviceStatus = serviceStatus
        self.indexRevision = indexRevision
        self.profileCount = profileCount
        self.enabledProfileCount = enabledProfileCount
        self.pendingProposalCount = pendingProposalCount
        self.headroom = headroom
        self.recentAnomalies = recentAnomalies
        self.uptimeSeconds = max(0, uptimeSeconds)
        self.pausedReason = pausedReason
    }
}

public struct SentinelIpcRequest: Codable, Sendable, Equatable {
    public let jsonrpc: String
    public let id: String
    public let method: String
    public let params: [String: String]?

    public init(
        id: String = UUID().uuidString.lowercased(),
        method: String,
        params: [String: String]? = nil
    ) {
        self.jsonrpc = "2.0"
        self.id = id
        self.method = method
        self.params = params
    }
}

public struct SentinelIpcErrorPayload: Codable, Sendable, Equatable {
    public let code: Int
    public let message: String

    public init(code: Int, message: String) {
        self.code = code
        self.message = message
    }
}

private struct IpcResultEnvelope<P: Encodable>: Encodable {
    let jsonrpc: String
    let id: String
    let result: P
}

private struct IpcDecodedEnvelope<R: Decodable>: Decodable {
    let result: R?
    let error: SentinelIpcErrorPayload?
}

public struct SentinelIpcResponse: Sendable {
    public let rawLineData: Data

    public init(rawLineData: Data) {
        self.rawLineData = rawLineData
    }

    public static func success<T: Encodable>(id: String, encodable: T) -> SentinelIpcResponse {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let data = (try? encoder.encode(IpcResultEnvelope(jsonrpc: "2.0", id: id, result: encodable))) ?? Data("{}".utf8)
        return SentinelIpcResponse(rawLineData: data)
    }

    public static func success(id: String, payload: [String: String]) -> SentinelIpcResponse {
        success(id: id, encodable: payload)
    }

    public static func error(id: String, code: Int, message: String) -> SentinelIpcResponse {
        struct ErrorEnvelope: Encodable {
            let jsonrpc: String
            let id: String
            let error: SentinelIpcErrorPayload
        }
        let encoder = JSONEncoder()
        let data = (try? encoder.encode(ErrorEnvelope(
            jsonrpc: "2.0",
            id: id,
            error: SentinelIpcErrorPayload(code: code, message: message)
        ))) ?? Data("{}".utf8)
        return SentinelIpcResponse(rawLineData: data)
    }
}

public enum SentinelIpcError: Error, LocalizedError, Sendable {
    case socketPathTooLong(String)
    case socketBindFailed(Int32)
    case socketConnectFailed(Int32)
    case rpcError(Int, String)
    case invalidResponse

    public var errorDescription: String? {
        switch self {
        case .socketPathTooLong(let p): return "Unix socket path exceeds sun_path limit: \(p)"
        case .socketBindFailed(let err): return "Failed to bind sentinel.sock (errno \(err))"
        case .socketConnectFailed(let err): return "Failed to connect to sentinel.sock (errno \(err))"
        case .rpcError(let code, let msg): return "Sentinel IPC error \(code): \(msg)"
        case .invalidResponse: return "Invalid JSON-RPC response from sentinel daemon"
        }
    }
}

public enum SentinelIpcPaths {
    public static func defaultSocketURL(homeDirectory: String = NSHomeDirectory()) -> URL {
        AppFolders.socket("sentinel.sock", in: SentinelProfileStore.defaultAppSupportDirectory(homeDirectory: homeDirectory))
    }
}

// MARK: - Unix Domain Socket JSON-RPC 2.0 Server

public final class SentinelIpcServer: @unchecked Sendable {
    public typealias Handler = @Sendable (SentinelIpcRequest) async -> SentinelIpcResponse

    public let socketURL: URL
    private let handler: Handler
    private let priority: TaskPriority
    private let lock = NSLock()
    private var listenFd: Int32 = -1
    private var acceptSource: DispatchSourceRead?
    private let queue: DispatchQueue

    public init(
        socketURL: URL = SentinelIpcPaths.defaultSocketURL(),
        priority: TaskPriority = .background,
        handler: @escaping Handler
    ) {
        self.socketURL = socketURL
        self.priority = priority
        self.queue = DispatchQueue(
            label: "ai.helms.ferrodisk.sentinel.ipc",
            qos: priority == .background ? .background : .userInitiated
        )
        self.handler = handler
    }

    public func start() throws {
        stop()
        let dir = socketURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let path = socketURL.path
        _ = unlink(path)

        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        let maxLen = MemoryLayout.size(ofValue: addr.sun_path)
        let utf8 = Array(path.utf8)
        guard utf8.count < maxLen else {
            throw SentinelIpcError.socketPathTooLong(path)
        }
        withUnsafeMutablePointer(to: &addr.sun_path) { ptr in
            ptr.withMemoryRebound(to: UInt8.self, capacity: maxLen) { dst in
                for (i, b) in utf8.enumerated() {
                    dst[i] = b
                }
                dst[utf8.count] = 0
            }
        }

        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else {
            throw SentinelIpcError.socketBindFailed(errno)
        }

        let bindRes = withUnsafePointer(to: &addr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { saPtr in
                Darwin.bind(fd, saPtr, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard bindRes == 0 else {
            let err = errno
            close(fd)
            throw SentinelIpcError.socketBindFailed(err)
        }

        // Strict owner-only 0600 permissions.
        _ = chmod(path, 0o600)

        guard Darwin.listen(fd, 16) == 0 else {
            let err = errno
            close(fd)
            _ = unlink(path)
            throw SentinelIpcError.socketBindFailed(err)
        }

        let source = DispatchSource.makeReadSource(fileDescriptor: fd, queue: queue)
        source.setEventHandler { [weak self] in
            self?.acceptClient(listenFd: fd)
        }
        source.setCancelHandler {
            close(fd)
        }

        lock.lock()
        self.listenFd = fd
        self.acceptSource = source
        lock.unlock()

        source.resume()
    }

    public func stop() {
        lock.lock()
        let src = acceptSource
        acceptSource = nil
        listenFd = -1
        lock.unlock()
        src?.cancel()
        _ = unlink(socketURL.path)
    }

    deinit {
        stop()
    }

    private func acceptClient(listenFd: Int32) {
        let clientFd = Darwin.accept(listenFd, nil, nil)
        guard clientFd >= 0 else { return }
        // macOS refuses this setting once the client has left. Then nobody needs an answer.
        guard Self.ignoreBrokenPipe(clientFd) else {
            close(clientFd)
            return
        }
        let handler = self.handler
        Task.detached(priority: priority) {
            defer { close(clientFd) }
            guard let lineData = Self.readLine(fd: clientFd) else { return }
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            let response: SentinelIpcResponse
            if let req = try? decoder.decode(SentinelIpcRequest.self, from: lineData) {
                response = await handler(req)
            } else {
                response = .error(id: "null", code: -32700, message: "Parse error")
            }
            var out = response.rawLineData
            out.append(0x0A)
            Self.writeAll(fd: clientFd, data: out)
        }
    }

    /// The other side may leave at any time. Report that as a failed write
    /// instead of the SIGPIPE that would end this process.
    fileprivate static func ignoreBrokenPipe(_ fd: Int32) -> Bool {
        var on: Int32 = 1
        return setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size)) == 0
    }

    fileprivate static func readLine(fd: Int32, maxBytes: Int = 262_144) -> Data? {
        var buffer = Data()
        var chunk = [UInt8](repeating: 0, count: 4096)
        while buffer.count < maxBytes {
            let n = Darwin.read(fd, &chunk, chunk.count)
            if n <= 0 { break }
            if let nlIndex = chunk[0..<n].firstIndex(of: 0x0A) {
                buffer.append(contentsOf: chunk[0..<nlIndex])
                return buffer
            }
            buffer.append(contentsOf: chunk[0..<n])
        }
        return buffer.isEmpty ? nil : buffer
    }

    fileprivate static func writeAll(fd: Int32, data: Data) {
        data.withUnsafeBytes { rawBuf in
            guard let base = rawBuf.baseAddress else { return }
            var written = 0
            while written < data.count {
                let n = Darwin.write(fd, base.advanced(by: written), data.count - written)
                if n <= 0 { break }
                written += n
            }
        }
    }
}

// MARK: - Unix Domain Socket JSON-RPC 2.0 Client

public struct SentinelIpcClient: Sendable {
    public let socketURL: URL

    public init(socketURL: URL = SentinelIpcPaths.defaultSocketURL()) {
        self.socketURL = socketURL
    }

    public func call<ResultType: Decodable & Sendable>(
        method: String,
        params: [String: String]? = nil
    ) async throws -> ResultType? {
        let req = SentinelIpcRequest(method: method, params: params)
        let responseData = try await sendRaw(request: req)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let decoded = try decoder.decode(IpcDecodedEnvelope<ResultType>.self, from: responseData)
        if let err = decoded.error {
            throw SentinelIpcError.rpcError(err.code, err.message)
        }
        return decoded.result
    }

    public func isDaemonReachable() async -> Bool {
        let result: [String: String]? = try? await call(method: "sentinel.ping")
        return result?["pong"] == "ok"
    }

    private func sendRaw(request: SentinelIpcRequest) async throws -> Data {
        let url = self.socketURL
        return try await Task.detached(priority: .utility) {
            let path = url.path
            var addr = sockaddr_un()
            addr.sun_family = sa_family_t(AF_UNIX)
            let maxLen = MemoryLayout.size(ofValue: addr.sun_path)
            let utf8 = Array(path.utf8)
            guard utf8.count < maxLen else {
                throw SentinelIpcError.socketPathTooLong(path)
            }
            withUnsafeMutablePointer(to: &addr.sun_path) { ptr in
                ptr.withMemoryRebound(to: UInt8.self, capacity: maxLen) { dst in
                    for (i, b) in utf8.enumerated() {
                        dst[i] = b
                    }
                    dst[utf8.count] = 0
                }
            }

            let fd = socket(AF_UNIX, SOCK_STREAM, 0)
            guard fd >= 0 else {
                throw SentinelIpcError.socketConnectFailed(errno)
            }
            defer { close(fd) }
            guard SentinelIpcServer.ignoreBrokenPipe(fd) else {
                throw SentinelIpcError.socketConnectFailed(errno)
            }

            var timeout = timeval(tv_sec: 3, tv_usec: 0)
            _ = setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
            _ = setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))

            let connRes = withUnsafePointer(to: &addr) { ptr in
                ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { saPtr in
                    Darwin.connect(fd, saPtr, socklen_t(MemoryLayout<sockaddr_un>.size))
                }
            }
            guard connRes == 0 else {
                throw SentinelIpcError.socketConnectFailed(errno)
            }

            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .iso8601
            var payload = try encoder.encode(request)
            payload.append(0x0A)
            SentinelIpcServer.writeAll(fd: fd, data: payload)

            guard let line = SentinelIpcServer.readLine(fd: fd) else {
                throw SentinelIpcError.invalidResponse
            }
            return line
        }.value
    }
}
