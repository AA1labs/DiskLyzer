# DiskLyzer guide

How each part of the app works, in detail. The [readme](../README.md) has the short version.

## The start screen

The start screen shows what each disk is and how much of it is free, with **Scan disk** and **Choose Folder...**
for the startup disk. A bar turns amber when under a tenth is free. The **...** button beside a disk, or a
right-click, has Forget Last Scan, Show in Finder, Get Info and, for ejectable or removable disks, Eject, which is
never forced and ejects the other volumes on the same device too. A disk being ejected says so until it is done,
then leaves the list. Below the
disks are the tools as large tiles: Quick Clean, Trash, Large Files, Duplicates, Applications, Leftovers and Old
Installers. A tile shows what the last check found, and otherwise what it is for. Opening the app checks nothing.
Large Files and Duplicates need a scan, and offer to start one. The Trash size is dropped after DiskLyzer moves
something to or from the Trash.

A scan runs on the start screen, which shows an animated ring, the size found so far, **Open** and **Stop**.
For a whole disk a thin bar shows about how much of the used space has been found; a folder has no bar. **Open**
(Return) shows the chart while the scan goes on, and Escape stops the scan. The folder on screen is read first.
If you do nothing, the chart opens when the scan has finished.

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

## Rescan

**Rescan** reads only the folders that changed since the scan and takes the rest from memory, so it is much
quicker. While the app runs, macOS tells it which folders changed. Those folder paths are kept in memory only
and nothing is sent anywhere. After a relaunch, changes since a scan less than a day old are asked for in the
background, and the wait is never yours: if the answer is not in yet, everything is read.

Everything is also read when so much changed that it is quicker, after a macOS update, more than a week after
the last scan that read everything, or when macOS cannot say for certain what changed. **Full Rescan**
(Option-Command-R, or the disk's "..." menu) does so whenever you like.

A fast rescan can differ a little from a full scan. A file under 1 MB that an app still holds open, and changes
inside it, show up once it is closed. A small file given a second name or copied as a clone may be counted
twice; if this could add up to more than 50 MB, everything is read. Before anything is removed, it is checked
again on disk.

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

- **Developer files** (Safe) are caches from a fixed list. Only these start ticked.
- **Web caches** of apps built on Chromium or Electron, **App caches** (including those of sandboxed apps, with
  Full Disk Access) and **Old logs** (older than 30 days) are **Check first** and start unticked, every time.
- Caches of Apple's apps and of macOS are listed under **Managed by macOS** and never removed, except a few
  ordinary apps such as Safari and Music. Small caches (under 10 MB) are only counted.
- One row per app. A cache whose app is not known says so: quit your apps first.
- Rows of a running app cannot be ticked, and apps are looked for again just before each removal.
- Click a row for what it is and how it comes back. Only the box ticks it.
- Deleting is **permanent** and asks first. The Trash is emptied only if you press **Empty Trash...** and confirm.
- **Ask Claude** or **Codex** about all suggestions or one. The prompt holds names, locations from `~`, sizes,
  dates, the app's verdict and free space. Answers are advice and never change a tick.

## Applications

**Applications** on the start screen lists the apps in `/Applications` and `~/Applications` and needs no scan.
Tick one or more to see the files that belong to them. The first time you open it, the list appears once
all sizes are measured. Back works meanwhile. Later openings show the list at once.

- Ticked from the start: files that carry the app's identifier, its container, and the shared folders only
  its signature declares. **Possibly related** (name, maker or shared matches) starts unticked. Apple's shared
  folders are always in that group.
- Items in `/Library` are listed under **Needs an administrator, not removed** and are never moved.
- **Move to Trash** acts at once. A running app has to quit first (**Quit Apps** asks it in the usual way).
  Files of an app that could not be moved stay.
- Apps that need an administrator are handed to Finder together, and you are asked for your password once.
  The first time, macOS also asks whether DiskLyzer may control Finder (System Settings, Privacy & Security,
  Automation). **Undo** asks Finder again. If Finder renamed an app in the Trash because of a name already
  there, use **Put Back** in Finder.
- **Undo**, or Command-Z, puts the whole removal back until you empty the Trash or quit the app.

## Leftovers and Old Installers

Both open from the start screen and need no scan. Nothing is ticked at first, everything is **Check first**,
and **Move to Trash** has one **Undo** for the batch. What was found, here and in Quick Clean, stays until you
quit, with its age beside **Check Again**.

- **Leftovers** lists files in `~/Library` that are named after an app identifier (such as
  `com.example.app`) for which no app is found: in the Applications folders, on mounted drives, by Launch
  Services, by Spotlight, among plug-ins, background items and running apps. Parts of installed apps are left
  out. Files of the same maker or developer team as an installed app are listed under **Check first: may be
  shared**, with a **Select All** of their own that the first one never touches. Apple's files and plain names such as `Slack` are never listed. An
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
Clean and in the message after a move to the Trash. It asks
once, then deletes for good what was in the Trash when it asked, including things other apps put there.
Items that arrive later, locked items and items without permission stay and are listed. Only `~/.Trash` is
emptied. Trash on other drives and in iCloud is not. It needs Full Disk Access to read the Trash. If something
stayed for lack of permission, **Empty with Finder...** empties all of the Trash, on other drives too. Afterwards
there is no Undo for what was deleted.

## Updates

DiskLyzer checks the latest GitHub release once a day and, unless you turn it off, downloads a newer version and
installs it when you quit. It may also ask you to restart it to finish. It never restarts itself while a scan, a
removal, an uninstall or emptying the Trash is running. **Check for Updates...** in the DiskLyzer menu looks at
once. In Settings, **Updates** turns the daily check or the automatic install off and shows when it last checked.
An update is installed only if it carries DiskLyzer's signature. No information about your Mac is sent.

Version 0.9.0 has no updater. Download the newer version once by hand, or with Homebrew, and it keeps itself up
to date from then on.

## Full Disk Access

Without it some folders cannot be read. They show as hidden space and cannot be removed from the app. Grant it in
System Settings, Privacy & Security, Full Disk Access, then reopen the app.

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
