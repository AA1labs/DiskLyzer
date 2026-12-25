# DiskLyzer design

Status: approved · 2026-12-24

"Decided" marks what the owner chose. "Proposed" marks calls made while writing this document.

## Intent

A native Mac app that shows where disk space went in a DaisyDisk-style sunburst, points out the folders worth cleaning, and explains any folder by asking the Claude or Codex CLI already on the Mac.

## Goals

- Find the largest and most wasteful folders at a glance.
- Say which folders are safe to remove, and why.
- Ask an AI what a folder is, what uses it, and what happens if it is deleted.
- Remove selected folders safely.

## Non-goals (first version)

- App Store release, Windows or Linux, cloud storage scanning
- Leech's 3D view, tile map and Git worktree review
- Duplicate finding, scheduled cleaning

## Anti-goals

- The AI deleting anything, or its answer being the only reason something can be deleted.
- File contents leaving the Mac without the user knowing.
- Copying DaisyDisk's name, icon or artwork. The sunburst style is the reference, not the brand.

## Approaches

| Approach | Gain | Cost |
|---|---|---|
| **A. Swift app, porting Leech's logic (decided)** | Native look, good chat panel, toolchain already installed | A rewrite; Leech updates do not merge |
| B. Fork Leech in Blood | Keeps the existing code and views | Very new language, few libraries, not installed |

## Reference: Disko

