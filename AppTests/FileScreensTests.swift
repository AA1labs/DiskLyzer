import DiskEngine
import Foundation
import Synchronization
import Testing
@testable import DiskLyzer

/// The made-up tree with a package, three identical copies, and a Trash of its own.
private struct Sample {
    let fixture: Fixture
    let bin: URL

    init() throws {
        // Outside any Git checkout, where nothing counts as a duplicate, and outside `/private`.
        fixture = try Fixture(in: URL(fileURLWithPath: "/Users/Shared", isDirectory: true))
        bin = Fixture.besideTheTests.appendingPathComponent("uifixture-bin-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: bin, withIntermediateDirectories: true)
        try fixture.write("Photos.photoslibrary/original.bin", bytes: 2_200_000)
        for (index, name) in ["old/a.bin", "mid/b.bin", "new/c.bin"].enumerated() {
            try fixture.write("copies/\(name)", bytes: 2_500_000)
            let date = Date(timeIntervalSince1970: TimeInterval(1_600_000_000 + index * 1_000_000))
            try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: path("copies/\(name)"))
        }
    }

    func path(_ relative: String) -> String { fixture.root.appendingPathComponent(relative).path }
    func exists(_ relative: String) -> Bool { FileManager.default.fileExists(atPath: path(relative)) }

    func remove() {
        fixture.remove()
        try? FileManager.default.removeItem(at: bin)
    }

    var cleaner: Cleaner {
        Cleaner(trash: { [root = fixture.root.path, bin] url in
            guard url.path.hasPrefix(root + "/") else { throw CocoaError(.fileWriteNoPermission) }
            let target = bin.appendingPathComponent("\(UUID().uuidString)-\(url.lastPathComponent)")
            try FileManager.default.moveItem(at: url, to: target)
            return target
        })
    }

    @MainActor func model(duplicates: DuplicatesModel? = nil) async -> AppModel {
        let store = UserDefaults(suiteName: "disklyzer-files-\(UUID().uuidString)")!
        let model = AppModel(cleaner: cleaner, defaults: store, duplicates: duplicates)
        model.removal.settle = .zero
        model.scan(fixture.root)
        await model.scanTask?.value
        await model.layoutTask?.value
        return model
    }
}

@MainActor private func folder(_ name: String, in model: AppModel) -> NodeID {
    model.snapshot!.children(of: 0).first { $0.name == name }!.id
}

@MainActor private func large(_ sample: Sample) async -> AppModel {
    let model = await sample.model()
    model.viewMode = .largeFiles
    await model.files.task?.value
    return model
}

@MainActor private func searched(_ sample: Sample) async -> AppModel {
    let model = await sample.model()
    model.viewMode = .duplicates
    model.findDuplicates()
    await model.duplicates.task?.value
    return model
}

@Suite @MainActor struct LargeFileTests {
    @Test func listsLargestFirstAndFollowsTheFolderRemovalAndUndo() async throws {
        let sample = try Sample()
        defer { sample.remove() }
        let model = await large(sample)
        let names = model.files.visible.map(\.name)
        #expect(names.prefix(5) == ["big.bin", "a.bin", "b.bin", "c.bin", "original.bin"]
                || names.first == "big.bin")
        #expect(model.files.visible.map(\.bytes) == model.files.visible.map(\.bytes).sorted(by: >))
        #expect(!names.contains("package.json"))
        model.files.filter = "MOVIE"
        #expect(model.files.visible.map(\.name) == ["movie.bin"])
        model.files.filter = ""
        model.enter(folder("media", in: model))
        await model.files.task?.value
        let movie = try #require(model.files.visible.first)
        #expect(model.files.visible.map(\.name) == ["movie.bin"] && movie.location == "media")
        await model.trashFile(movie.id)
        await model.files.task?.value
        #expect(!sample.exists("media/movie.bin"))
        #expect(model.files.visible.map(\.id) == [movie.id])
        #expect(model.fileState(movie) == .inTrash(canUndo: true))
        await model.undo([movie.id])
        await model.files.task?.value
        #expect(sample.exists("media/movie.bin"))
        #expect(model.fileState(movie) == .available)
    }

    @Test func filesInPackagesAndProtectedPlacesCannotBeRemovedOnTheirOwn() async throws {
        let sample = try Sample()
        defer { sample.remove() }
        let model = await large(sample)
        let photo = try #require(model.files.visible.first { $0.name == "original.bin" })
        let tracked = try #require(model.files.visible.first { $0.name == "data.bin" })
        #expect(photo.blocked?.contains("Photos.photoslibrary") == true)
        #expect(photo.packagePath == sample.path("Photos.photoslibrary"))
        #expect(tracked.blocked != nil && tracked.packagePath == nil)
        await model.trashFile(photo.id)
        #expect(sample.exists("Photos.photoslibrary/original.bin") && model.removal.records.isEmpty)
        model.selection = photo.id
        #expect(!model.canCollectSelected)
    }
}

