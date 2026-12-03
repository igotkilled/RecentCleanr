# RecentCleanr for macOS (`v1.0`)

**RecentCleanr** is a lightweight, native macOS menu bar privacy utility (`LSUIElement`, zero Dock icon clutter) that wipes recent files, recent folders, Dock right-click file menus, Open/Save dialog locations, media playback histories, and QuickLook cached thumbnails across macOS in a single click—or automatically on a background schedule and when your Mac locks or sleeps.

---

## 📸 Screenshots

| One-Click Clean & Summary | Apps & Scope Control | Schedule & Privacy Triggers |
| :---: | :---: | :---: |
| ![Clean Tab](docs/screenshots/clean-tab-v1.0.png) | ![Apps & Scope](docs/screenshots/apps-scope-v1.0.png) | ![Schedule & Settings](docs/screenshots/schedule-tab-v1.0.png) |

---

## ✨ Core Features

- **All App `File > Open Recent` & Dock Right-Click Menus (`*.sfl*`)**:
  - Sweeps `~/Library/Application Support/com.apple.sharedfilelist/com.apple.LSSharedFileList.ApplicationRecentDocuments/` across **every installed macOS app**—including **Preview**, **VLC** (Dock right-click recent files & menu), **QuickTime Player**, **TextEdit**, **Pages**, **Numbers**, **Keynote**, **Final Cut Pro**, **iMovie**, **GarageBand**, **Photoshop**, **Acrobat**, **Pixelmator Pro**, **Affinity**, **Infuse**, **Simple Comic**, **Keka**, **The Unarchiver**, and any newly installed native apps.
  - Restarts `sharedfilelistd` and broadcasts `com.apple.sharedfilelist.change` so **Dock right-click menus** and currently open apps drop their cached recent lists immediately without restarting or flashing your Dock.
- **Finder `Go > Recent Folders`, Searches & History**:
  - Clears `FXRecentFolders` (`Finder > Go > Recent Folders`), `Go to Folder…` path history, recent move/copy destinations, and recent Finder search queries.
  - **Transfer-Safe Finder Refresh**: Inspects `CoreGraphics` window bounds before refreshing Finder—if you have an active file Copy, Move, or Delete progress window open, RecentCleanr clears preferences immediately and automatically waits until your file transfer completes before refreshing Finder.
- **System-Wide Open & Save Dialog "Recent Places"**:
  - Wipes `NSOSPRecentPlaces`, `NSNavRecentPlaces`, `NSNavLastRootDirectory`, and `*NSOSPLastRootDirectory` across `openAndSavePanelService`, `NSGlobalDomain`, all `~/Library/Preferences/*.plist` domains, and all sandboxed app containers (`~/Library/Containers/*`)—so clicking **Open**, **Upload**, or **Attach** in Safari, Chrome, Vivaldi, Discord, Signal, or any other app never opens back into your last private folder.
- **Media Players & Viewers Deep Clean**:
  - **VLC**: Clears `recentlyPlayedMedia` resume timestamps, `recentlyPlayedMediaList`, `ml.xspf` Media Library tracks, and saved window state.
  - **QuickTime Player & Preview**: Clears recent document records, last-played URLs, and saved window states.
  - **IINA & mpv**: Purges `history.plist` and `watch_later` resume hashes.
  - **Qt Apps, Infuse, HandBrake, Elmedia, Movist, 5KPlayer, Syncplay, Avidemux & OBS Studio**: Clears `FileDialog.history` and last source/destination directories.
- **Creative, PDF & Office Apps + QuickLook Cache**:
  - Clears custom MRU lists in **Adobe Acrobat / Reader** (`DC.AVGeneral.RecentFiles`), **Photoshop / Illustrator / Lightroom**, **Aseprite** (`[RecentFiles]` & `[RecentPaths]`), **Microsoft Word / Excel / PowerPoint**, **Pixelmator Pro**, **Affinity**, **Simple Comic**, and **Apple iWork / Pro Apps**.
  - Runs `qlmanage -r cache` to purge cached **QuickLook preview thumbnails** of viewed videos, images, and PDFs.
