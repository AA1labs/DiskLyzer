import DiskEngine
import DiskInsight
import Foundation
import Observation

/// Provider, prompt, folder that may be read and the chosen model, nil for the CLI's own.
typealias AskFunction = @Sendable (Provider, String, URL?, String?) -> AsyncThrowingStream<AnswerEvent, Error>

/// One question and its answer. The answer is advice: nothing in the app acts on it.
struct Turn: Identifiable, Sendable {
    let id = UUID()
    let provider: Provider
    var model: String?
    let question: String
    var answer = ""
    var error: String?
    var isRunning = true
    /// The folders a finished answer proposed, matched against the scan.
    var suggestions: SuggestionList?

    var choice: ModelChoice { ModelChoice(provider, model) }
    var opinion: AIOpinion? { AIOpinion.parse(answer) }

    /// The answer in order, without the verdict line, which is already shown as the AI opinion.
    var shownSegments: [AnswerSegment] {
        var segments = Suggestions.parse(answer)
        guard opinion != nil, case .text(let text) = segments.first else { return segments }
        let lines = text.trimmingCharacters(in: .whitespacesAndNewlines)
            .split(separator: "\n", maxSplits: 1, omittingEmptySubsequences: false)
        let rest = lines.count > 1 ? String(lines[1]).trimmingCharacters(in: .newlines) : ""
        segments[0] = .text(rest)
        return segments
    }

