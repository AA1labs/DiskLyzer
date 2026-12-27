import DiskEngine
import SwiftUI

struct QuickCleanView: View {
    let model: AppModel

    private var quick: QuickCleanModel { model.quick }

    var body: some View {
        VStack(spacing: 0) {
            topBar
            Divider().overlay(Palette.separator)
            columns
        }
        .ignoresSafeArea(edges: .top)
        .sheet(isPresented: Binding(get: { quick.confirmation != nil }, set: { if !$0 { quick.cancel() } })) {
            QuickCleanSheet(quick: quick)
        }
        // Background apps send no notification when they start or quit, so this looks again.
        .task {
            while !Task.isCancelled {
                quick.refreshRunning()
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }

    private var columns: some View {
        GeometryReader { window in
            HStack(spacing: 0) {
                list
                if quick.chatOpen {
                    ChatResizeHandle(chat: model.chat, total: window.size.width)
                    QuickCleanChat(model: model)
                        .frame(width: min(model.chat.width, max(window.size.width - 520, ChatPane.widths.lowerBound)))
                }
            }
        }
    }

    private var list: some View {
        VStack(spacing: 0) {
            AnalysingSwap(isBusy: analysing != nil, busy: analysing) {
                PageScroll {
                    VStack(alignment: .leading, spacing: 14) {
                        result
                        QuickCleanSearch(quick: quick)
                        QuickCleanList(model: model)
                    }
                    .frame(maxWidth: 680, alignment: .leading)
                    .padding(20)
                    .frame(maxWidth: .infinity)
                }
            }
            footer
        }
    }

    /// In place of the list while it is checked, or removed from.
    private var analysing: AnalysingView<AnalysingStop>? {
        if quick.isFinding {
            return AnalysingView(now: quick.checking, stopLabel: "Stop looking") { quick.stop() }
        }
        return quick.removing.map { AnalysingView(now: $0.analysing, delay: .zero) }
    }

    private var topBar: some View {
        HStack(spacing: 8) {
            Button { model.showStart() } label: { Image(systemName: "chevron.left") }
                .accessibilityLabel("Back")
            BreadcrumbBar(steps: [
                .init(id: 0, title: AppModel.homeTitle) { model.showStart() },
                .init(id: 1, title: "Quick Clean") {}
            ])
            .disabled(quick.isRemoving)
            Spacer(minLength: 8)
            Button("Ask \(model.ask.provider.label)") { model.askQuick(about: nil) }
                .disabled(!model.canAskQuick)
                .accessibilityLabel("Ask \(model.ask.provider.label) about all suggestions")
            Button { quick.chatOpen.toggle() } label: { Image(systemName: "bubble.right") }
                .accessibilityLabel(quick.chatOpen ? "Hide Chat" : "Show Chat")
                .help(quick.chatOpen ? "Hide Chat" : "Show Chat")
        }
        .padding(.leading, 84)
        .padding(.trailing, 12)
        .frame(height: 38)
    }

    @ViewBuilder private var result: some View {
        if let outcome = quick.outcome {
            VStack(alignment: .leading, spacing: 6) {
                Text(outcome.title).font(.system(size: 28, weight: .light)).accessibilityAddTraits(.isHeader)
                ForEach(outcome.failures) { failure in
                    Label("\(DisplayText.escaped(failure.name)): \(DisplayText.escaped(failure.reason))",
                          systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        if model.isScanOutOfDate, let url = model.rootURL {
            HStack {
                Label("The open scan of this disk is out of date.", systemImage: "clock.arrow.circlepath")
                Button("Rescan") { model.scan(url) }
            }
        }
    }

    private var footer: some View {
        VStack(spacing: 0) {
            Divider().overlay(Palette.separator)
            HStack(spacing: 10) {
                Spacer()
                CheckAge(time: quick.checkedAt)
                Button("Check Again") { quick.checkAgain() }.disabled(quick.isRemoving)
                Button(quick.selected.isEmpty ? "Free Space..." : "Free \(Format.bytes(quick.selectedBytes))...") {
                    quick.askToDelete()
                }
                    .buttonStyle(.appProminent)
                    .disabled(quick.selected.isEmpty || quick.isFinding || quick.isRemoving || model.scanning != nil)
            }
            .padding(14)
        }
    }
}
