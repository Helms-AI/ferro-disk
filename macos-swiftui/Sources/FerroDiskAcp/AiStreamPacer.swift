import Foundation

/// Smooths uneven streaming token bursts into a steady, readable visual cadence
/// while holding back incomplete or complete `FERRO_PROPOSAL:` directives so raw
/// JSON never flashes on screen and snaps away.
public struct AiStreamPacer: Sendable {
    private var incomingLineBuffer: String = ""
    private var visibleQueue: [Character] = []
    private var queueCursor: Int = 0

    public init() {}

    public var hasPendingOutput: Bool {
        queueCursor < visibleQueue.count || !incomingLineBuffer.isEmpty
    }

    public var pendingCharacterCount: Int {
        max(0, visibleQueue.count - queueCursor)
    }

    public mutating func reset() {
        incomingLineBuffer = ""
        visibleQueue.removeAll(keepingCapacity: true)
        queueCursor = 0
    }

    public mutating func enqueue(_ delta: String) {
        guard !delta.isEmpty else { return }
        incomingLineBuffer.append(delta)

        // Commit every completed line (filtering directive lines immediately).
        while let nlIdx = incomingLineBuffer.firstIndex(of: "\n") {
            let lineSlice = incomingLineBuffer[..<nlIdx]
            let line = String(lineSlice)
            incomingLineBuffer.removeSubrange(...nlIdx)
            if !Self.isDirectiveLine(line) {
                visibleQueue.append(contentsOf: line)
                visibleQueue.append("\n")
            }
        }

        // Release trailing partial line eagerly when it cannot possibly be a directive prefix.
        if !incomingLineBuffer.isEmpty && !Self.mightBecomeDirectiveLine(incomingLineBuffer) {
            visibleQueue.append(contentsOf: incomingLineBuffer)
            incomingLineBuffer = ""
        }
    }

    /// Drains the next adaptively sized chunk of visible text so short streams
    /// feel fluid and large bursts catch up without noticeable latency.
    public mutating func drainNextChunk() -> String {
        let remaining = visibleQueue.count - queueCursor
        guard remaining > 0 else { return "" }

        var take: Int
        if remaining <= 24 {
            take = min(remaining, 4)
        } else if remaining <= 120 {
            take = min(remaining, max(8, remaining / 6))
        } else {
            take = min(remaining, max(20, remaining / 5))
        }

        // Snap slightly forward to a word boundary or newline to reduce mid-word flicker.
        if take < remaining {
            let upper = min(remaining, take + 4)
            for offset in take..<upper {
                let ch = visibleQueue[queueCursor + offset]
                if ch == " " || ch == "\n" {
                    take = offset + 1
                    break
                }
            }
        }

        let end = queueCursor + take
        let chunk = String(visibleQueue[queueCursor..<end])
        queueCursor = end
        compactIfNeeded()
        return chunk
    }

    /// Flushes all remaining buffered safe text (stripping any directive line).
    public mutating func flushAll() -> String {
        if !incomingLineBuffer.isEmpty {
            if !Self.isDirectiveLine(incomingLineBuffer) {
                visibleQueue.append(contentsOf: incomingLineBuffer)
            }
            incomingLineBuffer = ""
        }
        guard queueCursor < visibleQueue.count else { return "" }
        let rest = String(visibleQueue[queueCursor..<visibleQueue.count])
        visibleQueue.removeAll(keepingCapacity: true)
        queueCursor = 0
        return rest
    }

    private mutating func compactIfNeeded() {
        if queueCursor == visibleQueue.count {
            visibleQueue.removeAll(keepingCapacity: true)
            queueCursor = 0
        } else if queueCursor >= 512 && queueCursor * 2 >= visibleQueue.count {
            visibleQueue.removeFirst(queueCursor)
            queueCursor = 0
        }
    }

    private static func isDirectiveLine(_ line: String) -> Bool {
        line.trimmingCharacters(in: .whitespaces)
            .hasPrefix(AcpProposalParser.directivePrefix)
    }

    private static func mightBecomeDirectiveLine(_ partial: String) -> Bool {
        let trimmed = partial.trimmingCharacters(in: .whitespaces)
        if trimmed.isEmpty { return false }
        let prefix = AcpProposalParser.directivePrefix
        return prefix.hasPrefix(trimmed) || trimmed.hasPrefix(prefix)
    }
}
