import Foundation

/// The disk image files that are mounted now, as `hdiutil info` lists them. Nil if it cannot say.
/// It reads the list only and opens no image.
@Sendable public func systemMountedImages() -> [String]? {
    let process = Process()
    let output = Pipe()
    process.executableURL = URL(fileURLWithPath: "/usr/bin/hdiutil")
    process.arguments = ["info", "-plist"]
    process.standardOutput = output
    process.standardError = FileHandle.nullDevice
    do {
        try process.run()
        let data = try output.fileHandleForReading.readToEnd() ?? Data()
        process.waitUntilExit()
        guard process.terminationStatus == 0,
              let plist = try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              let images = plist["images"] as? [[String: Any]] else { return nil }
        return images.compactMap { $0["image-path"] as? String }
    } catch {
        return nil
    }
}