[Disko](https://github.com/RobinNaumann/disko) is a small Flutter app that stacks folders as labelled bars. Its repository has no licence, so DiskLyzer borrows ideas only and copies no code or artwork.

- **Borrowed (proposed):** a Bars view with folder names on the blocks, file and folder counts, and Open in Terminal.
- **Not borrowed:** its scanner. It reads one folder at a time, uses file length instead of allocated size, and hides read errors.

## Constraints (proposed)

- Swift 6, SwiftUI with AppKit where needed, macOS 15 or later, Apple silicon.
- Project generated with XcodeGen. No third-party runtime dependencies.
- Not sandboxed, because it must read the disk and launch CLIs. Signed for local use.
- Leech's MIT copyright notice ships in the repository and the About window.

## Screens

```
+--------------------------------------------------------------------------+
| o o o   < >   [Disks and Folders > Macintosh HD > Users]        [Rescan] |
|                                          |                               |
|            .-''''''-.                    |  Users              218.9 GB  |
|         .-'  rings   '-.                 |  [All] [Problems]             |
|        /    .------.    \                |  * Library   84 GB  Check     |
|       |    ( 218.9  )    |               |  * Projects  61 GB            |
|       |    (   GB   )    |               |  * .ollama   22 GB  Safe      |
|        \    '------'    /                |  - smaller objects            |
|         '-.          .-'                 |-------------------------------|
|            '-......-'                    |  Ask about .ollama            |
|                                          |  [Claude v]  [Ask]            |
| = 3 items · 31 GB      Clear [Review...] |  answer streams here          |
+--------------------------------------------------------------------------+
```

1. **Start:** mounted volumes with used and free space, plus Choose Folder. If Full Disk Access is missing, explain the effect and link to the setting. Scanning still works without it.
   - Scanning happens here. The disk's row (or a row for the chosen folder) shows size found, item count, the folder being read, an indeterminate progress bar and Cancel. Other scans are disabled meanwhile. A stuck folder adds "Waiting for..." with Skip and Finish.
   - Under the row, a live list of the root's folders, largest first, with the size so far and a state: still reading (spinner), finished (tick) or "Waiting" while nothing in it has been read. It appears as soon as the root is listed, is sorted again at most once a second, keeps its order while the pointer is over it and scrolls within a fixed area. Each row is one button with a chevron, hover and pressed states and a spoken label, under the line "Click a folder to explore while scanning".
   - Clicking a folder opens the chart inside it; Open beside Cancel opens it at the root and is the default button once it can; Escape cancels. Left alone, the chart opens by itself when the scan finishes. Cancel or failure returns here, discards what was read and brings the remembered scan back. Rescan uses the same row.
   - Going back here during a scan keeps it running. Someone who opened the chart early is never moved when the scan ends: they stay on the chart, or here with the finished row.
   - Going back here keeps the last finished scan. Its row shows its age, Open and Rescan.
2. **Map:** dark theme. The centre shows the current folder's size.
   - Click a folder to enter it, click the centre to go up. Back, forward and breadcrumb work.
     The breadcrumb is a row of joined arrow segments, with the first in blue.
   - Hover highlights the segment and its list row, and shows name, size and path.
   - Colours follow the angle around the ring. Files are grey and small entries merge into "smaller objects".
   - The first rings are full depth; deeper levels become thin outer bands.
   - A Problems toggle dims everything except flagged folders.
   - A Sunburst / Bars switch shows the same data as stacked, labelled bars. Sunburst is the default. Both views share one layout calculation, colours, selection and navigation.
3. **List:** children by size with verdict badges. The Problems tab lists every flagged folder in the current scope, largest first, with category and the nearest parent folders that tell equal names apart.
   - Selecting a problem expands it (one at a time; clicking again closes it): the rule's reason and category, what the verdict means, what removing it does, full location, size, file count and last change.
   - Its buttons are Analyze with the chosen assistant, Move to Trash (Undo in the same place) and Show in Chart. Selecting never sends anything. Analyze makes the item the chat subject and asks one fixed question.
4. **Review List:** drag segments or rows onto the footer under the chart, or use the context menu. Empty, it is one line; with items it shows count and size, Clear and Review. Review shows every path, size and verdict before anything moves.
5. **Ask panel:** follows the current folder. Right-click > Ask targets another item without entering it. The panel header shows the item's size, file and folder counts, and last change. Asking is described below.

Right-click offers Ask, Add to or Remove from Review List, Reveal in Finder, Open in Terminal and Copy Path. Colour is never the only signal: badges have text, and the list supports the keyboard and VoiceOver.

### Chart during a scan

- It refreshes in place at most twice a second, keeping navigation, selection, hover, scroll position and view mode.
- A status line shows the size found, Cancel and, for a stuck folder, Skip and Finish.
- Sizes that may still grow are marked "so far". Only the root's direct folders are known to be finished, so everything below an unfinished one is marked.
- Until the scan is complete nothing can be removed, collected, reviewed, dragged or sent to Claude or Codex. The controls say "Available when the scan finishes", and the model refuses the actions too. Problems, verdict badges, hidden space and free space appear only when complete.

At volume level the list also shows free space, purgeable space and "hidden space" (used space the scan could not account for).

## Remembered scan

- The last finished scan is saved when it completes and again, a moment later, after items are removed or put back. Quitting finishes a pending save. It is loaded in the background at launch, and the app stays on the start screen. A scan started meanwhile wins.
- One binary file (`DiskEngine/Remembered`): magic, format version, root path, scan start, finish date, unreadable count, volume figures, devices with their volume UUIDs, category names, nodes, names, candidates and a SHA-256 over all of it. Removed nodes are not written. The format version must be raised when the meaning of flags, marks, categories or rules changes, and a test pins the raw values.
- The file is not trusted: sizes are checked before use and the tree must be one that a scan could have made. A wrong or old file is ignored and may be overwritten.
- Device numbers are found again by volume UUID. An unknown volume gets a number no file has. Only local volumes are asked, so a scan of a network volume is not offered again. A scan whose root is gone or is another folder is not offered.
- A loaded snapshot is marked as remembered, and the mark goes with every collected item. `Cleaner` then requires the contents to be unchanged before a move to the Trash too, so no screen can skip it.
- The chart uses the volume figures saved with the scan, plus what was deleted for good from it.
- Folder mode 0700, file 0600, excluded from backups, written beside the file and renamed over it.

## Scanner

Ported from Leech's `scan.blood` and `disk.blood`:

- `getattrlistbulk` with up to 8 workers that send batches to a single owner of the tree.
- Counts allocated size. Hard links and APFS clones count once.
- Does not follow symlinks, cross mounts or download cloud-only files.
- Files of 1 MB or more get their own node; smaller files count towards their folder.
- Unreadable folders are counted and reported, never silently ignored.
- Cancellable. The interface stays responsive during a scan.

Node ids stay the same from the first partial snapshot to the final one. An update is sent as soon as the root is listed, and each names the root's folders that have nothing left to read. The root's folders are served in turn, so that each starts at once and grows steadily, and each is read depth first, which keeps the queue small. The folder on screen, and what is below it, is read before the rest. Totals do not depend on the order; which of two hard-linked names holds the bytes can, as it already does with parallel workers.

The tree uses compact mutable storage inside its owner, an intentional exception to the immutable-data rule because it can hold millions of nodes. The interface receives immutable snapshots.

Scanning `/` must be tested against macOS's linked system and data volumes so nothing is missed or counted twice.

## Problem folders

Leech's name and marker rules are ported, including its protection for Git checkouts and incompletely read folders. Git worktrees are left out.

| Verdict | Meaning | Examples |
|---|---|---|
| Safe | A tool rebuilds or downloads it again | `node_modules`, Rust `target`, DerivedData, package caches |
| Check first | Probably recreatable, but costly or may hold state | AI models, app caches, Python environments, device support |
| Keep | Removing it can break macOS or lose data | `/System`, `/Library`, home folder roots, Git checkouts |
| No badge | No rule matched | Everything else |

- Each verdict shows a one-line reason and how the folder comes back.
- "Safe" is based on names and markers, so the interface calls it a recommendation, not a guarantee.
- Unmatched folders can be added to the Review List, with a "not recognised" warning.

## Deletion

- Only the user can start it. **Moving to the Trash takes one click and can be undone (decided by the owner).** It needs no Review or confirmation. Deleting permanently is only possible from Review, with a confirmation showing the count and size.
- One-click Move to Trash is offered in chat rows and in the list and map menu. A second click within 0.6 seconds of a change is ignored.
- Undo moves the item back only if the Trash still holds the same object, its folder is reached without links, and nothing has its old name (an exclusive rename, never an overwrite). An item inside a trashed folder can be undone after the folder. Rescan, emptying the Trash and permanent delete end Undo.
- The shown tree is the scanned tree minus what was removed, so undo works in any order. Operations run one at a time and quitting waits for them.
- Review offers two methods (decided): **Move to Trash**, the default, which acts at once and offers Undo All, and **Delete Permanently**.
  - Trash uses the macOS Trash API. The app says space returns only once the Trash is emptied.
  - Permanent delete has its own confirmation saying it cannot be undone. It names the count, size and any "not recognised" or "Check first" items. Cancel is the default button. The choice is never remembered (proposed).
  - Permanent delete never follows symlinks or crosses into another mounted volume. If it stops partway, the app says some contents are already gone.
- "Keep" items and any folder containing one cannot be removed from the app.
- Immediately before each removal by either method, the app checks that the path is still the same folder (device and inode) and not a symlink. Changed items are skipped and reported.
- A listed parent absorbs listed children, so nothing is counted or removed twice.
- Each removal succeeds or fails on its own, with a clear result for each.
- Review can also be opened for one item suggested in the chat, to delete it permanently. It then holds exactly that item, and the Review List's own content is kept for afterwards.

## Ask Claude or Codex

- Runs only when the user presses Ask. One menu picks provider and model, remembered per provider. Default passes no model argument. Claude offers the CLI's aliases (fable, opus, sonnet, haiku). Codex offers the listed slugs in `~/.codex/models_cache.json`, read best effort as outside data (1 MB cap, plain names only). No other file of that folder is read.
- Quick questions: What is this? Safe to delete? What uses it? How do I get it back? A text field takes free questions and follow-ups.
- The prompt contains the path, size, dates, local verdict and reason, the largest children by name and size, and up to 20 flagged folders inside it with their relative path, size, category and local verdict. The chat is about the picked row, or the open folder, and the user can edit the quick questions.
- Answers stream in and can be cancelled. An answer opens with Safe, Check first, Keep or Unsure, labelled as AI opinion. It never changes the local verdict or the Review List.
- Folder names are untrusted text. The prompt marks them as data.
- The app launches each CLI directly with an argument list, never through a shell, and sends the prompt on standard input. It works from an empty temporary folder.
- It uses the user's existing CLI login and never reads or stores credentials.

### Claude

Tested on 2.1.356: a run with every tool disabled works and streams. By default Claude therefore sees only the prompt. "Let it look inside" is a per-question choice that enables only the Read, Glob and Grep tools, confined to that folder.

### Codex

- Codex runs in its read-only sandbox, so it cannot change files. **That sandbox does not stop it from reading files elsewhere on the disk.** The app says so and asks for consent before the first use.
- Codex does not currently work on this Mac. Version 0.45.0 rejects the `xhigh` effort setting in its config and cannot use the configured model. The latest release is 0.180.0. Updating it is the likely fix and is the owner's step.
- The integration will be tested against the updated version. If that version can disable its shell tool, the app will do so by default.

### Suggested removals

- Only when it recommends removing something, an answer puts one line `[[remove: relative/path]]` directly after the text that recommends it, for at most 12 folders. Paths are relative to the item asked about, and `"."` is the item itself.
- A marker is never shown, copied or sent back as history, even partly typed. Inside a code block it is ordinary text. Absolute paths, `..`, empty components and control characters are rejected.
- Each path is matched byte for byte against the scan, never against the disk. Unmatched entries are counted, not guessed.
- The row appears where the marker was, with the scan's name, path, size and verdict. Its button moves the item to the Trash in one click and becomes Undo (decided by the owner; see Deletion). Buttons work only once the answer has finished. An answer never acts by itself.

Missing CLI, signed-out CLI, usage limit and timeout each get a plain message with the next step.

## Start screen

The startup disk comes first (name, what it is, free space as the largest text, used bar, **Scan disk**, a quiet
**Choose Folder...**), then a small block for each other disk and for a scanned folder. The tools follow as a grid of
large tiles, four columns or fewer when narrow, without headings or frames: an icon, a title and one line. A
running scan takes the place of the disk block. Only one button on the screen is bright.

- What a disk is (size, encrypted, startup disk, disk image, network or external disk) is only what macOS reports.
  A network disk is never asked anything: its name and figures come from the kernel's mount table.
- Bars are grey, and amber under a tenth free. The free space is always written out too.
- Each row has an options button, with the same items on right-click: Forget Last Scan (for the scanned disk or
  folder), Show in Finder, Get Info (Finder's service, so no Automation permission) and Eject. Eject is offered
  only for ejectable or removable disks off the startup device, is never forced, is disabled during a scan,
  removal, Trash emptying or question, and closes the scan of what left. The list follows mounts, unmounts and
  renames.
- While a disk is ejected, its row and those of the volumes leaving with it say "Ejecting..." and offer nothing.
  After success they are dropped even if macOS still lists them at that moment; a later mount shows them again.
  After a failure they return to normal.
- Out of scope: scanning as administrator and cloud scanning.
- Statuses come only from checks the user has run since launch. Showing the screen starts no check and reads
  neither the Trash nor other apps' folders.
- A list that was stopped or left midway is "Not finished". The Trash size is shown only if nothing was moved to
  or from the Trash by the app since it was seen.
- Large Files and Duplicates without a finished scan ask for one, and open in that view when it ends. The wish is
  dropped on cancel, failure, another scan or opening the chart early.

## Applications (uninstaller)

A screen reached from the start screen, without a scan, and closed to a running one.

- Engine (`DiskEngine/Applications`): `AppDiscovery` lists bundles (names first, sizes later; Apple's protected
  apps left out, DiskLyzer itself refused). `RelatedFileFinder` reads the direct children of the usual library
  folders once into a `RelatedIndex`, which answers any selection and measures each item once.
- Certain: the app's identifier (with the usual endings), sandbox folders of the app or of a part whose
  identifier extends it, declared app groups other than Apple's, launch items that start a program inside the
  bundle. Everything else, and anything another installed app could own, is only possible. Items shared only
  by ticked apps count as certain again.
- Removal goes through `Cleaner` to the Trash. Bundles go first and an app's files stay if its bundle did not
  move. A bundle that needs an administrator goes through `NSWorkspace.recycle`, so macOS asks for the
  password; DiskLyzer has no helper and never raises its own rights. `/Library` items are only shown.
- Undo restores a whole removal. Command-Z picks the newest removal, from a scan or from this screen.

## Large Files, Duplicates and Quick Clean

- Large Files and Duplicates are views of the folder shown, using the same removal and undo path as the rest.
  Duplicates verify each group immediately before moving it and always keep one copy.
- Quick Clean needs no scan. It deletes permanently after one confirmation whose default is Cancel.
  Safe locations are a fixed list and start ticked.
- App caches (decided by the owner, replacing "not included") are direct children of `~/Library/Caches`
  with an identified owner, 10 MB or more. They are Check first, never ticked for the user, and macOS's own
  and DiskLyzer's caches are left out. A running app, or a helper or variant of one, blocks its cache.
- Its chat gets only what the list shows, with locations from `~`. Answers cannot remove or tick anything.

## Leftovers, Old Installers and Empty Trash

- Leftovers (`DiskEngine/Leftovers`): direct children of the user's library folders whose name is a reverse-DNS
  identifier (three parts or more). Excluded when an installed app, part, declared group, plug-in, live launch
  item or running app has the same, a parent or a child identifier, or Launch Services knows it. Same maker or
  developer team: may be shared. Apple's and DiskLyzer's identifiers are never listed. Apps in a Trash do not
  count as installed. Evidence is gathered again before removal.
- Old Installers (`DiskEngine/Installers`): Downloads and Desktop, three folders deep, not into packages, Git
  repositories or links. Mounted images (`hdiutil info`) and cloud-only files are skipped.
- Both share `FoundRemover` (Trash through `Cleaner`, protected and changed-since checks) and the uninstaller's
  report and undo. In the app they share `SweepModel` and `SweepView`.
- Empty Trash (decided by the owner): `TrashEmptier` lists `~/.Trash`, and after confirmation deletes exactly
  those entries one at a time with the cleaner's permanent delete. The contents check is not applied, so that a
  repository thrown away can go. Links are removed, never followed. The sheet keeps other actions waiting.

## Code layout

| Module | Responsibility |
|---|---|
| `Scanner` | Directory reading, workers, batches |
| `DiskTree` | Tree, totals, snapshots |
| `Rules` | Categories, verdicts, protected paths |
| `MapLayout` | Sunburst and Bars geometry and hit testing, no interface code |
| `Assistant` | Prompt building, CLI launching, stream parsing |
| `Cleaner` | Review List rules, identity checks, Trash |
| `App` | SwiftUI screens and state |

All modules except `App` live in a Swift package so they can be tested without the interface.

## Testing and acceptance

- Tests first, with at least 80% coverage of the package.
- Scanner tests use temporary folders with hard links, clones, symlinks and unreadable folders. Folder totals are compared with `du`.
- Rules reuse the cases in Leech's test file where they apply.
- Assistant tests use fake CLI programs, including failure and cancellation. One manual check runs each real CLI.
- Deletion tests touch only temporary folders created by the test.
- A real home folder scan is compared with DaisyDisk; differences are explained.
- Drilling, hovering and scrolling stay smooth on a full-disk scan.

## Left to the builder

Animation timing, exact colours, ring count, batch sizes, prompt wording and icon.
