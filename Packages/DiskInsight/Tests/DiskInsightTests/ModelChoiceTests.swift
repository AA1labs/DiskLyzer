import Foundation
import Testing
@testable import DiskInsight

private func temporary(_ text: String) throws -> URL {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("models-\(UUID().uuidString).json")
    try Data(text.utf8).write(to: url)
    return url
}

@Suite struct ModelNameTests {
    @Test func acceptsOnlyPlainNames() {
        for name in ["sonnet", "gpt-5.1-codex", "o3", "vendor/model:free", String(repeating: "a", count: 64)] {
            #expect(ModelName.isValid(name), "\(name)")
        }
        for name in ["", "-m", "--sandbox", "a b", "a\n", "a\u{1B}[31m", "a\"b", "é", ".hidden",
                     String(repeating: "a", count: 65)] {
            #expect(!ModelName.isValid(name), "\(name.debugDescription)")
        }
    }

    @Test func claudeModelsAreAliasesWithoutVersions() {
        #expect(ModelName.claudeAliases == ["fable", "opus", "sonnet", "haiku"])
    }
}

@Suite struct CodexModelsTests {
    private func read(_ text: String) throws -> [String] {
        let url = try temporary(text)
        defer { try? FileManager.default.removeItem(at: url) }
        return CodexModels.read(url)
    }

    @Test func listsVisibleValidSlugsInFileOrder() throws {
        let text = #"""
            {"fetched_at":"x","models":[
              {"slug":"made-up-b","visibility":"list","base_instructions":"ignored"},
              {"slug":"made-up-hidden","visibility":"hide"},
              {"slug":"-c","visibility":"list"},
              {"slug":"bad\nname","visibility":"list"},
              {"slug":7,"visibility":"list"},
              {"visibility":"list"},
              "odd",
              {"slug":"made-up-a","visibility":"list"},
              {"slug":"made-up-b","visibility":"list"}
            ]}
            """#
        #expect(try read(text) == ["made-up-b", "made-up-a"])
    }

    @Test func aMissingOrOddFileListsNothing() throws {
        #expect(CodexModels.read(URL(fileURLWithPath: "/nonexistent/models_cache.json")).isEmpty)
        #expect(CodexModels.read(FileManager.default.temporaryDirectory).isEmpty)
        for text in ["", "not json", "[]", #"{"models":{}}"#, #"{"other":1}"#] {
            #expect(try read(text).isEmpty)
        }
    }

    @Test func aFileOverTheCapIsNotRead() throws {
        let entry = #"{"models":[{"slug":"made-up","visibility":"list"}]}"#
        let padding = String(repeating: " ", count: CodexModels.maxBytes - entry.utf8.count)
        #expect(try read(entry + padding) == ["made-up"])
        #expect(try read(entry + padding + " ").isEmpty)
    }

    @Test func looksOnlyForTheModelCache() {
        let url = CodexModels.file(home: URL(fileURLWithPath: "/Users/example"))
        #expect(url.path == "/Users/example/.codex/models_cache.json")
    }
}

@Suite struct ModelArgumentTests {
    private let claude = ["--safe-mode", "--restricted", "--strict-mcp-config", "--tools", "",
                          "--no-session-persistence", "--output-format", "stream-json",
                          "--include-partial-messages", "--verbose"]
    private let codex = ["--json", "--sandbox", "read-only", "--skip-git-repo-check", "-c", "mcp_servers={}", "-"]

    @Test func defaultPassesNoModel() {
        #expect(AssistantClient.arguments(for: .claude, lookInside: nil, model: nil) == ["-p"] + claude)
        #expect(AssistantClient.arguments(for: .codex, lookInside: nil, model: nil) == ["exec"] + codex)
    }

    @Test func aChosenModelIsAddedAndNothingElseChanges() {
        #expect(AssistantClient.arguments(for: .claude, lookInside: nil, model: "sonnet")
            == ["-p", "--model", "sonnet"] + claude)
        #expect(AssistantClient.arguments(for: .codex, lookInside: nil, model: "made-up-a")
            == ["exec", "-m", "made-up-a"] + codex)
        let folder = URL(fileURLWithPath: "/tmp/f", isDirectory: true)
        let plain = AssistantClient.arguments(for: .claude, lookInside: folder, model: nil)
        #expect(AssistantClient.arguments(for: .claude, lookInside: folder, model: "opus")
            == ["-p", "--model", "opus"] + plain.dropFirst())
    }

    @Test func aNameThatCouldBeAnOptionIsNeverPassed() {
        #expect(AssistantClient.arguments(for: .codex, lookInside: nil, model: "--full-auto") == ["exec"] + codex)
    }

    @Test func theModelReachesTheCLI() async throws {
        let fake = try FakeCLI("printf '%s\\0' \"$@\" > \"$D/args\"\ncat > /dev/null\n\(claudeSuccess)")
        defer { fake.remove() }
        let client = AssistantClient(overrides: [.claude: fake.script.path])
        for try await _ in client.ask(.claude, prompt: "p", lookInside: nil, model: "haiku") {}
        #expect(try fake.read("args").hasPrefix("-p\0--model\0haiku\0--safe-mode\0"))
    }
}

@Suite struct ModelErrorTests {
    @Test func aRefusedModelSaysSo() {
        let messages: [(Provider, String)] = [
            (.claude, "There's an issue with the selected model (opus). It may not exist or you may not have "
                + "access to it. Run --model to pick a different model."),
            (.codex, "The 'made-up' model is not supported when using Codex with a ChatGPT account."),
            (.codex, #"{"error":{"code":"model_not_found"}}"#),
        ]
        for (provider, message) in messages {
            #expect(AssistantError.classify(message, provider: provider, choseModel: true) == .modelRefused(provider))
            // With the default model there is no other one to suggest, so the CLI's words are kept.
            #expect(AssistantError.classify(message, provider: provider) == .failed(message))
        }
        #expect(AssistantError.modelRefused(.codex).errorDescription
            == "Codex could not use this model. Choose another one.")
    }

    @Test func otherErrorsKeepTheirMeaning() {
        #expect(AssistantError.classify("Please run /login", provider: .claude, choseModel: true)
            == .signedOut(.claude))
        #expect(AssistantError.classify("usage limit", provider: .codex, choseModel: true) == .usageLimit(.codex))
        #expect(AssistantError.classify("the model crashed", provider: .codex, choseModel: true)
            == .failed("the model crashed"))
    }
}
