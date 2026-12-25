# DiskLyzer

A Mac app that shows where disk space went as a sunburst or as stacked bars, flags folders that a tool can
rebuild, explains any folder by asking the Claude or Codex CLI, and removes what you add to the Review List.

## Requirements

macOS 15 or later on Apple silicon, Xcode 26 and [XcodeGen](https://github.com/yonaskolb/XcodeGen).

## Build and run

```sh
xcodegen generate
xcodebuild -project DiskLyzer.xcodeproj -scheme DiskLyzer -configuration Release -derivedDataPath DerivedData build
open DerivedData/Build/Products/Release/DiskLyzer.app
```

To scan a folder at launch, run the app with `--scan <path>`.

The start screen shows what each disk is and how much of it is free, with **Scan disk** and **Choose Folder...**
for the startup disk. A bar turns amber when under a tenth is free. The **...** button beside a disk, or a
right-click, has Forget Last Scan, Show in Finder, Get Info and, for ejectable or removable disks, Eject, which is
never forced and ejects the other volumes on the same device too. A disk being ejected says so until it is done,
then leaves the list. Below the
disks are the tools as large tiles: Quick Clean, Trash, Large Files, Duplicates, Applications, Leftovers and Old
Installers. A tile shows what the last check found, and otherwise what it is for. Opening the app checks nothing.
Large Files and Duplicates need a scan, and offer to start one. The Trash size is dropped after DiskLyzer moves
something to or from the Trash.

A scan runs on the start screen: the block at the top shows the size found, the item count, the folder being
read, **Open** and **Cancel**. Below it the top folders are listed, largest first, with the size
so far and whether each is being read, finished or still waiting. The top folders are read in turn, so each
shows a size early. Click a row to open the chart inside it while the scan goes on, or **Open** (Return) for
the whole scan. Escape cancels. The list keeps its order while the pointer is over it. The folder on screen is
read first. If you do nothing, the chart opens when the scan has finished.

The chart fills in while you look at it, with sizes that may still grow marked "so far". Removing, the Review
List, safety flags and asking Claude or Codex are available when the scan finishes. **Cancel** discards what
was read. Going back to the start screen keeps the scan running, and afterwards keeps the finished scan:
**Open** shows it again where you left it, until you scan something else.

## The remembered scan

The last finished scan is kept between launches. The start screen shows it with its age, **Open** works at once,
and nothing is scanned until you press **Rescan**. A scan started while it is still loading wins, and cancelling
or failing a new scan brings the remembered one back.

From a remembered scan, only what is confirmed unchanged can be removed: the item is read again immediately
before it moves to the Trash or is deleted, and anything added, edited or deleted inside it since the scan stops
it. After an hour the chart says how old the scan is. It is not offered if the scanned folder is gone or is
another one now.

It is one file in `~/Library/Application Support/<bundle identifier>/`, readable by you only and left out of
backups. It holds file and folder names and sizes, and is never sent anywhere. Asking Claude or Codex about it
adds the scan's date to the prompt. In Settings, **Remember the last scan** turns it off and deletes the file,
and **Forget Last Scan** deletes it and closes the scan.

Debug builds keep nothing when run with `--scan`, `--ui` or `--shot`, unless `--store <folder>` names a place
for made-up data.

## Using it

- Click a segment to enter a folder and the centre to go up. Right-click for Ask, Add to Review List, Reveal in Finder,
  Open in Terminal and Copy Path.
- On the map, green is safe to remove, striped amber is worth checking first and grey is not flagged. "Safe" is
  a recommendation from names and markers, not a guarantee.
- **To free** lists the flagged folders in two groups. **Move All to Trash** acts on the Safe group only, and
  **Undo All** puts it back. **All folders** lists everything in the folder shown.
  Select a flagged row to see why it is listed, what removing it does and where it is, with **Analyze** (asks Claude
  or Codex about that folder), **Move to Trash** and **Show in Chart**. Selecting a row sends nothing.
- Right-click > **Move to Trash** moves an item at once. **Undo** in the bar, or Command-Z, puts it back.
- Drag items to the Review List under the chart, then **Review...**. Move to Trash is the default and acts
  at once, with Undo All afterwards. Disk space returns after you empty the Trash, and emptying it ends
  Undo. Delete Permanently asks first and cannot be undone.

## Large Files and Duplicates

Two more views beside Sunburst and Bars, for the folder shown. Both need a finished scan.

- **Large Files** lists up to 500 files, largest first, with a name filter. Files under about 1 MB are not
  listed. A file inside a package, a protected place or a Git repository cannot be removed on its own.
- **Duplicates** reads nothing until you press **Find Duplicates**. Contents are compared on this Mac only.
  Nothing is ticked at first and the last copy cannot be ticked. Each group is read again immediately before
  its copies move to the Trash, and nothing moves if no kept copy is still identical. There is no permanent
  delete here.

## Quick Clean

**Quick Clean** on the start screen frees space without a full scan.

- **Safe** caches from a fixed list start ticked. **Check first: app caches** start unticked, every time.
- Caches of a running app cannot be ticked, and apps are looked for again just before each removal.
- Click a row for what it is and how it comes back. Only the box ticks it.
- Deleting is **permanent** and asks first. The Trash is only sized, never emptied.
- **Ask Claude** or **Codex** about all suggestions or one. The prompt holds names, locations from `~`, sizes,
  dates, the app's verdict and free space. Answers are advice and never change a tick.

## Applications

**Applications** on the start screen lists the apps in `/Applications` and `~/Applications` and needs no scan.
Tick one or more to see the files that belong to them.

- Ticked from the start: files that carry the app's identifier, its container, and the shared folders only
  its signature declares. **Possibly related** (name, maker or shared matches) starts unticked. Apple's shared
  folders are always in that group.
- Items in `/Library` are listed under **Needs an administrator, not removed** and are never moved.
- **Move to Trash** acts at once. A running app has to quit first (**Quit Apps** asks it in the usual way).
  Files of an app that could not be moved stay.
- An app that needs an administrator is moved the way Finder does it, so macOS asks for your password.
  Putting it back may need **Put Back** in Finder.
- **Undo**, or Command-Z, puts the whole removal back until you empty the Trash or quit the app.

## Leftovers and Old Installers

Both open from the start screen and need no scan. Nothing is ticked at first, everything is **Check first**,
and **Move to Trash** has one **Undo** for the batch.

- **Leftovers** lists files in `~/Library` that are named after an app identifier (such as
  `com.example.app`) for which no app is found: in the Applications folders, on mounted drives, by Launch
  Services, by Spotlight, among plug-ins, background items and running apps. Parts of installed apps are left
  out. Files of the same maker or developer team as an installed app are listed under **Check first: may be
  shared** and are ticked one at a time. Apple's files and plain names such as `Slack` are never listed. An
  app on a drive that is not connected can look deleted.
- Each leftover is checked again just before it moves. It stays if its app is now installed or running, or if
  it changed since it was found.
- **Old Installers** lists `.dmg`, `.pkg`, `.mpkg`, `.xip`, `.iso` and `.ipsw` files in Downloads and Desktop.
  Mounted images and files that are only in iCloud are left out. "App is already installed" is a match on the
  name only. A disk image may hold personal files.
- **Ask Claude** or **Codex** about all items or one. The prompt holds names, locations from `~`, sizes, dates
  and the app's labels. File names can themselves contain personal details.

## Empty Trash

**Trash** on the start screen asks the same question. **Empty Trash...** is also beside **Open Trash** in Quick
Clean and in the message after a move to the Trash. It asks once, then deletes for good what was in the Trash when it asked, including things other apps put there.
Items that arrive later, locked items and items without permission stay and are listed. Only `~/.Trash` is
emptied. Trash on other drives and in iCloud is not. It needs Full Disk Access to read the Trash. Afterwards
there is no Undo for what was deleted.

## Full Disk Access

Without it some folders cannot be read. They show as hidden space and cannot be removed from the app. Grant it in
System Settings, Privacy & Security, Full Disk Access, then reopen the app. The build is signed for local
use only, so macOS may ask again after a rebuild.

## Asking Claude or Codex

The app runs the CLI you already have, with your login, only when you press a question or Ask. It sends
the path, sizes, dates, local verdict, largest child names and the flagged folders inside. The chat is about
the row picked in the list, or the open folder. **Edit Questions...** changes the questions offered.
"Let it look inside" (Claude only) also lets it read files in that folder. Codex can read files anywhere on
this Mac, so the app asks for your consent before the first use.

The menu under the question field picks the provider and the model. Claude offers Fable, Opus, Sonnet and Haiku.
Codex offers the models listed in `~/.codex/models_cache.json`, the only file of that folder the app reads.
Default means whatever the CLI is set to use. The choice is remembered for each provider.

When an answer recommends removing something, a row for that folder appears beside the text, with the name,
size and local verdict from the scan. **Move to Trash** acts at once, under the same checks as the Review List,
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
