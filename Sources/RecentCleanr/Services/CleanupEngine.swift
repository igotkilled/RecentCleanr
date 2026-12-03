import AppKit
import CoreGraphics
import CoreServices
import Darwin
import Foundation

@_silgen_name("notify_post")
private func darwin_notify_post(_ name: UnsafePointer<CChar>) -> UInt32

struct CleanupOptions: Sendable {
    var enabledCategories: Set<CleanupCategory>
    var relaunchFinderWhenIdle: Bool
    var forceRestartDock: Bool
}

enum CleanupEngine {

    static func runCleanup(
        options: CleanupOptions,
        trigger: CleanupTrigger
    ) -> CleanupReport {
        let startTime = CFAbsoluteTimeGetCurrent()
        let hasFDA = PermissionMonitor.checkFullDiskAccess()
        let home = NSHomeDirectory()

        var stats: [CategoryCleanupStat] = []
        var needsSFLFlush = false
        var modifiedContainerPlists = false
        var finderRefreshDeferred = false

        // 1. All App "Open Recent" & Dock Right-Click Menus (.sfl*)
        if options.enabledCategories.contains(.appRecentDocuments) {
            let (count, note, flushed) = cleanAppRecentDocuments(home: home, hasFDA: hasFDA)
            if flushed { needsSFLFlush = true }
            stats.append(CategoryCleanupStat(category: .appRecentDocuments, itemsCleaned: count, note: note))
        }

        // 2. Apple Menu Recent Items & Servers
        if options.enabledCategories.contains(.appleMenuRecents) {
            let (count, flushed) = cleanAppleMenuRecents(home: home, hasFDA: hasFDA)
            if flushed { needsSFLFlush = true }
            stats.append(CategoryCleanupStat(category: .appleMenuRecents, itemsCleaned: count, note: nil))
        }

        // Flush sharedfilelistd once after removing .sfl* files so Dock & open apps drop cached lists immediately
        if needsSFLFlush {
            flushSharedFileListDaemon(forceRestartDock: options.forceRestartDock && !options.enabledCategories.contains(.dockRecentApps))
        }

        // 3. Finder Recent Folders, Searches & Go-to-Folder History
        if options.enabledCategories.contains(.finderRecents) {
            let (count, deferred, note) = cleanFinderRecents(relaunchWhenIdle: options.relaunchFinderWhenIdle)
            finderRefreshDeferred = deferred
            stats.append(CategoryCleanupStat(category: .finderRecents, itemsCleaned: count, note: note))
        }

        // 4. Open & Save File Dialog "Recent Places" & Last Folders
        if options.enabledCategories.contains(.openSavePanels) {
            let (count, touchedContainers) = cleanOpenSavePanels(home: home, hasFDA: hasFDA)
            if touchedContainers { modifiedContainerPlists = true }
            stats.append(CategoryCleanupStat(category: .openSavePanels, itemsCleaned: count, note: nil))
        }

        // 5. Media Players & Viewers Deep Clean (VLC, QuickTime, Preview, IINA, mpv, Infuse, Qt, etc.)
        if options.enabledCategories.contains(.mediaPlayers) {
            let (count, touchedContainers) = cleanMediaPlayers(home: home, hasFDA: hasFDA)
            if touchedContainers { modifiedContainerPlists = true }
            stats.append(CategoryCleanupStat(category: .mediaPlayers, itemsCleaned: count, note: nil))
        }

        // 6. Creative, PDF & Office Apps (Acrobat, Photoshop, Aseprite, Office, iWork, Pro Apps)
        if options.enabledCategories.contains(.creativeAndOffice) {
            let (count, touchedContainers) = cleanCreativeAndOffice(home: home, hasFDA: hasFDA)
            if touchedContainers { modifiedContainerPlists = true }
            stats.append(CategoryCleanupStat(category: .creativeAndOffice, itemsCleaned: count, note: nil))
        }

        // 7. Code Editors (Opt-in)
        if options.enabledCategories.contains(.codeEditors) {
            let count = cleanCodeEditors(home: home, hasFDA: hasFDA)
            stats.append(CategoryCleanupStat(category: .codeEditors, itemsCleaned: count, note: nil))
        }

        // If any sandboxed container plists were edited on disk, reload user cfprefsd so cached domains refresh
        if modifiedContainerPlists {
            reloadUserPreferencesDaemon()
        }

        // 8. QuickLook Thumbnail Cache
        if options.enabledCategories.contains(.quickLookCache) {
            let ok = cleanQuickLookCache()
            stats.append(CategoryCleanupStat(category: .quickLookCache, itemsCleaned: ok ? 1 : 0, note: ok ? "Thumbnails reset" : nil))
        }

        // 9. Dock Recent Applications Strip (Opt-in)
        if options.enabledCategories.contains(.dockRecentApps) {
            let count = cleanDockRecentApps()
            stats.append(CategoryCleanupStat(category: .dockRecentApps, itemsCleaned: count, note: nil))
        } else if options.forceRestartDock && !needsSFLFlush {
            runProcess("/usr/bin/killall", arguments: ["Dock"], timeout: 3.0)
        }

        // 10. Shell Command History (Opt-in)
        if options.enabledCategories.contains(.shellHistory) {
            let count = cleanShellHistory(home: home)
            stats.append(CategoryCleanupStat(category: .shellHistory, itemsCleaned: count, note: nil))
        }

        let elapsed = max(0.01, CFAbsoluteTimeGetCurrent() - startTime)
        return CleanupReport(
            timestamp: Date(),
            durationSeconds: elapsed,
            trigger: trigger,
            fullDiskAccessGranted: hasFDA,
            stats: stats,
            finderRefreshDeferred: finderRefreshDeferred
        )
    }

