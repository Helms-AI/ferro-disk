import FerroDiskIndexing
import FerroDiskScanner
import Foundation

/// Lets AI tools inspect and control the background index service.
enum IndexServiceMcpTool {
    static let name = "ferro_index_service"

    static func definition() -> [String: Any] {
        [
            "name": name,
            "description": "Inspect or control the background disk index service. Actions: status, pause, resume, set_priority (low, balanced or high), rebuild (rescans a volume from the start and can take minutes). It only reads files. Turn the service on in FerroDisk, under Settings > Scanning.",
            "inputSchema": [
                "type": "object",
                "properties": [
                    "action": ["type": "string", "enum": ["status", "pause", "resume", "set_priority", "rebuild"],
                               "description": "Operation (default: status)."],
                    "priority": ["type": "string", "enum": ScanPriority.allCases.map(\.rawValue),
                                 "description": "Needed for action=set_priority."],
                    "volume": ["type": "string", "description": "Volume for action=rebuild (default: the startup disk)."],
                ],
                "additionalProperties": false,
            ],
            "annotations": ["readOnlyHint": false, "destructiveHint": false, "idempotentHint": true, "openWorldHint": false],
        ]
    }

    @MainActor
    static func handle(action: String, priority: String?, volume: String?) async -> (payload: [String: Any], isError: Bool) {
        let client = IndexServiceClient()
        do {
            let status: IndexServiceStatus
            switch action {
            case "", "status": status = try await client.status()
            case "pause": status = try await client.pause()
            case "resume": status = try await client.resume()
            case "rebuild": status = try await client.rebuild(volume: volume)
            case "set_priority":
                guard let level = priority.flatMap(ScanPriority.init(rawValue:)) else { throw IndexServiceError.invalidPriority }
                status = try await client.setPriority(level)
            default: return (["error": "Unknown action: \(action)"], true)
            }
            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .iso8601
            let object = try JSONSerialization.jsonObject(with: encoder.encode(status))
            return (["running": true, "service": object], false)
        } catch {
            return (["running": false, "error": error.localizedDescription], action != "" && action != "status")
        }
    }
}
