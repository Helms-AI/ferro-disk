import XCTest
@testable import FerroDiskAcp

final class AiStreamPacerTests: XCTestCase {
    func testAdaptivePacingAndWordBoundarySnapping() {
        var pacer = AiStreamPacer()
        pacer.enqueue("Hello world from Ferro Detective.")
        var chunks: [String] = []
        while pacer.hasPendingOutput {
            let chunk = pacer.drainNextChunk()
            XCTAssertFalse(chunk.isEmpty)
            chunks.append(chunk)
        }
        XCTAssertGreaterThan(chunks.count, 3, "Short text should stream across multiple smooth chunks")
        XCTAssertEqual(chunks.joined(), "Hello world from Ferro Detective.")
    }

    func testLargeBurstCatchesUpQuickly() {
        var pacer = AiStreamPacer()
        let big = String(repeating: "disk cleanup audit ", count: 20) // 380 chars
        pacer.enqueue(big)
        var out = ""
        var ticks = 0
        while pacer.hasPendingOutput && ticks < 40 {
            out += pacer.drainNextChunk()
            ticks += 1
        }
        XCTAssertEqual(out, big)
        XCTAssertLessThan(ticks, 30, "Large burst should catch up smoothly without lagging")
    }

    func testDirectiveLinesNeverFlashDuringPartialStreaming() {
        var pacer = AiStreamPacer()
        pacer.enqueue("Here is what I found.\n")
        pacer.enqueue("FERRO_")
        pacer.enqueue("PROPOSAL:{\"title\":\"Cache\",\"paths\":[\"/tmp/c\"]}\n")
        pacer.enqueue("Done reviewing.")

        var visible = ""
        while pacer.hasPendingOutput {
            visible += pacer.drainNextChunk()
        }
        visible += pacer.flushAll()

        XCTAssertFalse(visible.contains("FERRO_PROPOSAL"))
        XCTAssertFalse(visible.contains("{\"title\""))
        XCTAssertTrue(visible.contains("Here is what I found."))
        XCTAssertTrue(visible.contains("Done reviewing."))
    }

    func testClaudeToolUseStartStopAndToolResultParsing() {
        let startLine = #"{"type":"stream_event","session_id":"s1","event":{"type":"content_block_start","index":2,"content_block":{"type":"tool_use","id":"toolu_123","name":"mcp__ferrodisk-detective__ferro_get_dossier"}}}"#
        let parsedStart = StreamingCliSession.parseStreamingCliLine(startLine, providerId: "claude")
        XCTAssertEqual(parsedStart.sessionId, "s1")
        XCTAssertEqual(parsedStart.blockIndex, 2)
        if case .toolCallStart(let id, let name, _, let status)? = parsedStart.toolEvent {
            XCTAssertEqual(id, "toolu_123")
            XCTAssertEqual(name, "mcp__ferrodisk-detective__ferro_get_dossier")
            XCTAssertEqual(status, .inProgress)
        } else {
            XCTFail("Expected toolCallStart")
        }

        let stopLine = #"{"type":"stream_event","session_id":"s1","event":{"type":"content_block_stop","index":2}}"#
        let parsedStop = StreamingCliSession.parseStreamingCliLine(stopLine, providerId: "claude")
        XCTAssertEqual(parsedStop.blockIndex, 2)
        XCTAssertTrue(parsedStop.isContentBlockStop)

        let resultLine = #"{"type":"user","session_id":"s1","message":{"content":[{"type":"tool_result","tool_use_id":"toolu_123","is_error":false}]}}"#
        let parsedResult = StreamingCliSession.parseStreamingCliLine(resultLine, providerId: "claude")
        XCTAssertEqual(parsedResult.toolEvent, .toolCallEnd(toolCallId: "toolu_123", status: .completed))
    }
}
