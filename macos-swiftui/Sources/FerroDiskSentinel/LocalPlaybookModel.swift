import Foundation

public protocol PlaybookModel: Sendable {
    var name: String { get }
    /// Returns one JSON object that should follow `schema`.
    func reply(system: String, user: String, schema: Data) async throws -> String
}

public enum PlaybookModelError: Error, Equatable, Sendable, LocalizedError {
    case notRunning
    case noSuitableModel
    case failed(String)

    public var errorDescription: String? {
        switch self {
        case .notRunning: return "Ollama is not running on this Mac."
        case .noSuitableModel: return "Ollama has no local model that can write a playbook."
        case .failed(let reason): return "The model failed: \(reason)"
        }
    }
}

/// An Ollama model that runs on this Mac. Ollama can also list cloud models,
/// so those are left out, and requests cannot use a proxy or be redirected.
public struct LocalPlaybookModel: PlaybookModel {
    struct Listing: Decodable {
        struct Model: Decodable {
            let name: String
            let size: Int64?
            let remoteHost: String?
            let remoteModel: String?
            let capabilities: [String]?

            enum CodingKeys: String, CodingKey {
                case name, size, capabilities
                case remoteHost = "remote_host"
                case remoteModel = "remote_model"
            }
        }
        let models: [Model]
    }

    private struct ChatReply: Decodable {
        struct Message: Decodable { let content: String }
        let message: Message
        let doneReason: String?

        enum CodingKeys: String, CodingKey {
            case message
            case doneReason = "done_reason"
        }
    }

    private static let server = URL(string: "http://127.0.0.1:11434")!

    public let name: String

    /// Uses `preferred` if it is installed and local. Otherwise takes the
    /// largest model that fits in 40% of memory: small ones write poor plans.
    public static func find(
        preferred: String? = ProcessInfo.processInfo.environment["FERRODISK_PLAYBOOK_MODEL"]
    ) async throws -> LocalPlaybookModel {
        let models = try await listing()
        let limit = Int64(Double(ProcessInfo.processInfo.physicalMemory) * 0.4)
        guard let name = choose(from: models, preferred: preferred, sizeLimit: limit) else {
            throw PlaybookModelError.noSuitableModel
        }
        return LocalPlaybookModel(name: name)
    }

    /// Local models by name, largest first.
    public static func installed() async throws -> [String] {
        localOnly(try await listing()).sorted { ($0.size ?? 0, $1.name) > ($1.size ?? 0, $0.name) }.map(\.name)
    }

    private static func listing() async throws -> [Listing.Model] {
        var request = URLRequest(url: server.appendingPathComponent("api/tags"))
        request.timeoutInterval = 3
        guard let (data, _) = try? await send(request),
              let listing = try? JSONDecoder().decode(Listing.self, from: data) else {
            throw PlaybookModelError.notRunning
        }
        return listing.models
    }

    private static func localOnly(_ models: [Listing.Model]) -> [Listing.Model] {
        models.filter { model in
            model.remoteHost == nil && model.remoteModel == nil && !model.name.hasSuffix("cloud")
                && (model.size ?? 0) > 0 && model.capabilities?.contains("completion") != false
        }
    }

    static func choose(from models: [Listing.Model], preferred: String?, sizeLimit: Int64) -> String? {
        let local = localOnly(models)
        if let preferred, !preferred.isEmpty { return local.first { $0.name == preferred }?.name }
        return local.filter { ($0.size ?? 0) <= sizeLimit }
            .max { ($0.size ?? 0, $1.name) < ($1.size ?? 0, $0.name) }?.name
    }

    public func reply(system: String, user: String, schema: Data) async throws -> String {
        let body: [String: Any] = [
            "model": name, "stream": false, "think": false, "keep_alive": "1m",
            "format": try JSONSerialization.jsonObject(with: schema),
            "options": ["temperature": 0, "num_ctx": 16_384, "num_predict": 6_000],
            "messages": [["role": "system", "content": system], ["role": "user", "content": user]],
        ]
        var request = URLRequest(url: Self.server.appendingPathComponent("api/chat"))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        request.timeoutInterval = 180
        let (data, status): (Data, Int)
        do { (data, status) = try await Self.send(request) } catch {
            throw PlaybookModelError.failed(error.localizedDescription)
        }
        guard status == 200, let reply = try? JSONDecoder().decode(ChatReply.self, from: data) else {
            throw PlaybookModelError.failed("status \(status)")
        }
        guard reply.doneReason != "length" else { throw PlaybookModelError.failed("its answer was cut off") }
        return reply.message.content
    }

    private static func send(_ request: URLRequest) async throws -> (Data, Int) {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.connectionProxyDictionary = [:]
        let session = URLSession(configuration: configuration, delegate: RedirectRefuser(), delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }
        let (data, response) = try await session.data(for: request)
        return (data, (response as? HTTPURLResponse)?.statusCode ?? 0)
    }
}

private final class RedirectRefuser: NSObject, URLSessionTaskDelegate {
    func urlSession(
        _ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void
    ) {
        completionHandler(nil)
    }
}
