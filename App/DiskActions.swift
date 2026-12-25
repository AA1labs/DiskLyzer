import AppKit
import Combine
import DiskEngine
import Observation
import SwiftUI

/// Ejecting a disk, and what became of it.
@Observable @MainActor final class DiskActions {
    struct Failure: Equatable {
        let name, message: String
    }

    typealias Unmount = @Sendable (URL) async throws -> Void

    var unmount: Unmount = { try await DiskActions.system($0) }
    var announce: (String) -> Void = { AccessibilityNotification.Announcement($0).post() }
    fileprivate(set) var ejecting: URL?
    /// The volumes on their way out, and those of them that macOS has already stopped listing.
    fileprivate(set) var leaving: Set<URL> = []
    private(set) var departed: Set<URL> = []
    var failure: Failure?

    /// Whether this is, or is inside, a volume on its way out.
    func isLeaving(_ url: URL) -> Bool {
        leaving.contains { url.path == $0.path || url.path.hasPrefix($0.path + "/") }
    }

    func hasDeparted(_ url: URL) -> Bool { departed.contains(url) }

    /// What may be listed: one that left during an eject stays away until the eject has ended.
    func shown(_ fresh: [VolumeInfo]) -> [VolumeInfo] {
        guard !leaving.isEmpty else { return fresh }
        departed.formUnion(leaving.subtracting(fresh.map(\.url)))
        return fresh.filter { !departed.contains($0.url) }
    }

    fileprivate func begin(_ volume: URL, leaving urls: Set<URL>) {
        ejecting = volume
        leaving = urls
        failure = nil
    }

    fileprivate func end() {
        ejecting = nil
        leaving = []
        departed = []
    }

    /// Never forced: a disk in use stays.
    private nonisolated static func system(_ url: URL) async throws {
        try await withCheckedThrowingContinuation { (done: CheckedContinuation<Void, Error>) in
            FileManager.default.unmountVolume(at: url, options: [.allPartitionsAndEjectDisk, .withoutUI]) { error in
                if let error { done.resume(throwing: error) } else { done.resume() }
            }
        }
    }
}

extension AppModel {
    func canEject(_ volume: VolumeInfo) -> Bool {
        volume.traits.canEject && disks.ejecting == nil && scanning == nil && !isRemoving && !trash.isEmptying
            && !ask.isRunning
    }

    /// The other disks that are ejected along with this one.
    func sharing(_ volume: VolumeInfo) -> [String] {
        guard let device = volume.traits.device else { return [] }
        return volumes.filter { $0.url != volume.url && $0.traits.device == device }.map(\.name)
    }

    /// Forgetting is offered only where the finished scan is shown.
    func canForget(_ url: URL) -> Bool { finishedScan != nil && (finishedRow ?? finishedScan) == url }

    func eject(_ volume: VolumeInfo) async {
        guard canEject(volume) else { return }
        let device = volume.traits.device
        let going = volumes.filter { $0.url == volume.url || (device != nil && $0.traits.device == device) }
        let urls = Set(going.map(\.url))
        let names = going.map(\.name).formatted(.list(type: .and))
        disks.begin(volume.url, leaving: urls)
        disks.announce("Ejecting \(names)")
        do {
            try await disks.unmount(volume.url)
        } catch {
            disks.end()
            disks.failure = .init(name: volume.name, message: error.localizedDescription)
            refreshVolumes()
            return
        }
        disks.end()
        refreshVolumes(dropping: urls)
        disks.announce("Ejected \(names)")
        closeScan(on: urls.map(\.path))
    }

    private func closeScan(on disks: [String]) {
        guard let path = rootURL?.resolvingSymlinksInPath().path,
              disks.contains(where: { path == $0 || path.hasPrefix($0 + "/") }), !isRemoving else { return }
        if scanning != nil { cancelScan() } else { closeScan() }
    }
}

extension SystemActions {
    /// Fires when a disk is mounted, unmounted or renamed.
    static var volumeChanges: AnyPublisher<Void, Never> {
        let center = NSWorkspace.shared.notificationCenter
        let names = [NSWorkspace.didMountNotification, NSWorkspace.didUnmountNotification,
                     NSWorkspace.didRenameVolumeNotification]
        return Publishers.MergeMany(names.map { center.publisher(for: $0) })
            .map { _ in () }
            .receive(on: RunLoop.main)
            .eraseToAnyPublisher()
    }

    /// Finder's own service, which needs no Automation permission.
    static func getInfo(_ url: URL) {
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        let type = NSPasteboard.PasteboardType("NSFilenamesPboardType")
        pasteboard.declareTypes([type], owner: nil)
        pasteboard.setPropertyList([url.path], forType: type)
        if !NSPerformService("Finder/Show Info", pasteboard) { NSSound.beep() }
    }
}
