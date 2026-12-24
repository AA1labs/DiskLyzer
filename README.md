# DiskLyzer

A Mac app that shows where disk space went as a sunburst or as stacked bars, flags folders that a tool can
rebuild, explains any folder by asking the Claude or Codex CLI, and removes what you collect.

## Requirements

macOS 15 or later on Apple silicon, Xcode 26 and [XcodeGen](https://github.com/yonaskolb/XcodeGen).

## Build and run

```sh
xcodegen generate
xcodebuild -project DiskLyzer.xcodeproj -scheme DiskLyzer -configuration Release -derivedDataPath DerivedData build
open DerivedData/Build/Products/Release/DiskLyzer.app
```

To scan a folder at launch, run the app with `--scan <path>`.

## Using it

- Click a segment to enter a folder and the centre to go up. Right-click for Ask, Collect, Reveal in Finder,
  Open in Terminal and Copy Path.
- **Problems** lists flagged folders. "Safe" is a recommendation from names and markers, not a guarantee.
- Right-click > **Move to Trash** moves an item at once. **Undo** in the bar, or Command-Z, puts it back.
- Drag items to the collector at the bottom left, then **Review**. Move to Trash is the default and acts
  at once, with Undo All afterwards. Disk space returns after you empty the Trash, and emptying it ends
  Undo. Delete Permanently asks first and cannot be undone.

## Full Disk Access

Without it some folders cannot be read. They show as hidden space and cannot be collected. Grant it in
System Settings, Privacy & Security, Full Disk Access, then reopen the app. The build is signed for local
use only, so macOS may ask again after a rebuild.

## Asking Claude or Codex

The app runs the CLI you already have, with your login, only when you press a question or Ask. **Show
Prompt** shows the exact text sent: the path, sizes, dates, local verdict, largest child names and the
flagged folders inside.
"Let it look inside" (Claude only) also lets it read files in that folder. Codex can read files anywhere on
this Mac, so the app asks for your consent before the first use.

When an answer recommends removing something, a row for that folder appears beside the text, with the name,
size and local verdict from the scan. **Move to Trash** acts at once, under the same checks as the collector,
and the button becomes **Undo**. **Move All to Trash** and **Undo All** do it for every row of the answer.
Permanent delete is only in the row's right-click menu and keeps its Review and confirmation. Names that are
not in the scan get no row.

## Tests

```sh
swift test --package-path Packages/DiskEngine
swift test --package-path Packages/DiskInsight
xcodebuild -project DiskLyzer.xcodeproj -scheme DiskLyzer -destination 'platform=macOS,arch=arm64' test
```

The test that moves a temporary folder to the real Trash runs only with `TEST_RUNNER_DISKLYZER_REAL_TRASH=1`.

## Licence notes

The scanner and folder rules are ported from Leech. See [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).