    // MARK: - 1. App Recent Documents (.sfl*)

    private static func cleanAppRecentDocuments(home: String, hasFDA: Bool) -> (Int, String?, Bool) {
        guard hasFDA else {
            return (0, "Needs Full Disk Access", false)
        }

        let fm = FileManager.default
        let appRecentsDir = (home as NSString)
            .appendingPathComponent("Library/Application Support/com.apple.sharedfilelist/com.apple.LSSharedFileList.ApplicationRecentDocuments")

        var removedCount = 0
        if let files = try? fm.contentsOfDirectory(atPath: appRecentsDir) {
            for file in files where file.contains(".sfl") {
                let fullPath = (appRecentsDir as NSString).appendingPathComponent(file)
                if (try? fm.removeItem(atPath: fullPath)) != nil {
                    removedCount += 1
                }
            }
        }
        return (removedCount, removedCount > 0 ? "\(removedCount) app lists wiped" : "Already clean", true)
    }

    // MARK: - 2. Apple Menu Recent Items

    private static func clearLegacySharedFileLists() -> Int {
        typealias CreateFn = @convention(c) (CFAllocator?, CFString, CFTypeRef?) -> Unmanaged<CFTypeRef>?
        typealias SnapshotFn = @convention(c) (CFTypeRef, UnsafeMutablePointer<UInt32>?) -> Unmanaged<CFArray>?
        typealias RemoveAllFn = @convention(c) (CFTypeRef) -> OSStatus

        guard let handle = dlopen("/System/Library/Frameworks/CoreServices.framework/Frameworks/SharedFileList.framework/SharedFileList", RTLD_LAZY),
              let createSym = dlsym(handle, "LSSharedFileListCreate"),
              let snapshotSym = dlsym(handle, "LSSharedFileListCopySnapshot"),
              let removeAllSym = dlsym(handle, "LSSharedFileListRemoveAllItems") else {
            return 0
        }

        let createList = unsafeBitCast(createSym, to: CreateFn.self)
        let copySnapshot = unsafeBitCast(snapshotSym, to: SnapshotFn.self)
        let removeAll = unsafeBitCast(removeAllSym, to: RemoveAllFn.self)

        let listNames = [
            "com.apple.LSSharedFileList.RecentDocuments",
            "com.apple.LSSharedFileList.RecentApplications",
            "com.apple.LSSharedFileList.RecentServers",
            "com.apple.LSSharedFileList.RecentHosts"
        ]
        var cleared = 0
        for name in listNames {
            if let list = createList(nil, name as CFString, nil)?.takeRetainedValue() {
                var seed: UInt32 = 0
                let count = (copySnapshot(list, &seed)?.takeRetainedValue() as? [AnyObject])?.count ?? 0
                if count > 0, removeAll(list) == noErr {
                    cleared += 1
                }
            }
        }
        return cleared
    }

    private static func cleanAppleMenuRecents(home: String, hasFDA: Bool) -> (Int, Bool) {
        var count = clearLegacySharedFileLists()
        var touchedDisk = false

        if hasFDA {
            let fm = FileManager.default
            let sflRoot = (home as NSString).appendingPathComponent("Library/Application Support/com.apple.sharedfilelist")
            let prefixes = [
                "com.apple.LSSharedFileList.RecentDocuments.",
                "com.apple.LSSharedFileList.RecentApplications.",
                "com.apple.LSSharedFileList.RecentServers.",
                "com.apple.LSSharedFileList.RecentHosts.",
                "com.apple.LSSharedFileList.ProjectsItems."
            ]
            if let files = try? fm.contentsOfDirectory(atPath: sflRoot) {
                for file in files where prefixes.contains(where: { file.hasPrefix($0) }) {
                    let fullPath = (sflRoot as NSString).appendingPathComponent(file)
                    if (try? fm.removeItem(atPath: fullPath)) != nil {
                        count += 1
                        touchedDisk = true
                    }
                }
            }
        }
        return (count, touchedDisk || count > 0)
    }

