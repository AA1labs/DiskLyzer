import Foundation
import os

public struct AssistantClient: Sendable {
    private let overrides: [Provider: String]
    private let idleTimeout: Duration
    private let running = RunningCLIs()

    public init(overrides: [Provider: String] = [:], idleTimeout: Duration = .seconds(180)) {
        self.overrides = overrides
        self.idleTimeout = idleTimeout
    }

    public func locate(_ provider: Provider) -> URL? {
        guard let path = overrides[provider] else { return locator.locate(provider) }
        let url = URL(fileURLWithPath: path)
        return CLILocator.isProgram(url) ? url : nil
    }

    /// Cancelling the task that reads the stream stops the CLI.
    /// With no model, the CLI uses the one it is set to use.
    public func ask(_ provider: Provider, prompt: String, lookInside: URL?,
                    model: String? = nil) -> AsyncThrowingStream<AnswerEvent, Error> {
        let (stream, continuation) = AsyncThrowingStream.makeStream(of: AnswerEvent.self, throwing: Error.self)
        guard let executable = locate(provider) else {
            continuation.finish(throwing: AssistantError.notInstalled(provider))
            return stream
        }
        let cancel = CancelFlag()
        continuation.onTermination = { _ in cancel.set() }
        let request = Request(provider: provider, executable: executable, prompt: prompt,
                              arguments: Self.arguments(for: provider, lookInside: lookInside, model: model),
                              path: locator.childPath(for: executable), choseModel: model != nil)
        let timeout = idleTimeout
        let running = running
        running.add(1)
        // A dedicated thread, because serving the process blocks.
        Thread.detachNewThread {
            defer { running.add(-1) }
            do {
                try Self.run(request, idleTimeout: timeout, cancel: cancel) { continuation.yield(.text($0)) }
                continuation.yield(.finished)
                continuation.finish()
            } catch {
                continuation.finish(throwing: error)
            }
        }
        return stream
    }

    /// Returns once every CLI started by this client is gone. Cancel the reading tasks first.
    public func waitUntilStopped() async {
        while running.count > 0 {
            try? await Task.sleep(for: .milliseconds(20))
        }
    }

    private var locator: CLILocator {
        CLILocator(home: FileManager.default.homeDirectoryForCurrentUser.path)
    }

    static func arguments(for provider: Provider, lookInside: URL?, model: String? = nil) -> [String] {
        let chosen = model.flatMap { ModelName.isValid($0) ? $0 : nil }
        if provider == .codex {
            // The empty table replaces the user's MCP servers, which act outside the sandbox.
            return ["exec"] + (chosen.map { ["-m", $0] } ?? []) + ["--json", "--sandbox", "read-only", "--skip-git-repo-check",
                    "-c", "mcp_servers={}", "-"]
        }
        let tools = lookInside == nil ? "" : "Read,Glob,Grep"
        let base = ["-p"] + (chosen.map { ["--model", $0] } ?? []) + ["--safe-mode", "--restricted", "--strict-mcp-config", "--tools", tools,
                    "--no-session-persistence", "--output-format", "stream-json", "--include-partial-messages", "--verbose"]
        guard let folder = lookInside else { return base }
        return base + ["--allowedTools", tools, "--add-dir", folder.path]
    }

    private struct Request: Sendable {
        let provider: Provider
        let executable: URL
        let prompt: String
        let arguments: [String]
        let path: String
        let choseModel: Bool
    }

    private static func run(_ request: Request, idleTimeout: Duration, cancel: CancelFlag,
                            onText: (String) -> Void) throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("disklyzer-ask-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false,
                                                attributes: [.posixPermissions: 0o700])
        defer { remove(folder) }

        var environment = CLILocator.childEnvironment(base: ProcessInfo.processInfo.environment, path: request.path)
        environment["PWD"] = folder.path
        let child: ChildProcess
        do {
            child = try ChildProcess(executable: request.executable.path, arguments: request.arguments,
                                     environment: environment, folder: folder.path)
        } catch let error as SpawnError {
            throw AssistantError.failed("Could not start \(request.executable.path): \(error.message)")
        }

        var parser = StreamParser(provider: request.provider)
        var answer = Answer()
        var process = CLIProcess(child: child, input: Data(request.prompt.utf8), idleTimeout: idleTimeout, cancel: cancel)
        let outcome = process.run { line in
            for output in parser.parse(line) {
                if case .text(let text) = output { onText(text) }
                answer.record(output)
            }
        }
        if let error = answer.error(for: outcome, provider: request.provider, choseModel: request.choseModel) { throw error }
    }

    private static func remove(_ folder: URL) {
        do {
            try FileManager.default.removeItem(at: folder)
        } catch {
            Logger(subsystem: "com.aa1labs.disklyzer", category: "assistant")
                .error("Could not remove temporary folder: \(error.localizedDescription)")
        }
    }

    /// What the CLI said about how the answer ended.
    private struct Answer {
        var completed = false
        var failure: String?
        var warning: String?

        mutating func record(_ output: ParsedOutput) {
            switch output {
            case .text: break
            case .completed: completed = true
            case .warning(let message): warning = message
            case .failure(let message): failure = message
            }
        }

        func error(for outcome: CLIOutcome, provider: Provider, choseModel: Bool) -> Error? {
            if outcome.end == .cancelled { return CancellationError() }
            if outcome.end == .timedOut { return AssistantError.timedOut }
            if let failure { return AssistantError.classify(failure, provider: provider, choseModel: choseModel) }
            if outcome.end == .exited(0) && completed { return nil }
            let stderr = outcome.errorText.trimmingCharacters(in: .whitespacesAndNewlines)
            let message = warning ?? (stderr.isEmpty ? nil : stderr)
            return AssistantError.classify(message ?? describe(outcome.end, provider), provider: provider,
                                           choseModel: choseModel)
        }

        private func describe(_ end: CLIOutcome.End, _ provider: Provider) -> String {
            switch end {
            case .exited(0): "\(provider.label) stopped before finishing its answer."
            case .exited(let status): "\(provider.label) exited with status \(status)."
            case .signalled(let signal): "\(provider.label) was stopped by signal \(signal)."
            case .timedOut, .cancelled: "\(provider.label) was stopped."
            }
        }
    }
}
