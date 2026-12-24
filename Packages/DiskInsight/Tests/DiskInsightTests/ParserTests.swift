import Testing
@testable import DiskInsight

private func run(_ provider: Provider, _ lines: [String]) -> [ParsedOutput] {
    var parser = StreamParser(provider: provider)
    return lines.flatMap { parser.parse($0) }
}

private func claudeDelta(_ text: String) -> String {
    #"{"type":"stream_event","event":{"type":"content_block_delta","delta":{"type":"text_delta","text":"\#(text)"}}}"#
}

private let textStart = #"{"type":"stream_event","event":{"type":"content_block_start","content_block":{"type":"text","text":""}}}"#

@Suite struct ParserTests {
    @Test func claudeStreamsDeltasOnce() {
        let out = run(.claude, [
            #"{"type":"system","subtype":"init"}"#, textStart, claudeDelta("Hel"), claudeDelta("lo"),
            #"{"type":"assistant","message":{"content":[{"type":"text","text":"Hello"}]}}"#,
            #"{"type":"result","is_error":false,"result":"Hello"}"#,
        ])
        #expect(out == [.text("Hel"), .text("lo"), .completed])
    }

    @Test func claudeSeparatesTextBlocks() {
        let out = run(.claude, [textStart, claudeDelta("one"), textStart, claudeDelta("two")])
        #expect(out == [.text("one"), .text("\\n\\n".replacingOccurrences(of: "\\n", with: "\n")), .text("two")])
    }

    @Test func claudeFallsBackToResultAndReportsErrors() {
        #expect(run(.claude, [#"{"type":"result","is_error":false,"result":"Hi"}"#]) == [.text("Hi"), .completed])
        #expect(run(.claude, [#"{"type":"result","is_error":true,"result":"Not logged in"}"#]) == [.failure("Not logged in")])
        #expect(run(.claude, [#"{"type":"result","subtype":"error_during_execution","is_error":true}"#])
            == [.failure("error_during_execution")])
    }

    @Test(arguments: [Provider.claude, .codex])
    func ignoresMalformedAndUnknownLines(provider: Provider) {
        let lines = ["", "not json", "[1,2]", "{\"type\":5}", #"{"type":"mystery"}"#, #"{"type":"stream_event"}"#,
                     #"{"type":"item.completed","item":{"type":"reasoning","text":"hmm"}}"#, "{\"type\":"]
        #expect(run(provider, lines).isEmpty)
    }

    @Test func codexAgentMessages() {
        let out = run(.codex, [
            #"{"type":"thread.started","thread_id":"x"}"#,
            #"{"type":"item.completed","item":{"id":"1","type":"agent_message","text":"A"}}"#,
            #"{"type":"item.completed","item":{"id":"2","item_type":"assistant_message","text":"B"}}"#,
            #"{"type":"turn.completed","usage":{}}"#,
        ])
        #expect(out == [.text("A"), .text("\n\nB"), .completed])
    }

    @Test func codexErrors() {
        let out = run(.codex, [
            #"{"type":"error","message":"unknown variant `xhigh`"}"#,
            #"{"type":"turn.failed","error":{"message":"model not supported"}}"#,
        ])
        #expect(out == [.warning("unknown variant `xhigh`"), .failure("model not supported")])
    }

    @Test func classifiesMessages() {
        #expect(AssistantError.classify("Not logged in · Please run /login", provider: .claude) == .signedOut(.claude))
        #expect(AssistantError.classify("401 Unauthorized", provider: .codex) == .signedOut(.codex))
        #expect(AssistantError.classify("Claude AI usage limit reached|17", provider: .claude) == .usageLimit(.claude))
        #expect(AssistantError.classify("429 Too Many Requests", provider: .codex) == .usageLimit(.codex))
        #expect(AssistantError.classify("unknown variant `xhigh`", provider: .codex) == .failed("unknown variant `xhigh`"))
    }
}
