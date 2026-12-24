import Darwin
import Foundation
import Testing
@testable import DiskInsight

private struct Outcome { var text = ""; var finished = 0; var error: AssistantError? }

private func collect(_ fake: FakeCLI, _ provider: Provider = .claude, prompt: String = "p",
                     lookInside: URL? = nil, idle: Duration = .seconds(20)) async -> Outcome {
    let client = AssistantClient(overrides: [provider: fake.script.path], idleTimeout: idle)
    var outcome = Outcome()
    do {
        for try await event in client.ask(provider, prompt: prompt, lookInside: lookInside) {
            switch event {
            case .text(let text): outcome.text += text
            case .finished: outcome.finished += 1
            }
        }
    } catch let error as AssistantError {
        outcome.error = error
    } catch {
        Issue.record(error)
    }
    return outcome
}

private func gone(_ pid: pid_t) async -> Bool {
    for _ in 0..<100 {
        if kill(pid, 0) != 0 { return true }
        try? await Task.sleep(for: .milliseconds(30))
    }
    return false
}

private let record = #"""
printf '%s\0' "$@" > "$D/args"
cat > "$D/stdin"
pwd > "$D/cwd"
env > "$D/env"
"""#

private let claudeBase = ["-p", "--safe-mode", "--restricted", "--strict-mcp-config", "--tools"]
private let claudeTail = ["--no-session-persistence", "--output-format", "stream-json", "--include-partial-messages", "--verbose"]

@Suite(.timeLimit(.minutes(1))) struct ClientTests {
    private func arguments(_ fake: FakeCLI) throws -> [String] {
        Array(try fake.read("args").split(separator: "\0", omittingEmptySubsequences: false).map(String.init).dropLast())
    }

    @Test func claudeArgumentsStdinFolderAndStreaming() async throws {
        let final = line(#"{"type":"assistant","message":{"content":[{"type":"text","text":"Hello world"}]}}"#)
        let fake = try FakeCLI([record, delta("Hello "), delta("world"), final, claudeSuccess].joined(separator: "\n"))
        defer { fake.remove() }
        let prompt = "line one\nline \"two\" $(x) 😀"
        let outcome = await collect(fake, prompt: prompt)
        #expect(outcome.text == "Hello world" && outcome.finished == 1 && outcome.error == nil)
        #expect(try arguments(fake) == claudeBase + [""] + claudeTail)
        #expect(try fake.read("stdin") == prompt)
        let cwd = try fake.read("cwd").trimmingCharacters(in: .newlines)
        #expect(cwd.contains("disklyzer-ask-"))
        #expect(!FileManager.default.fileExists(atPath: cwd))
        #expect(!(try fake.read("env")).split(separator: "\n").contains { $0.hasPrefix("CLAUDECODE=") || $0.hasPrefix("CLAUDE_CODE_") })
    }

    @Test func claudeLookInsideArguments() async throws {
        let fake = try FakeCLI([record, claudeSuccess].joined(separator: "\n"))
        defer { fake.remove() }
        _ = await collect(fake, lookInside: URL(fileURLWithPath: "/tmp/some folder", isDirectory: true))
        let tools = "Read,Glob,Grep"
        #expect(try arguments(fake) == claudeBase + [tools] + claudeTail + ["--allowedTools", tools, "--add-dir", "/tmp/some folder"])
    }

    @Test func codexArgumentsIgnoreLookInside() async throws {
        let answer = line(#"{"type":"item.completed","item":{"type":"agent_message","text":"Verdict: Safe"}}"#)
        let fake = try FakeCLI([record, answer, line(#"{"type":"turn.completed"}"#)].joined(separator: "\n"))
        defer { fake.remove() }
        let outcome = await collect(fake, .codex, lookInside: URL(fileURLWithPath: "/tmp"))
        #expect(outcome.text == "Verdict: Safe" && outcome.finished == 1)
        #expect(try arguments(fake) == ["exec", "--json", "--sandbox", "read-only", "--skip-git-repo-check", "-c", "mcp_servers={}", "-"])
    }

    @Test func largeStderrAndLargePromptDoNotDeadlock() async throws {
        let noise = "dd if=/dev/zero bs=1024 count=1024 2>/dev/null | tr '\\0' 'e' >&2"
        let fake = try FakeCLI([noise, "cat > \"$D/stdin\"", delta("ok"), claudeSuccess].joined(separator: "\n"))
        defer { fake.remove() }
        let prompt = String(repeating: "x", count: 1_000_000)
        let outcome = await collect(fake, prompt: prompt)
        #expect(outcome.text == "ok" && outcome.finished == 1)
        #expect(try fake.read("stdin").count == prompt.count)
    }

    @Test func childThatNeverReadsStdinIsNotFatal() async throws {
        let fake = try FakeCLI("echo nope >&2\nexit 1")
        defer { fake.remove() }
        let outcome = await collect(fake, prompt: String(repeating: "x", count: 1_000_000))
        #expect(outcome.error == .failed("nope"))
    }

    @Test func nonZeroExitKeepsPartialText() async throws {
        let fake = try FakeCLI([delta("partial"), "echo 'it broke' >&2", "exit 3"].joined(separator: "\n"))
        defer { fake.remove() }
        let outcome = await collect(fake)
        #expect(outcome.text == "partial" && outcome.finished == 0)
        #expect(outcome.error == .failed("it broke"))
    }

    @Test func silentExitsAreErrors() async throws {
        for (body, expected) in [("exit 7", "status 7"), ("exit 0", "before finishing"), ("kill -9 $$", "signal 9")] {
            let fake = try FakeCLI(body)
            defer { fake.remove() }
            let outcome = await collect(fake)
            #expect(outcome.error?.errorDescription?.contains(expected) == true)
        }
    }

    @Test func lastLineWithoutNewlineIsRead() async throws {
        let fake = try FakeCLI(#"printf '%s' '{"type":"result","is_error":false,"result":"tail"}'"#)
        defer { fake.remove() }
        let outcome = await collect(fake)
        #expect(outcome.text == "tail" && outcome.finished == 1)
    }

    @Test func idleTimeoutKillsTheWholeProcessGroup() async throws {
        let body = "sleep 30 &\necho $! > \"$D/child\"\necho $$ > \"$D/pid\"\n\(delta("part"))\nwait"
        let fake = try FakeCLI(body)
        defer { fake.remove() }
        let outcome = await collect(fake, idle: .seconds(6))
        #expect(outcome.text == "part" && outcome.error == .timedOut)
        for name in ["pid", "child"] {
            let pid = try #require(pid_t(try fake.read(name).trimmingCharacters(in: .newlines)))
            #expect(await gone(pid))
        }
    }

    @Test func leftoverGrandchildDoesNotHoldTheStreamOpen() async throws {
        let body = "sleep 30 &\necho $! > \"$D/child\"\n\(claudeSuccess)"
        let fake = try FakeCLI(body)
        defer { fake.remove() }
        let outcome = await collect(fake)
        #expect(outcome.finished == 1 && outcome.error == nil)
        let pid = try #require(pid_t(try fake.read("child").trimmingCharacters(in: .newlines)))
        #expect(await gone(pid))
    }

    @Test func cancellingKillsTheChild() async throws {
        let fake = try FakeCLI("echo $$ > \"$D/pid\"\n\(delta("go"))\nsleep 30")
        defer { fake.remove() }
        let client = AssistantClient(overrides: [.claude: fake.script.path])
        let (started, signal) = AsyncStream.makeStream(of: Void.self)
        let task = Task {
            for try await _ in client.ask(.claude, prompt: "p", lookInside: nil) { signal.yield() }
        }
        for await _ in started { break }
        task.cancel()
        let pid = try #require(pid_t(try fake.read("pid").trimmingCharacters(in: .newlines)))
        #expect(await gone(pid))
    }

    @Test func waitingAfterACancelReturnsOnlyWhenTheChildIsGone() async throws {
        let fake = try FakeCLI("trap '' TERM\necho $$ > \"$D/pid\"\n\(delta("go"))\nsleep 30")
        defer { fake.remove() }
        let client = AssistantClient(overrides: [.claude: fake.script.path])
        let (started, signal) = AsyncStream.makeStream(of: Void.self)
        let task = Task {
            for try await _ in client.ask(.claude, prompt: "p", lookInside: nil) { signal.yield() }
        }
        for await _ in started { break }
        task.cancel()
        await client.waitUntilStopped()
        let pid = try #require(pid_t(try fake.read("pid").trimmingCharacters(in: .newlines)))
        #expect(kill(pid, 0) != 0)
    }

    @Test func waitingWithNothingRunningReturns() async {
        await AssistantClient().waitUntilStopped()
    }

    @Test func missingCLI() async {
        let client = AssistantClient(overrides: [.codex: "/nonexistent/codex"])
        await #expect(throws: AssistantError.notInstalled(.codex)) {
            for try await _ in client.ask(.codex, prompt: "p", lookInside: nil) {}
        }
    }

    @Test func unstartableCLIReportsWhy() async throws {
        let fake = try FakeCLI("")
        defer { fake.remove() }
        try "#!/nonexistent/interpreter\n".write(to: fake.script, atomically: false, encoding: .utf8)
        let outcome = await collect(fake)
        #expect(outcome.error?.errorDescription?.contains("Could not start") == true)
    }

    @Test func loginAndLimitMessages() async throws {
        let login = line(#"{"type":"result","is_error":true,"result":"Invalid API key · Please run /login"}"#)
        let limit = "echo 'You have hit your usage limit.' >&2\nexit 1"
        let broken = "echo 'unknown variant `xhigh`' >&2\nexit 1".replacingOccurrences(of: "`", with: "\\`")
        let cases: [(String, Provider, AssistantError)] = [
            (login + "\nexit 1", .claude, .signedOut(.claude)),
            (limit, .codex, .usageLimit(.codex)),
        ]
        for (body, provider, expected) in cases {
            let fake = try FakeCLI(body)
            defer { fake.remove() }
            #expect(await collect(fake, provider).error == expected)
        }
        let fake = try FakeCLI(broken)
        defer { fake.remove() }
        #expect(await collect(fake, .codex).error?.errorDescription?.contains("xhigh") == true)
    }
}
