# SnapShelf

A Mac app to sort your Snapchat Memories export: cull the junk, make albums, find people and places,
then save a clean library with correct dates and locations.

Runs on **Apple Silicon and Intel** Macs with **macOS 13 Ventura or later**. Everything happens on your Mac,
and your export is never modified.

## What it does

- Restores each memory's date, time and location from Snapchat's history file
- Puts your captions and stickers back on photos and videos, keeping the clean original too
- Keyboard culling: `←` `→` move, `K` keep, `X` trash, `F` favorite, `1`-`9` albums, `⌘Z` undo
- Finds identical copies, near-identical shots, black frames and tiny clips
- Groups bursts and trips into events, with a map
- Search by content ("dog", "beach"), and group people in photos **and videos**
- Exports to `Year/Month` and `Year/Event` folders

## 1. Get your Snapchat data

1. Sign in at <https://accounts.snapchat.com> and open **My Data**.
2. Turn on **Export your Memories** and include the **JSON** files. Choose all dates.
3. Download **every** ZIP from the email Snapchat sends you.
4. Unzip them all into one folder. Unzip with Finder (double-click): the app uses each file's
   modification time to match it to the history, so avoid tools that reset those times.

Memories in "My Eyes Only" are not part of the export. Move them out of it first.

## 2. Install

1. Download `SnapShelf-x.y.z.dmg` from [Releases](https://github.com/Octavian-Mihai/snapshelf/releases).
   One download works on both Apple Silicon and Intel.
2. Open it and drag **SnapShelf** to **Applications**.
3. The app is free and not notarized by Apple, so the first launch is blocked. Open it once, close the
   warning, then go to **System Settings › Privacy & Security** and click **Open Anyway**.
   (On macOS 13 and 14 you can instead right-click the app and choose **Open**.)

## 3. Use it

1. Choose **Open Snapchat Export** and pick the folder that holds everything you unzipped.
2. Cull, make albums, check **Duplicates & junk**, and run **People** if you want.
3. Open **Export**, pick a destination folder (not inside the export) and click **Export**.

Check **Missing files** in the sidebar: it lists memories Snapchat's history mentions that are not on disk.

## Build from source

You need Xcode 15 or later.

```bash
git clone https://github.com/Octavian-Mihai/snapshelf.git
cd snapshelf
swift test
./scripts/build-app.sh
```

The app and `.dmg` appear in `dist/`. An app you build yourself opens without the warning.

## Privacy

No account, no analytics, no uploads. The only network use is Apple's map tiles on the Map screen.
The app keeps its catalog, including face data, in `~/Library/Application Support/SnapShelf`;
delete that folder to erase it. Exported files contain the date and GPS location of each memory,
so remember that before sharing them.

## Limits

- Matching is by time, so two memories taken within seconds of each other may swap locations.
  These are marked "approximate".
- Face grouping makes mistakes, especially with blurry, side-on or very brief faces. You can merge,
  rename and remove.

## Credits and license

MIT, see [LICENSE](LICENSE). City names from [GeoNames](https://www.geonames.org) (CC BY 4.0).
Face recognition by [SFace](https://github.com/opencv/opencv_zoo/tree/main/models/face_recognition_sface)
(Apache 2.0). The idea of restoring dates and captions from the export was inspired by
[MemorEasy](https://github.com/bransoned/MemorEasy); no code was copied.

SnapShelf is not affiliated with or endorsed by Snap Inc.
