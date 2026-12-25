<div align="center">
  <img src="docs/images/icon.png" width="96" alt="">
  <h1>DiskLyzer</h1>
  <p>See what fills your Mac, know what is safe to remove, and ask why it is there.</p>
  <p>
    <a href="https://github.com/AA1labs/DiskLyzer/releases/latest"><b>Download for macOS</b></a> &nbsp;|&nbsp;
    <a href="https://aa1labs.com/disklyzer">Website</a> &nbsp;|&nbsp;
    <a href="docs/GUIDE.md">Guide</a>
  </p>
</div>

![DiskLyzer showing a home folder as a ring, with removable folders in green](docs/images/sunburst.png)

DiskLyzer is a free, open source disk space app for the Mac. It draws a map of your disk and colours it by what you
can do about it: green is safe to remove, striped amber is worth checking first, grey is not flagged.

## What it does

- **Map:** a sunburst or labelled bars. Folders appear while the scan is still running, so you can start exploring early.
- **To free:** build output, package caches, simulators, AI models and similar folders, each with the reason it is
  listed and what happens if you remove it.
- **Quick Clean:** clears known caches in one go, with no full scan.
- **Large Files and Duplicates:** the biggest files first, and copies matched by content rather than by name.
- **Applications:** uninstall several apps at once, with the files they left around your Library.
- **Leftovers and Old Installers:** files from apps you no longer have, and forgotten disk images.
- **AI chat sidebar:** ask Claude or Codex what a folder is and whether it can go. Folders it suggests removing come with
  a **Move to Trash** button, right in the answer. [More below](#ask-before-you-delete).
- **Automatic updates:** new releases are found on GitHub and installed for you, checked against the signature of the
  download.

| Bars | Why a folder is listed |
| --- | --- |
| ![Bars view](docs/images/bars.png) | ![Details of a flagged folder](docs/images/details.png) |
| **Quick Clean** | **Duplicates** |
| ![Quick Clean](docs/images/quick.png) | ![Duplicates](docs/images/dup.png) |

*The pictures use made-up files.*

## Ask before you delete

![The chat sidebar: Claude suggests two folders to remove, each with a Move to Trash button](docs/images/chat.png)

Open the sidebar and ask about the folder you are in, or click any row to ask about that one.

- **Answers you can act on:** each folder it suggests removing gets its own row in the answer, with the size and a
  **Move to Trash** button. After a click the same button is **Undo**.
- **Checked against your scan:** a row appears only for a folder that is really there, with DiskLyzer's own safety mark
  beside it. Protected folders cannot be removed, whatever the answer says.
- **It only advises:** the AI cannot delete anything. Nothing moves until you click.
- **Your choice of model:** Claude or Codex, through the command line tool you already have and your own login.

It is optional, and it can be wrong, so read the reason before you click. The answer in the picture is a real one from
Claude, about made-up folders.

## Install

With Homebrew:

```sh
brew tap AA1labs/tap
brew trust AA1labs/tap
brew install --cask disklyzer
```

The second line tells Homebrew that you trust this tap. It is needed once.

Or by hand:

1. Download the `.dmg` from the [latest release](https://github.com/AA1labs/DiskLyzer/releases/latest).
2. Drag DiskLyzer to Applications and open it.

Either way, for a complete scan turn it on in **System Settings > Privacy & Security > Full Disk Access**, then
reopen it. It works without this, but some folders cannot be read and show as hidden space.

Needs macOS 15 or later on a Mac with Apple silicon. The app is signed and notarized by Apple.

## How it treats your files

- **You press the button.** Nothing is removed on its own, and an AI answer can never delete anything.
- **Trash first, with Undo.** The exceptions are Quick Clean, Empty Trash and Delete Permanently. They cannot be undone,
  and each asks first.
- **Protected places stay put:** system folders, Git repositories and files inside packages cannot be removed on
  their own.
- **Checked again before removal.** If something changed since the scan, it stays.

"Safe" is a recommendation based on names and markers, not a guarantee. This is an early release, so keep a backup and
read the list before you delete.

## Privacy

- No account, no analytics and no server of ours. Scan results stay on your Mac.
- Once a day the app asks GitHub whether there is a newer release, and downloads it if there is. Nothing about you or
  your disk is sent, though GitHub sees your network address as with any download. You can turn this off in Settings.
- Asking Claude or Codex is the one thing that sends your data, and only when you press it. The question goes through your own
  command line tool and holds the folder's path, sizes, dates and the names of its largest items.
- Claude reads file contents only if you tick **Let it look inside**. Codex can read files anywhere on your Mac while it
  answers, so DiskLyzer asks for your consent first.

## Build it yourself

You need Xcode 26 and [XcodeGen](https://github.com/yonaskolb/XcodeGen).

```sh
git clone https://github.com/AA1labs/DiskLyzer.git
cd DiskLyzer
xcodegen generate
xcodebuild -project DiskLyzer.xcodeproj -scheme DiskLyzer -configuration Release -derivedDataPath DerivedData build
open DerivedData/Build/Products/Release/DiskLyzer.app
```

Tests:

```sh
swift test --package-path Packages/DiskEngine
swift test --package-path Packages/DiskInsight
xcodebuild -project DiskLyzer.xcodeproj -scheme DiskLyzer -destination 'platform=macOS,arch=arm64' test
```

The scanner is in `Packages/DiskEngine`, the folder rules, map layout and AI prompts in `Packages/DiskInsight`, and the
window in `App`.

## Feedback

Found a folder with the wrong label, or something it should flag? [Open an issue](https://github.com/AA1labs/DiskLyzer/issues)
with the folder's location and what makes it. Remove personal names from paths first.

## Credits and licence

The scanner and folder rules are ported from [Leech](https://github.com/cyriltovena/leech) by Cyril Tovena. DiskLyzer is
made by [AA1 Labs](https://aa1labs.com) and released under the [MIT licence](LICENSE). See
[third-party notices](THIRD_PARTY_NOTICES.md). It is not affiliated with Anthropic or OpenAI.
