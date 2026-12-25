import DiskInsight
import Foundation
import Testing
@testable import DiskLyzer

/// What was handed to the made-up assistant.
private final class Asked: @unchecked Sendable {
    private let lock = NSLock()
    private var list: [(Provider, String?)] = []
    var models: [String?] { lock.withLock { list.map(\.1) } }
    var providers: [Provider] { lock.withLock { list.map(\.0) } }

    var function: AskFunction {
        { provider, _, _, model in
            self.lock.withLock { self.list.append((provider, model)) }
            return AsyncThrowingStream { continuation in
                continuation.yield(.text("Verdict: Safe"))
                continuation.yield(.finished)
                continuation.finish()
            }
        }
    }
}

private func freshDefaults() -> UserDefaults {
    UserDefaults(suiteName: "disklyzer-models-\(UUID().uuidString)")!
}

@MainActor private func made(_ defaults: UserDefaults, _ asked: Asked = Asked(),
                             codex: [String] = ["made-up-a", "made-up-b"]) -> AskModel {
    AskModel(run: asked.function, defaults: defaults, codexSource: { codex })
}

@MainActor private func draft(_ model: AskModel) -> Draft {
    model.draft("q", node: 0, lookInside: nil) { history in "\(history.count)" }
}

@Suite @MainActor struct ModelChoiceTests {
    @Test func startsOnTheDefault() {
        let model = made(freshDefaults())
        #expect(model.choice == ModelChoice(.claude) && model.choice.label == "Claude")
        #expect(draft(model).model == nil)
    }

    @Test func labelsNameTheChoice() {
        #expect(ModelChoice(.claude, "sonnet").label == "Claude Sonnet")
        #expect(ModelChoice(.codex).label == "Codex")
        #expect(ModelChoice(.codex, "made-up-a").label == "Codex made-up-a")
        let long = ModelChoice(.codex, String(repeating: "x", count: 60))
        #expect(long.shortLabel.count <= 28 && long.label.count > 60)
    }

    @Test func rememberedPerProvider() {
        let defaults = freshDefaults()
        let model = made(defaults)
        model.choose(ModelChoice(.claude, "opus"))
        model.choose(ModelChoice(.codex, "made-up-b"))
        let again = made(defaults)
        #expect(again.choice == ModelChoice(.codex, "made-up-b"))
        again.provider = .claude
        #expect(again.choice == ModelChoice(.claude, "opus"))
        again.choose(ModelChoice(.claude))
        #expect(made(defaults).choice == ModelChoice(.claude))
    }

    @Test func aBadRememberedNameIsIgnored() {
        let defaults = freshDefaults()
        defaults.set("--full-auto", forKey: "askModel.claude")
        #expect(made(defaults).choice == ModelChoice(.claude))
    }

    @Test func aRememberedModelNoLongerListedStays() async {
        let defaults = freshDefaults()
        defaults.set("codex", forKey: "askProvider")
        defaults.set("made-up-old", forKey: "askModel.codex")
        let model = made(defaults)
        await model.refreshCodexModels()
        #expect(model.choice == ModelChoice(.codex, "made-up-old"))
        #expect(model.choices(for: .codex).map(\.model) == [nil, "made-up-a", "made-up-b", "made-up-old"])
        #expect(model.choices(for: .claude).map(\.model) == [nil, "fable", "opus", "sonnet", "haiku"])
    }

    @Test func codexListsOnlyDefaultWhenNothingWasFound() async {
        let model = made(freshDefaults(), codex: [])
        await model.refreshCodexModels()
        #expect(model.choices(for: .codex) == [ModelChoice(.codex)])
    }

    @Test func whatWasChosenWhenAskedIsSent() async {
        let asked = Asked()
        let model = made(freshDefaults(), asked)
        model.choose(ModelChoice(.claude, "haiku"))
        let held = draft(model)
        model.choose(ModelChoice(.claude, "opus"))
        model.send(held)
        await model.task?.value
        #expect(asked.models == ["haiku"])
        #expect(model.turns[0]?.first?.choice.label == "Claude Haiku")
    }

    @Test func historyStaysPerProviderAcrossModels() async {
        let model = made(freshDefaults())
        model.send(draft(model))
        await model.task?.value
        model.choose(ModelChoice(.claude, "opus"))
        #expect(draft(model).prompt == "1")
        model.choose(ModelChoice(.codex))
        #expect(draft(model).prompt == "0")
    }

    @Test func anyCodexModelNeedsConsent() async {
        let asked = Asked()
        let model = made(freshDefaults(), asked)
        model.choose(ModelChoice(.codex, "made-up-a"))
        model.send(draft(model))
        #expect(model.needsCodexConsent && asked.models.isEmpty)
        model.giveCodexConsent()
        await model.task?.value
        #expect(asked.providers == [.codex] && asked.models == ["made-up-a"])
    }
}
