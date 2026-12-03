import Foundation

enum CleanupCategory: String, CaseIterable, Identifiable, Codable {
    case appRecentDocuments = "app_recent_documents"
    case appleMenuRecents = "apple_menu_recents"
    case finderRecents = "finder_recents"
    case openSavePanels = "open_save_panels"
    case mediaPlayers = "media_players"
    case creativeAndOffice = "creative_and_office"
    case quickLookCache = "quicklook_cache"
    case codeEditors = "code_editors"
    case dockRecentApps = "dock_recent_apps"
    case shellHistory = "shell_history"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .appRecentDocuments:
            return "All App \"Open Recent\" & Dock Menus"
        case .appleMenuRecents:
            return "Apple Menu Recent Items & Servers"
        case .finderRecents:
            return "Finder Recent Folders & History"
        case .openSavePanels:
            return "Open / Save Dialog Recent Places"
        case .mediaPlayers:
            return "Media Players & Viewers Deep Clean"
        case .creativeAndOffice:
            return "Creative, PDF & Office Apps"
        case .quickLookCache:
            return "QuickLook Thumbnail Cache"
        case .codeEditors:
            return "Code Editors Recent Workspaces"
        case .dockRecentApps:
            return "Dock Recent Applications Strip"
        case .shellHistory:
            return "Terminal & Shell Command History"
        }
    }

    var subtitle: String {
        switch self {
        case .appRecentDocuments:
            return "Clears File > Open Recent and Dock right-click file lists across every installed Mac app."
        case .appleMenuRecents:
            return "Clears Apple Menu > Recent Items (Documents, Apps, Servers, and Hosts)."
        case .finderRecents:
            return "Clears Finder > Go > Recent Folders, Go to Folder history, recent searches & move targets."
        case .openSavePanels:
            return "Resets Recent Places and last-visited folders in Open/Upload/Save dialogs across all apps."
        case .mediaPlayers:
            return "Wipes internal playback/resume histories & saved states in VLC, QuickTime, Preview, IINA, mpv, Infuse & Qt apps."
        case .creativeAndOffice:
            return "Clears custom MRU lists in Acrobat, Photoshop, Aseprite, Microsoft Office, iWork & Pro Apps."
        case .quickLookCache:
            return "Purges macOS cached preview thumbnails of viewed videos, images, and PDFs."
        case .codeEditors:
            return "Opt-in: clears recent files/workspaces in Xcode, Sublime Text, BBEdit & CotEditor."
        case .dockRecentApps:
            return "Opt-in: clears the recent apps section on the macOS Dock (briefly restarts Dock)."
        case .shellHistory:
            return "Opt-in: clears .zsh_history, .bash_history, .lesshst, Python & Node REPL histories."
        }
    }

    var sampleApps: [String] {
        switch self {
        case .appRecentDocuments:
            return ["Preview", "VLC", "QuickTime", "Pages", "Final Cut Pro", "All Apps"]
        case .appleMenuRecents:
            return ["Apple Menu", "Connect to Server"]
        case .finderRecents:
            return ["Finder", "Go > Recent Folders", "Spotlight Searches"]
        case .openSavePanels:
            return ["Safari", "Discord", "Vivaldi", "Chrome", "Signal", "All Dialogs"]
        case .mediaPlayers:
            return ["VLC", "QuickTime", "Preview", "IINA", "mpv", "Infuse", "Syncplay", "HandBrake"]
        case .creativeAndOffice:
            return ["Photoshop", "Acrobat", "Aseprite", "Word", "Excel", "PowerPoint", "Simple Comic"]
        case .quickLookCache:
            return ["Finder Previews", "QuickLook"]
        case .codeEditors:
            return ["Xcode", "Sublime Text", "BBEdit", "CotEditor"]
        case .dockRecentApps:
            return ["macOS Dock"]
        case .shellHistory:
            return ["Terminal", "Ghostty", "iTerm2", "zsh / bash"]
        }
    }

    var iconName: String {
        switch self {
        case .appRecentDocuments:
            return "menubar.dock.rectangle.badge.record"
        case .appleMenuRecents:
            return "apple.logo"
        case .finderRecents:
            return "folder.badge.minus"
        case .openSavePanels:
            return "macwindow.badge.plus"
        case .mediaPlayers:
            return "play.rectangle.on.rectangle"
        case .creativeAndOffice:
            return "paintbrush.pointed"
        case .quickLookCache:
            return "eye.slash"
        case .codeEditors:
            return "chevron.left.forwardslash.chevron.right"
        case .dockRecentApps:
            return "dock.rectangle"
        case .shellHistory:
            return "terminal"
        }
    }

    var defaultEnabled: Bool {
        switch self {
        case .appRecentDocuments,
             .appleMenuRecents,
             .finderRecents,
             .openSavePanels,
             .mediaPlayers,
             .creativeAndOffice,
             .quickLookCache:
            return true
        case .codeEditors,
             .dockRecentApps,
             .shellHistory:
            return false
        }
    }

    var requiresFullDiskAccessForCompleteCoverage: Bool {
        switch self {
        case .appRecentDocuments, .openSavePanels, .mediaPlayers, .creativeAndOffice:
            return true
        default:
            return false
        }
    }
}

enum ScheduleInterval: Int, CaseIterable, Identifiable, Codable {
    case off = 0
    case fiveMinutes = 300
    case fifteenMinutes = 900
    case thirtyMinutes = 1800
    case oneHour = 3600
    case twoHours = 7200
    case sixHours = 21600
    case twelveHours = 43200
    case daily = 86400

    var id: Int { rawValue }

    var label: String {
        switch self {
        case .off: return "Manual Only (Off)"
        case .fiveMinutes: return "Every 5 minutes"
        case .fifteenMinutes: return "Every 15 minutes"
        case .thirtyMinutes: return "Every 30 minutes"
        case .oneHour: return "Every hour"
        case .twoHours: return "Every 2 hours"
        case .sixHours: return "Every 6 hours"
        case .twelveHours: return "Every 12 hours"
        case .daily: return "Once a day (24h)"
        }
    }

    var shortLabel: String {
        switch self {
        case .off: return "Off"
        case .fiveMinutes: return "Every 5m"
        case .fifteenMinutes: return "Every 15m"
        case .thirtyMinutes: return "Every 30m"
        case .oneHour: return "Hourly"
        case .twoHours: return "Every 2h"
        case .sixHours: return "Every 6h"
        case .twelveHours: return "Every 12h"
        case .daily: return "Daily"
        }
    }

    var seconds: TimeInterval? {
        self == .off ? nil : TimeInterval(rawValue)
    }
}

enum CleanupTrigger: String, Codable {
    case manual = "Manual"
    case scheduled = "Scheduled"
    case screenLockOrSleep = "Screen Lock / Sleep"
    case appLaunch = "App Launch"
}

struct CategoryCleanupStat: Identifiable, Codable {
    let category: CleanupCategory
    let itemsCleaned: Int
    let note: String?

    var id: String { category.id }
}

struct CleanupReport: Codable {
    let timestamp: Date
    let durationSeconds: Double
    let trigger: CleanupTrigger
    let fullDiskAccessGranted: Bool
    let stats: [CategoryCleanupStat]
    let finderRefreshDeferred: Bool

    var totalItemsCleaned: Int {
        stats.reduce(0) { $0 + $1.itemsCleaned }
    }
}