- **Opt-In Developer & System Categories** *(Off by default so dev workflows stay untouched unless desired)*:
  - **Code Editors Recent Workspaces** (Xcode, VS Code, Cursor, Zed, BBEdit, CotEditor)
  - **Dock Recent Applications Strip** (`com.apple.dock` `recent-apps`)
  - **Terminal & Shell Command History** (`.zsh_history`, `.bash_history`, `.lesshst`, Python & Node REPLs)
- **Automatic Scheduling & Lock/Sleep Triggers**:
  - Run automatically every **5m**, **15m**, **30m**, **1h**, **2h**, **6h**, **12h**, or **24h**.
  - **Clean on Lock / Sleep**: Automatically wipes recent histories the moment your screen locks or your Mac goes to sleep.
  - **Launch at Login** & **Clean on Startup** toggles built in.
- **Zero-Knowledge Privacy**:
  - RecentCleanr **never** logs, records, or stores any filenames or folder paths—cleanup summaries track category item counts only.

---

## 📦 Installation

### Option 1: Download Prebuilt Installer (`.dmg` or `.pkg`)
Download the latest Universal (`arm64` + `x86_64`) release from the [**Releases**](../../releases) page:
- **`RecentCleanr-1.0.dmg`** *(Recommended)*: Open the disk image and drag **RecentCleanr.app** into your **Applications** folder.
- **`RecentCleanr-1.0-Installer.pkg`**: Double-click to run the standard macOS Installer wizard, which installs **RecentCleanr.app** directly into `/Applications`.

> **Note for First Launch**: If macOS Gatekeeper prompts when opening an unsigned community build, right-click `RecentCleanr.app` → **Open**, or run `xattr -cr /Applications/RecentCleanr.app`.

### Option 2: Build from Source
Requires macOS 14.0+ and Xcode Command Line Tools (`swiftc`).

```bash
git clone https://github.com/igotkilled/RecentCleanr.git
cd RecentCleanr
./build.sh --install
```

To build both the `.dmg` disk image and `.pkg` installer package locally:
```bash
./package.sh
```

---

## 🔐 One-Time Full Disk Access Setup

macOS TCC protects `~/Library/Application Support/com.apple.sharedfilelist/` (which backs Dock right-click recent file lists and app `File > Open Recent` menus) as well as sandboxed app containers (`~/Library/Containers/`).

1. Launch **RecentCleanr** and click the **sparkles (`✨`)** icon in your menu bar.
2. Click **Open Settings** in the setup banner (`System Settings > Privacy & Security > Full Disk Access`).
3. Toggle **RecentCleanr** ON (or click **Show App in Finder** and drag `/Applications/RecentCleanr.app` into the list).
4. The status badge in the top-right immediately turns green (**Full Access**).

---

## 🛠 How It Works

RecentCleanr is written in pure Swift & SwiftUI using native macOS frameworks (`AppKit`, `SwiftUI`, `CoreServices`, `CoreGraphics`, `ServiceManagement`, and `UserNotifications`) with zero external dependencies:
- **Live Dock & Menu Flushing**: Removes `.sfl` / `.sfl2` / `.sfl3` / `.sfl4` files, restarts the user `sharedfilelistd` XPC agent, and posts the `com.apple.sharedfilelist.change` Darwin notification so `Dock.app` and open Cocoa apps refresh their recent menus in place.
- **Preferences & Sandbox Sync**: Uses `CFPreferences` APIs for standard domains and atomic binary `PropertyListSerialization` updates (followed by a user `cfprefsd` reload when needed) for sandboxed container domains, removing only targeted recent/MRU keys while leaving all other app settings untouched.

---

## 📄 License

Released under the [MIT License](LICENSE).
