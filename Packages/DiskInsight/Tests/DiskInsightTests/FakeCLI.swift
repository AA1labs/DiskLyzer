import Foundation

/// A temporary folder holding a fake CLI shell script and what it recorded.
struct FakeCLI {
    let folder: URL
    var script: URL { folder.appendingPathComponent("fake cli") }

    init(_ body: String) throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("fake-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let text = "#!/bin/sh\nD=\"$(dirname \"$0\")\"\n" + body + "\n"
        try text.write(to: script, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script.path)
    }

    func read(_ name: String) throws -> String {
        try String(contentsOf: folder.appendingPathComponent(name), encoding: .utf8)
    }

    func remove() { try? FileManager.default.removeItem(at: folder) }
}

func delta(_ text: String) -> String {
    #"printf '%s\n' '{"type":"stream_event","event":{"type":"content_block_delta","delta":{"type":"text_delta","text":""#
        + text + #""}}}'"#
}

func line(_ json: String) -> String { "printf '%s\\n' '\(json)'" }

let claudeSuccess = line(#"{"type":"result","subtype":"success","is_error":false,"result":"Hello world"}"#)