    private static func flushSharedFileListDaemon(forceRestartDock: Bool) {
        runProcess("/usr/bin/killall", arguments: ["sharedfilelistd"], timeout: 3.0)
        usleep(100_000) // Allow sharedfilelistd to exit so XPC clients spawn a fresh instance on notify
        _ = darwin_notify_post("com.apple.sharedfilelist.change")
        DistributedNotificationCenter.default().postNotificationName(
            NSNotification.Name("com.apple.sharedfilelist.change"),
            object: nil,
            userInfo: nil,
            deliverImmediately: true
        )
        if forceRestartDock {
            runProcess("/usr/bin/killall", arguments: ["Dock"], timeout: 3.0)
        }
    }

    // MARK: - 3. Finder Recent Folders & History

    static func isFinderBusyWithFileOperation() -> Bool {
        guard let windowList = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] else {
            return false
        }
        for win in windowList {
            guard let owner = win[kCGWindowOwnerName as String] as? String, owner == "Finder",
                  let layer = win[kCGWindowLayer as String] as? Int, layer == 0,
                  let bounds = win[kCGWindowBounds as String] as? [String: CGFloat],
                  let height = bounds["Height"],
                  let width = bounds["Width"] else {
                continue
            }
            // Finder Copy / Move / Delete progress windows have compact height (~60..175pt) and ~380..520pt width,
            // whereas standard Finder browser/info windows are taller (>200pt).
            if height >= 36 && height <= 185 && width >= 260 && width <= 580 {
                return true
            }
        }
        return false
    }

    private static func cleanFinderRecents(relaunchWhenIdle: Bool) -> (Int, Bool, String?) {
        let domain = "com.apple.finder" as CFString
        var cleaned = 0

        // Explicitly write empty array to FXRecentFolders so Finder replaces any prior history
        if let existing = CFPreferencesCopyAppValue("FXRecentFolders" as CFString, domain) as? [Any], !existing.isEmpty {
            cleaned += existing.count
        } else {
            cleaned += 1
        }
        CFPreferencesSetAppValue("FXRecentFolders" as CFString, [] as CFArray, domain)

        let keysToClear = [
            "GoToField",
            "GoToFieldHistory",
            "RecentMoveAndCopyDestinations",
            "SGTRecentFileSearches",
            "NSOSPLastRootDirectory",
            "NSNavLastRootDirectory",
            "NSNavRecentPlaces"
        ]
        for key in keysToClear {
            if CFPreferencesCopyAppValue(key as CFString, domain) != nil {
                CFPreferencesSetAppValue(key as CFString, nil, domain)
                cleaned += 1
            }
        }
        CFPreferencesAppSynchronize(domain)

        guard relaunchWhenIdle else {
            return (cleaned, false, "Prefs cleared")
        }

        if isFinderBusyWithFileOperation() {
            return (cleaned, true, "Finder busy copying; refresh queued")
        } else {
            runProcess("/usr/bin/killall", arguments: ["Finder"], timeout: 3.0)
            return (cleaned, false, nil)
        }
    }

    static func relaunchFinderIfNowIdle() -> Bool {
        guard !isFinderBusyWithFileOperation() else { return false }
        let domain = "com.apple.finder" as CFString
        CFPreferencesSetAppValue("FXRecentFolders" as CFString, [] as CFArray, domain)
        CFPreferencesAppSynchronize(domain)
        runProcess("/usr/bin/killall", arguments: ["Finder"], timeout: 3.0)
        return true
    }

    // MARK: - 4. Open & Save Panel Recent Places (System-Wide)

    private static let openSaveExactKeys: Set<String> = [
        "NSNavRecentPlaces",
        "NSOSPRecentPlaces",
        "NSNavLastRootDirectory",
        "NSNavLastCurrentDirectory",
        "NSOSPLastRootDirectory",
        "NSRecentDocumentRecords",
        "SGTRecentFileSearches"
    ]

    private static func isOpenSaveKey(_ key: String) -> Bool {
        if openSaveExactKeys.contains(key) { return true }
        if key.hasSuffix("NSOSPLastRootDirectory") || key.hasSuffix("NSNavLastRootDirectory") {
            return true
        }
        return false
    }

    private static func cleanOpenSavePanels(home: String, hasFDA: Bool) -> (Int, Bool) {
        var cleaned = 0
        var touchedContainers = false

        // Global Preferences (.GlobalPreferences)
        for key in openSaveExactKeys {
            if CFPreferencesCopyValue(key as CFString, kCFPreferencesAnyApplication, kCFPreferencesCurrentUser, kCFPreferencesAnyHost) != nil {
                CFPreferencesSetValue(key as CFString, nil, kCFPreferencesAnyApplication, kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
                cleaned += 1
            }
        }
        CFPreferencesSynchronize(kCFPreferencesAnyApplication, kCFPreferencesCurrentUser, kCFPreferencesAnyHost)

        // Dedicated macOS Open & Save Panel XPC service domain
        let ospDomain = "com.apple.appkit.xpc.openAndSavePanelService" as CFString
        for key in openSaveExactKeys {
            if CFPreferencesCopyAppValue(key as CFString, ospDomain) != nil {
                CFPreferencesSetAppValue(key as CFString, nil, ospDomain)
                cleaned += 1
            }
        }
        CFPreferencesAppSynchronize(ospDomain)

        // Sweep all user preference domains in ~/Library/Preferences
        let prefsDir = (home as NSString).appendingPathComponent("Library/Preferences")
        let fm = FileManager.default
        let ownBundleID = Bundle.main.bundleIdentifier ?? "com.jamessavoie.RecentCleanr"

        if let files = try? fm.contentsOfDirectory(atPath: prefsDir) {
            for file in files where file.hasSuffix(".plist") {
                let domainName = String(file.dropLast(6))
                if domainName.isEmpty || domainName == ownBundleID || domainName.hasPrefix(".") {
                    continue
                }
                let domain = domainName as CFString
                guard let keys = CFPreferencesCopyKeyList(domain, kCFPreferencesCurrentUser, kCFPreferencesAnyHost) as? [String] else {
                    continue
                }
                var domainDirty = false
                for key in keys where isOpenSaveKey(key) {
                    CFPreferencesSetAppValue(key as CFString, nil, domain)
                    domainDirty = true
                    cleaned += 1
                }
                if domainDirty {
                    CFPreferencesAppSynchronize(domain)
                }
            }
        }

        // Sweep sandboxed app containers in ~/Library/Containers/*/Data/Library/Preferences
        if hasFDA {
            let containersDir = (home as NSString).appendingPathComponent("Library/Containers")
            if let containers = try? fm.contentsOfDirectory(atPath: containersDir) {
                for container in containers where container != ownBundleID {
                    let containerPrefsDir = (containersDir as NSString)
                        .appendingPathComponent(container)
                        .appending("/Data/Library/Preferences")
                    guard let plistFiles = try? fm.contentsOfDirectory(atPath: containerPrefsDir) else { continue }
                    for plistFile in plistFiles where plistFile.hasSuffix(".plist") {
                        let plistPath = (containerPrefsDir as NSString).appendingPathComponent(plistFile)
                        // Skip symlinks pointing back to ~/Library/Preferences
                        if let attrs = try? fm.attributesOfItem(atPath: plistPath),
                           attrs[.type] as? FileAttributeType == .typeSymbolicLink {
                            continue
                        }
                        let removed = removeMatchingKeysInPlistFile(atPath: plistPath) { isOpenSaveKey($0) }
                        if removed > 0 {
                            cleaned += removed
                            touchedContainers = true
                        }
                    }
                }
            }
        }

        return (cleaned, touchedContainers)
    }

    // MARK: - 5. Media Players & Viewers Deep Clean

    private static func cleanMediaPlayers(home: String, hasFDA: Bool) -> (Int, Bool) {
        var cleaned = 0
        var touchedContainers = false
        let fm = FileManager.default

        // --- VLC (org.videolan.vlc) ---
        let vlcDomain = "org.videolan.vlc" as CFString
        if let list = CFPreferencesCopyAppValue("recentlyPlayedMediaList" as CFString, vlcDomain) as? [Any], !list.isEmpty {
            cleaned += list.count
        }
        CFPreferencesSetAppValue("recentlyPlayedMedia" as CFString, [:] as CFDictionary, vlcDomain)
        CFPreferencesSetAppValue("recentlyPlayedMediaList" as CFString, [] as CFArray, vlcDomain)
        CFPreferencesSetAppValue("NSOSPLastRootDirectory" as CFString, nil, vlcDomain)
        CFPreferencesSetAppValue("NSRecentDocumentRecords" as CFString, nil, vlcDomain)
        CFPreferencesAppSynchronize(vlcDomain)

        // Reset VLC ml.xspf Media Library if populated (> 320 bytes)
        let vlcMLPath = (home as NSString).appendingPathComponent("Library/Application Support/org.videolan.vlc/ml.xspf")
        if let attrs = try? fm.attributesOfItem(atPath: vlcMLPath),
           let fileSize = attrs[.size] as? UInt64, fileSize > 320 {
            let emptyXSPF = """
            <?xml version="1.0" encoding="UTF-8"?>
            <playlist xmlns="http://xspf.org/ns/0/" xmlns:vlc="http://www.videolan.org/vlc/playlist/ns/0/" version="1">
            \t<title>Media Library</title>
            \t<trackList>
            \t</trackList>
            </playlist>
            """
            if (try? emptyXSPF.write(toFile: vlcMLPath, atomically: true, encoding: .utf8)) != nil {
                cleaned += 1
            }
        }

        // --- QuickTime Player (com.apple.QuickTimePlayerX) ---
        let qtKeys: Set<String> = ["MGPlayMovieLastURL", "QTKitRecentMovies", "NSRecentDocumentRecords", "NSOSPLastRootDirectory"]
        cleaned += clearPreferencesDomain("com.apple.QuickTimePlayerX", keys: qtKeys)
        if hasFDA {
            let qtContainerPlist = (home as NSString)
                .appendingPathComponent("Library/Containers/com.apple.QuickTimePlayerX/Data/Library/Preferences/com.apple.QuickTimePlayerX.plist")
            let r = removeMatchingKeysInPlistFile(atPath: qtContainerPlist) { qtKeys.contains($0) }
            if r > 0 { cleaned += r; touchedContainers = true }
        }

        // --- Preview (com.apple.Preview) ---
        let previewKeys: Set<String> = ["NSRecentDocumentRecords", "PVRecentFolders", "NSOSPLastRootDirectory"]
        cleaned += clearPreferencesDomain("com.apple.Preview", keys: previewKeys)
        if hasFDA {
            let previewContainerPlist = (home as NSString)
                .appendingPathComponent("Library/Containers/com.apple.Preview/Data/Library/Preferences/com.apple.Preview.plist")
            let r = removeMatchingKeysInPlistFile(atPath: previewContainerPlist) { previewKeys.contains($0) }
            if r > 0 { cleaned += r; touchedContainers = true }
        }

        // --- IINA (com.colliderli.iina) ---
        cleaned += clearPreferencesDomain("com.colliderli.iina", keys: ["recentDocuments", "lastPlayedURL", "NSOSPLastRootDirectory", "NSRecentDocumentRecords"])
        let iinaHistory = (home as NSString).appendingPathComponent("Library/Application Support/com.colliderli.iina/history.plist")
        if fm.fileExists(atPath: iinaHistory), (try? fm.removeItem(atPath: iinaHistory)) != nil {
            cleaned += 1
        }
        cleaned += emptyDirectoryContents((home as NSString).appendingPathComponent("Library/Application Support/com.colliderli.iina/watch_later"))

        // --- mpv (io.mpv) ---
        cleaned += emptyDirectoryContents((home as NSString).appendingPathComponent(".config/mpv/watch_later"))
        cleaned += emptyDirectoryContents((home as NSString).appendingPathComponent("Library/Application Support/mpv/watch_later"))

        // --- Qt Apps File Dialog History (Syncplay, Avidemux, qBittorrent, PrismLauncher, etc.) ---
        cleaned += clearPreferencesDomain("com.qtproject", keys: ["FileDialog.history", "FileDialog.lastVisited"])

        // --- Other Popular Media Apps (Infuse, HandBrake, Elmedia, Movist, 5KPlayer, OBS, Syncplay, Avidemux) ---
        let extraMediaDomains: [(String, Set<String>)] = [
            ("fr.handbrake.HandBrake", ["HBLastSourceDirectoryURL", "HBDestinationDirectoryURL", "NSOSPLastRootDirectory"]),
            ("com.firecore.infuse", ["NSRecentDocumentRecords", "NSOSPLastRootDirectory"]),
            ("com.eltima.elmedia6", ["NSRecentDocumentRecords", "NSOSPLastRootDirectory", "recentFiles"]),
            ("com.movist.MovistPro", ["NSRecentDocumentRecords", "NSOSPLastRootDirectory"]),
            ("com.digiarty.5kplayer", ["NSRecentDocumentRecords", "NSOSPLastRootDirectory", "PlayHistory"]),
            ("pl.syncplay.Syncplay", ["NSRecentDocumentRecords", "NSOSPLastRootDirectory"]),
            ("Avidemux.org", ["NSRecentDocumentRecords", "NSOSPLastRootDirectory"]),
            ("com.obsproject.obs-studio", ["NSRecentDocumentRecords", "NSOSPLastRootDirectory"])
        ]
        for (domain, keys) in extraMediaDomains {
            cleaned += clearPreferencesDomain(domain, keys: keys)
            if hasFDA {
                let cPath = (home as NSString)
                    .appendingPathComponent("Library/Containers/\(domain)/Data/Library/Preferences/\(domain).plist")
                let r = removeMatchingKeysInPlistFile(atPath: cPath) { keys.contains($0) }
                if r > 0 { cleaned += r; touchedContainers = true }
            }
        }

        // Saved Application States for media viewers (prevents reopening the last viewed media window)
        let savedStateBundles = [
            "org.videolan.vlc",
            "com.apple.QuickTimePlayerX",
            "com.apple.Preview",
            "com.colliderli.iina",
            "io.mpv",
            "com.movist.MovistPro",
            "com.eltima.elmedia6"
        ]
        for bid in savedStateBundles {
            let directState = (home as NSString).appendingPathComponent("Library/Saved Application State/\(bid).savedState")
            if fm.fileExists(atPath: directState), (try? fm.removeItem(atPath: directState)) != nil {
                cleaned += 1
            }
            if hasFDA {
                let containerState = (home as NSString)
                    .appendingPathComponent("Library/Containers/\(bid)/Data/Library/Saved Application State/\(bid).savedState")
                if fm.fileExists(atPath: containerState), (try? fm.removeItem(atPath: containerState)) != nil {
                    cleaned += 1
                }
            }
        }

        return (cleaned, touchedContainers)
    }

    // MARK: - 6. Creative, PDF & Office Apps

    private static func cleanCreativeAndOffice(home: String, hasFDA: Bool) -> (Int, Bool) {
        var cleaned = 0
        var touchedContainers = false
        let fm = FileManager.default

        // --- Adobe Acrobat Pro & Reader (DC -> AVGeneral -> RecentFiles) ---
        for acrobatDomain in ["com.adobe.Acrobat.Pro", "com.adobe.Reader"] {
            let cfDomain = acrobatDomain as CFString
            if var dcDict = CFPreferencesCopyAppValue("DC" as CFString, cfDomain) as? [String: Any],
               var avGeneral = dcDict["AVGeneral"] as? [String: Any],
               avGeneral["RecentFiles"] != nil {
                avGeneral.removeValue(forKey: "RecentFiles")
                avGeneral.removeValue(forKey: "cRecentFolders")
                dcDict["AVGeneral"] = avGeneral
                CFPreferencesSetAppValue("DC" as CFString, dcDict as CFDictionary, cfDomain)
                CFPreferencesAppSynchronize(cfDomain)
                cleaned += 1
            }
        }

        // --- Adobe Photoshop / Illustrator / Lightroom ---
        for adobeDomain in ["com.adobe.Photoshop", "com.adobe.illustrator", "com.adobe.lightroomCC"] {
            cleaned += clearPreferencesDomain(adobeDomain, keys: ["NSRecentDocumentRecords", "NSOSPLastRootDirectory"])
        }

        // --- Aseprite (~/Library/Application Support/Aseprite/aseprite.ini) ---
        let asepriteIni = (home as NSString).appendingPathComponent("Library/Application Support/Aseprite/aseprite.ini")
        cleaned += clearIniSections(atPath: asepriteIni, sections: ["RecentFiles", "RecentPaths"])

        // --- Microsoft Office (Word, Excel, PowerPoint) ---
        let officeBundles = ["com.microsoft.Word", "com.microsoft.Excel", "com.microsoft.Powerpoint"]
        for bid in officeBundles {
            let isMruKey: (String) -> Bool = { key in
                key.localizedCaseInsensitiveContains("File MRU") ||
                key.localizedCaseInsensitiveContains("Place MRU") ||
                key == "NSRecentDocumentRecords" ||
                key == "NSOSPLastRootDirectory"
            }
            let cfDomain = bid as CFString
            if let keys = CFPreferencesCopyKeyList(cfDomain, kCFPreferencesCurrentUser, kCFPreferencesAnyHost) as? [String] {
                var dirty = false
                for key in keys where isMruKey(key) {
                    CFPreferencesSetAppValue(key as CFString, nil, cfDomain)
                    dirty = true
                    cleaned += 1
                }
                if dirty { CFPreferencesAppSynchronize(cfDomain) }
            }
            if hasFDA {
                let containerPrefs = (home as NSString).appendingPathComponent("Library/Containers/\(bid)/Data/Library/Preferences")
                let mainPlist = (containerPrefs as NSString).appendingPathComponent("\(bid).plist")
                let r = removeMatchingKeysInPlistFile(atPath: mainPlist, matching: isMruKey)
                if r > 0 { cleaned += r; touchedContainers = true }

                let bookmarksPlist = (containerPrefs as NSString).appendingPathComponent("\(bid).securebookmarks.plist")
                if fm.fileExists(atPath: bookmarksPlist), (try? fm.removeItem(atPath: bookmarksPlist)) != nil {
                    cleaned += 1
                    touchedContainers = true
                }
            }
        }

        // --- Creative, Archive, iWork & Pro Document Apps ---
        let docApps = [
            "com.apple.TextEdit",
            "com.apple.iWork.Pages",
            "com.apple.iWork.Numbers",
            "com.apple.iWork.Keynote",
            "com.apple.FinalCut",
            "com.apple.iMovieApp",
            "com.apple.garageband10",
            "com.pixelmatortech.pixelmator.x",
            "com.seriflabs.affinityphoto2",
            "com.seriflabs.affinitydesigner2",
            "com.seriflabs.affinitypublisher2",
            "com.aone.keka",
            "cx.c3.theunarchiver",
            "com.macitbetter.betterzip",
            "com.dancingtortoise.SimpleComic",
            "uk.co.dancingtortoise.SimpleComic"
        ]
        let docKeys: Set<String> = [
            "NSRecentDocumentRecords",
            "NSOSPLastRootDirectory",
            "TSARecentOpenedDocumentTimestamps",
            "FFRecentLibraries"
        ]
        for bid in docApps {
            cleaned += clearPreferencesDomain(bid, keys: docKeys)
            if hasFDA {
                let cPlist = (home as NSString)
                    .appendingPathComponent("Library/Containers/\(bid)/Data/Library/Preferences/\(bid).plist")
                let r = removeMatchingKeysInPlistFile(atPath: cPlist) { docKeys.contains($0) }
                if r > 0 { cleaned += r; touchedContainers = true }
            }
        }

        return (cleaned, touchedContainers)
    }

    // MARK: - 7. Code Editors (Opt-in)

    private static func cleanCodeEditors(home: String, hasFDA: Bool) -> Int {
        var cleaned = 0
        cleaned += clearPreferencesDomain("com.apple.dt.Xcode", keys: ["IDERecentEditorDocuments", "NSOSPLastRootDirectory", "IDEScratchProject - NSOSPLastRootDirectory"])
        cleaned += clearPreferencesDomain("com.barebones.bbedit", keys: ["NSRecentDocumentRecords", "RecentItemsData", "NSOSPLastRootDirectory"])
        cleaned += clearPreferencesDomain("com.coteditor.CotEditor", keys: ["NSRecentDocumentRecords", "NSOSPLastRootDirectory"])
        cleaned += clearPreferencesDomain("com.microsoft.VSCode", keys: ["NSRecentDocumentRecords", "NSOSPLastRootDirectory"])
        cleaned += clearPreferencesDomain("com.todesktop.230313mzl4w4u92", keys: ["NSRecentDocumentRecords", "NSOSPLastRootDirectory"])
        cleaned += clearPreferencesDomain("dev.zed.Zed", keys: ["NSRecentDocumentRecords", "NSOSPLastRootDirectory"])
        if hasFDA {
            let cotPlist = (home as NSString)
                .appendingPathComponent("Library/Containers/com.coteditor.CotEditor/Data/Library/Preferences/com.coteditor.CotEditor.plist")
            cleaned += removeMatchingKeysInPlistFile(atPath: cotPlist) { $0 == "NSRecentDocumentRecords" || $0 == "NSOSPLastRootDirectory" }
        }
        return cleaned
    }

    // MARK: - 8. QuickLook Thumbnail Cache

    private static func cleanQuickLookCache() -> Bool {
        return runProcess("/usr/bin/qlmanage", arguments: ["-r", "cache"], timeout: 6.0)
    }

    // MARK: - 9. Dock Recent Applications Strip (Opt-in)

    private static func cleanDockRecentApps() -> Int {
        let dockDomain = "com.apple.dock" as CFString
        var count = 0
        if let existing = CFPreferencesCopyAppValue("recent-apps" as CFString, dockDomain) as? [Any] {
            count = existing.count
        }
        CFPreferencesSetAppValue("recent-apps" as CFString, [] as CFArray, dockDomain)
        CFPreferencesAppSynchronize(dockDomain)
        runProcess("/usr/bin/killall", arguments: ["Dock"], timeout: 3.0)
        return max(count, 1)
    }

    // MARK: - 10. Shell History (Opt-in)

    private static func cleanShellHistory(home: String) -> Int {
        let fm = FileManager.default
        var cleaned = 0
        let historyFiles = [
            ".zsh_history",
            ".bash_history",
            ".lesshst",
            ".python_history",
            ".node_repl_history",
            ".sqlite_history"
        ]
        for rel in historyFiles {
            let path = (home as NSString).appendingPathComponent(rel)
            if fm.fileExists(atPath: path), (try? fm.removeItem(atPath: path)) != nil {
                cleaned += 1
            }
        }
        cleaned += emptyDirectoryContents((home as NSString).appendingPathComponent(".zsh_sessions"))
        return cleaned
    }

    // MARK: - Helpers

    private static func clearPreferencesDomain(_ domainName: String, keys: Set<String>) -> Int {
        let domain = domainName as CFString
        var count = 0
        for key in keys {
            if CFPreferencesCopyAppValue(key as CFString, domain) != nil {
                CFPreferencesSetAppValue(key as CFString, nil, domain)
                count += 1
            }
        }
        if count > 0 {
            CFPreferencesAppSynchronize(domain)
        }
        return count
    }

    private static func removeMatchingKeysInPlistFile(atPath path: String, matching predicate: (String) -> Bool) -> Int {
        let fm = FileManager.default
        guard fm.fileExists(atPath: path),
              let data = try? Data(contentsOf: URL(fileURLWithPath: path)) else {
            return 0
        }
        var format = PropertyListSerialization.PropertyListFormat.binary
        guard var dict = (try? PropertyListSerialization.propertyList(from: data, options: [.mutableContainers], format: &format)) as? [String: Any] else {
            return 0
        }
        let keysToRemove = dict.keys.filter(predicate)
        guard !keysToRemove.isEmpty else { return 0 }
        for k in keysToRemove {
            dict.removeValue(forKey: k)
        }
        guard let updatedData = try? PropertyListSerialization.data(fromPropertyList: dict, format: format, options: 0) else {
            return 0
        }
        do {
            try updatedData.write(to: URL(fileURLWithPath: path), options: [.atomic])
            return keysToRemove.count
        } catch {
            return 0
        }
    }

    private static func clearIniSections(atPath path: String, sections: Set<String>) -> Int {
        guard FileManager.default.fileExists(atPath: path),
              let content = try? String(contentsOfFile: path, encoding: .utf8) else {
            return 0
        }
        let targetLower = Set(sections.map { $0.lowercased() })
        var inTargetSection = false
        var removedLines = 0
        var outputLines: [String] = []

        for line in content.components(separatedBy: .newlines) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("[") && trimmed.hasSuffix("]") && trimmed.count >= 2 {
                let secName = String(trimmed.dropFirst().dropLast()).lowercased()
                inTargetSection = targetLower.contains(secName)
                outputLines.append(line)
            } else if inTargetSection {
                if !trimmed.isEmpty && !trimmed.hasPrefix(";") && !trimmed.hasPrefix("#") {
                    removedLines += 1
                } else {
                    outputLines.append(line)
                }
            } else {
                outputLines.append(line)
            }
        }

        if removedLines > 0 {
            let newContent = outputLines.joined(separator: "\n")
            try? newContent.write(toFile: path, atomically: true, encoding: .utf8)
        }
        return removedLines
    }

    private static func emptyDirectoryContents(_ dirPath: String) -> Int {
        let fm = FileManager.default
        guard let items = try? fm.contentsOfDirectory(atPath: dirPath) else { return 0 }
        var removed = 0
        for item in items {
            let full = (dirPath as NSString).appendingPathComponent(item)
            if (try? fm.removeItem(atPath: full)) != nil {
                removed += 1
            }
        }
        return removed
    }

    private static func reloadUserPreferencesDaemon() {
        UserDefaults.standard.synchronize()
        runProcess("/usr/bin/killall", arguments: ["-u", NSUserName(), "cfprefsd"], timeout: 3.0)
    }

    @discardableResult
    private static func runProcess(_ executable: String, arguments: [String], timeout: TimeInterval) -> Bool {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: executable)
        proc.arguments = arguments
        proc.standardOutput = FileHandle.nullDevice
        proc.standardError = FileHandle.nullDevice

        do {
            try proc.run()
        } catch {
            return false
        }

        let deadline = Date().addingTimeInterval(timeout)
        while proc.isRunning && Date() < deadline {
            usleep(20_000)
        }
        if proc.isRunning {
            proc.terminate()
            return false
        }
        return proc.terminationStatus == 0
    }
}
