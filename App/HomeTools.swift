import Foundation

/// The tools on the start screen, in the order of the grid: those about space, then those about apps.
enum Tool: CaseIterable {
    case quickClean, trash, largeFiles, duplicates, applications, leftovers, installers

    var title: String {
        switch self {
        case .quickClean: "Quick Clean"
        case .trash: "Trash"
        case .installers: "Old Installers"
        case .applications: "Applications"
        case .leftovers: "Leftovers"
        case .largeFiles: "Large Files"
        case .duplicates: "Duplicates"
        }
    }

    var detail: String {
        switch self {
        case .quickClean: "Clear app caches"
        case .trash: "Empty it for good"
        case .largeFiles: "Biggest files first"
        case .duplicates: "Find extra copies"
        case .applications: "Uninstall apps"
        case .leftovers: "From deleted apps"
        case .installers: "Disk images, packages"
        }
    }

    /// The one line under the title: the result, or what the tool is for while there is none.
    func line(for status: ToolStatus) -> String {
        switch status {
        case .blank, .notChecked, .scanFirst: detail
        default: status.text
        }
    }

    /// Everything about the tool, for the tooltip and VoiceOver.
    func spoken(for status: ToolStatus, warning: String? = nil) -> String {
        [title, detail, warning, status.text].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: ", ")
    }

    /// The drawing in the asset catalog.
    var icon: String {
        switch self {
        case .quickClean: "Tools/QuickClean"
        case .trash: "Tools/Trash"
        case .largeFiles: "Tools/LargeFiles"
        case .duplicates: "Tools/Duplicates"
        case .applications: "Tools/Applications"
        case .leftovers: "Tools/Leftovers"
        case .installers: "Tools/OldInstallers"
        }
    }
}

extension AppModel {
    func open(_ tool: Tool) {
        switch tool {
        case .quickClean: showQuickClean()
        case .trash: Task { await trash.ask() }
        case .installers: showSweep(.installers)
        case .applications: showApplications()
        case .leftovers: showSweep(.leftovers)
        case .largeFiles: showFiles(.largeFiles)
        case .duplicates: showFiles(.duplicates)
        }
    }

    /// Opens the finished scan in a list of files, or asks for a scan first.
    func showFiles(_ mode: ViewMode) {
        guard scanning == nil, !isRemoving else { return }
        guard finishedScan != nil else {
            scanNeededFor = mode
            return
        }
        viewMode = mode
        showResults()
    }

    /// Scans, and opens the chart in `mode` when done.
    func scan(_ url: URL, thenShow mode: ViewMode) {
        guard !isRemoving else { return }
        scan(url)
        wantedView = mode
    }
}