@Suite @MainActor struct DuplicateScreenTests {
    @Test func nothingIsReadOrTickedUntilAsked() async throws {
        let sample = try Sample()
        defer { sample.remove() }
        let model = await sample.model()
        model.viewMode = .duplicates
        #expect(model.duplicates.phase == .idle && model.duplicates.task == nil)
        model.findDuplicates()
        await model.duplicates.task?.value
        #expect(model.duplicates.phase == .done)
        let row = try #require(model.duplicates.rows.first)
        #expect(row.copies.count == 3 && model.duplicates.ticked.isEmpty)
    }

    @Test func theLastCopyCannotBeTicked() async throws {
        let sample = try Sample()
        defer { sample.remove() }
        let model = await searched(sample)
        let row = try #require(model.duplicates.rows.first)
        for copy in row.copies { model.toggleCopy(copy.id, in: row) }
        #expect(model.duplicates.ticked.count == 2)
        #expect(model.duplicates.notes[row.id] == DuplicateRefusal.noCopyLeft.errorDescription)
        model.keep(newest: true, in: row)
        let newest = try #require(row.copies.max { $0.modified < $1.modified })
        #expect(model.duplicates.ticked == Set(row.copies.map(\.id)).subtracting([newest.id]))
        model.keep(newest: false, in: row)
        let oldest = try #require(row.copies.min { $0.modified < $1.modified })
        #expect(!model.duplicates.ticked.contains(oldest.id) && model.duplicates.ticked.count == 2)
    }

    @Test func movingVerifiesAndUndoRestores() async throws {
        let sample = try Sample()
        defer { sample.remove() }
        let model = await searched(sample)
        let row = try #require(model.duplicates.rows.first)
        model.keep(newest: true, in: row)
        await model.moveDuplicates()
        #expect(!sample.exists("copies/old/a.bin") && !sample.exists("copies/mid/b.bin"))
        #expect(sample.exists("copies/new/c.bin") && model.duplicates.ticked.isEmpty)
        #expect(model.duplicates.moving == nil && !model.duplicates.isMoving)
        #expect(model.duplicatesInTrash.count == 2)
        // The one that stays can no longer be ticked or moved.
        let kept = try #require(row.copies.first { $0.name == "c.bin" })
        model.toggleCopy(kept.id, in: row)
        await model.moveDuplicate(kept.id, in: row)
        #expect(model.duplicates.ticked.isEmpty && sample.exists("copies/new/c.bin"))
        await model.undo(model.duplicatesInTrash)
        #expect(sample.exists("copies/old/a.bin") && sample.exists("copies/mid/b.bin"))
    }

    @Test func aChangedKeptCopyBlocksTheMove() async throws {
        let sample = try Sample()
        defer { sample.remove() }
        let model = await searched(sample)
        let row = try #require(model.duplicates.rows.first)
        model.keep(newest: true, in: row)
        try sample.fixture.write("copies/new/c.bin", bytes: 2_400_000)
        await model.moveDuplicates()
        #expect(sample.exists("copies/old/a.bin") && sample.exists("copies/mid/b.bin"))
        #expect(model.duplicates.notes[row.id] == DuplicateRefusal.noVerifiedCopy.errorDescription)
        #expect(model.removal.records.isEmpty)
    }

    @Test func leavingTheFolderCancelsTheSearch() async throws {
        let sample = try Sample()
        defer { sample.remove() }
        let ended = Mutex(0)
        let endless = DuplicatesModel(find: { _, _ in
            AsyncStream { $0.onTermination = { _ in ended.withLock { $0 += 1 } } }
        })
        let model = await sample.model(duplicates: endless)
        model.viewMode = .duplicates
        for leave in [{ model.enter(folder("media", in: model)) }, { model.viewMode = .sunburst },
                      { model.showStart() }, { model.scan(sample.fixture.root) }] {
            let before = ended.withLock { $0 }
            model.viewMode = .duplicates
            model.findDuplicates()
            #expect(model.duplicates.phase == .searching)
            let task = model.duplicates.task
            leave()
            await task?.value
            #expect(model.duplicates.phase != .searching)
            #expect(ended.withLock { $0 } == before + 1)
        }
        await model.scanTask?.value
    }
}