    /// The text to show, copy and send back, which holds no markers.
    var shownAnswer: String {
        Suggestions.visibleText(shownSegments).trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

/// The folder an assistant may read, as the scan saw it.
struct LookInside: Sendable {
    let path: String?
    let identity: FileIdentity?

    /// The folder's URL, if it is still that same real folder.
    func verified() -> URL? {
        guard let path, let identity else { return nil }
        var info = stat()
        guard lstat(path, &info) == 0, info.st_mode & S_IFMT == S_IFDIR,
              FileIdentity(device: info.st_dev, inode: info.st_ino) == identity else { return nil }
        return URL(fileURLWithPath: path, isDirectory: true)
    }
}

/// A question as it will be sent.
struct Draft: Identifiable, Sendable {
    let id = UUID()
    let node: NodeID
    let provider: Provider
    let model: String?
    let question: String
    let prompt: String
    let lookInside: LookInside?
    /// Node ids belong to one scan.
    let scan: Int
}

@Observable @MainActor final class AskModel {
    static let codexWarning =
        "Codex cannot change your files, but it can read files anywhere on this Mac and send them to OpenAI. "
        + "DiskLyzer turns off the MCP servers in your Codex settings, but other tools configured in Codex may "
        + "still act outside the read-only sandbox."
    static let changedFolder = "This folder changed since the scan, so nothing was sent. Scan again."
    private static let providerKey = "askProvider"
    private static let consentKey = "codexConsent"

    var provider: Provider {
        didSet { defaults.set(provider.rawValue, forKey: Self.providerKey) }
    }
    /// The chosen model of each provider. None means the CLI's own.
    private(set) var models: [Provider: String]
    /// What Codex listed when last looked at.
    private(set) var codexModels: [String] = []
    private(set) var hasCodexConsent: Bool {
        didSet { defaults.set(hasCodexConsent, forKey: Self.consentKey) }
    }
    var needsCodexConsent = false
    private(set) var turns: [NodeID: [Turn]] = [:]
    private(set) var task: Task<Void, Never>?
    private var waiting: Draft?
    private var scan = 0
    private let defaults: UserDefaults
    private let run: AskFunction
    private let codexSource: @Sendable () -> [String]
    /// Matches proposals against the scan, starting from the item the question was about.
    var resolve: (@MainActor ([Suggestion], NodeID) -> SuggestionList?)?

    var isRunning: Bool { turns.values.contains { $0.contains(where: \.isRunning) } }

    init(run: @escaping AskFunction, defaults: UserDefaults,
         codexSource: @escaping @Sendable () -> [String] = AskModel.installedCodexModels) {
        self.run = run
        self.codexSource = codexSource
        models = Self.remembered(in: defaults)
        self.defaults = defaults
        provider = defaults.string(forKey: Self.providerKey).flatMap(Provider.init) ?? .claude
        hasCodexConsent = defaults.bool(forKey: Self.consentKey)
    }

    var choice: ModelChoice { ModelChoice(provider, models[provider]) }

    /// Provider and model together, both remembered.
    func choose(_ choice: ModelChoice) {
        var next = models
        next[choice.provider] = choice.model
        models = next
        defaults.set(choice.model, forKey: Self.modelKey(choice.provider))
        provider = choice.provider
    }

    /// The default first. A remembered model that is no longer listed stays in the list.
    func choices(for provider: Provider) -> [ModelChoice] {
        let listed = provider == .claude ? ModelName.claudeAliases : codexModels
        let kept = models[provider].map { listed.contains($0) ? [] : [$0] } ?? []
        return [ModelChoice(provider)] + (listed + kept).map { ModelChoice(provider, $0) }
    }

    func refreshCodexModels() async {
        let source = codexSource
        codexModels = await Task.detached { source() }.value
    }

    nonisolated static func installedCodexModels() -> [String] {
        #if DEBUG
        // Screenshot runs read nothing of the user's.
        if LaunchOptions.isAutomated() { return ["sample-model", "sample-model-mini"] }
        #endif
        return CodexModels.read(CodexModels.file(home: FileManager.default.homeDirectoryForCurrentUser))
    }

    private static func modelKey(_ provider: Provider) -> String { "askModel.\(provider.rawValue)" }

    private static func remembered(in defaults: UserDefaults) -> [Provider: String] {
        Dictionary(uniqueKeysWithValues: Provider.allCases.compactMap { provider in
            defaults.string(forKey: modelKey(provider))
                .flatMap { ModelName.isValid($0) ? (provider, $0) : nil }
        })
    }

    func draft(_ question: String, facts: FolderFacts, node: NodeID, lookInside: LookInside?,
               scanned: Date? = nil) -> Draft {
        draft(question, node: node, lookInside: lookInside) {
            PromptBuilder().prompt(facts: facts, history: $0, question: question, scanned: scanned)
        }
    }

    /// `prompt` writes the text from what was said before about the same thing.
    func draft(_ question: String, node: NodeID, lookInside: LookInside?,
               prompt: ([Exchange]) -> String) -> Draft {
        let history = (turns[node] ?? [])
            // One provider never sees what another one answered or read.
            .filter { $0.provider == provider && !$0.isRunning && !$0.answer.isEmpty }
            .map { Exchange(question: $0.question, answer: Suggestions.visibleText(Suggestions.parse($0.answer))) }
        return Draft(node: node, provider: provider, model: models[provider], question: question, prompt: prompt(history),
                     lookInside: provider == .claude ? lookInside : nil, scan: scan)
    }

    func send(_ draft: Draft) {
        guard draft.scan == scan else { return }
        guard draft.provider == .claude || hasCodexConsent else {
            waiting = draft
            needsCodexConsent = true
            return
        }
        start(draft)
    }

    func giveCodexConsent() {
        hasCodexConsent = true
        needsCodexConsent = false
        if let waiting { start(waiting) }
        waiting = nil
    }

    func declineCodexConsent() {
        needsCodexConsent = false
        waiting = nil
    }

    func resetCodexConsent() { hasCodexConsent = false }

    func cancel() { task?.cancel() }

    /// Node ids belong to one scan, so answers go with it.
    func reset() {
        cancel()
        turns = [:]
        waiting = nil
        scan += 1
    }

    private func start(_ draft: Draft) {
        cancel()
        var turn = Turn(provider: draft.provider, model: draft.model, question: draft.question)
        let folder = draft.lookInside?.verified()
        if draft.lookInside != nil && folder == nil {
            turn.error = Self.changedFolder
            turn.isRunning = false
            turns[draft.node, default: []].append(turn)
            return
        }
        turns[draft.node, default: []].append(turn)
        let stream = run(draft.provider, draft.prompt, folder, draft.model)
        let (id, node) = (turn.id, draft.node)
        task = Task { [weak self] in
            do {
                var finished = false
                for try await event in stream {
                    switch event {
                    case .text(let piece):
                        self?.update(id, node) { $0.answer += piece }
                        self?.matchSuggestions(id, node)
                    case .finished: finished = true
                    }
                }
                // Matched again, as the scan may have found more since a line arrived.
                self?.matchSuggestions(id, node, again: true)
                self?.update(id, node) {
                    $0.error = finished ? nil : "Cancelled."
                    $0.isRunning = false
                }
            } catch {
                let message = error is CancellationError ? "Cancelled." : error.localizedDescription
                self?.update(id, node) {
                    $0.error = message
                    $0.isRunning = false
                }
            }
        }
    }

    func turn(_ id: UUID, about node: NodeID) -> Turn? { turns[node]?.first { $0.id == id } }

    private func matchSuggestions(_ id: UUID, _ node: NodeID, again: Bool = false) {
        guard let turn = turn(id, about: node) else { return }
        let items = Suggestions.items(Suggestions.parse(turn.answer))
        guard !items.isEmpty, again || items != turn.suggestions?.asked,
              let list = resolve?(items, node) else { return }
        update(id, node) { $0.suggestions = list }
    }

    private func update(_ id: UUID, _ node: NodeID, change: (inout Turn) -> Void) {
        guard let index = turns[node]?.firstIndex(where: { $0.id == id }),
              var turn = turns[node]?[index] else { return }
        change(&turn)
        turns[node]?[index] = turn
    }

    #if DEBUG
    /// A fixed answer for checking the layout without starting a CLI.
    func showSample(for node: NodeID, brief: Bool = false) {
        let answer = brief ? Self.proposals : Self.sample + "\n\n" + Self.proposals
        var turn = Turn(provider: .claude, model: models[.claude], question: QuickQuestion.safeToDelete.text,
                        answer: answer, isRunning: false)
        turn.suggestions = resolve?(Suggestions.items(Suggestions.parse(answer)), node)
        turns[node] = [turn]
    }

    /// A fixed question and answer. No CLI is run.
    func showSample(for node: NodeID, question: String, answer: String) {
        turns[node] = [Turn(provider: .claude, question: question, answer: answer, isRunning: false)]
    }

    /// Names folders of the fixture used for screenshots.
    private static let proposals = """
        Verdict: Safe

        Sample answer. No CLI was run.

        1. The installed packages come back with `npm install`.
           [[remove: project/node_modules]]
        2. The Python environment can be made again, but check for packages you added by hand.
           [[remove: project/.venv]]
        3. Videos you may not need:
           - large files
             [[remove: media]]
        4. An old checkout:
        [[remove: repo]]
        [[remove: old/cache]]
        """

    private static let sample = """
        Verdict: Safe

        ## Installed packages

        This is **sample text** for checking the layout. *No CLI was run.* See `package.json`.

        | Item | Size | What it probably is |
        |---|--:|---|
        | `Library` | 93.8 GB | App data, settings and caches |
        | `node_modules` | 3 MB | Packages that `npm install` brings back |

        1. Close the project.
           - Editors may hold files open.
           - Stop any running server.
        2. Delete the folder, then run:

        ```sh
        cd project && npm install --no-audit --no-fund --prefer-offline --loglevel=error
        ```

        > Local patches inside the folder are ~~kept~~ lost.
        """
    #endif
}
