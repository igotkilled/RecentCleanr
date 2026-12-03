import AppKit
import Foundation

@MainActor
final class PermissionMonitor: ObservableObject {
    @Published private(set) var hasFullDiskAccess: Bool = false
    @Published private(set) var isInstalledInApplications: Bool = false

    private var activationObserver: NSObjectProtocol?

    init() {
        refresh()
        activationObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didBecomeActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.refresh()
            }
        }
    }

    deinit {
        if let activationObserver {
            NotificationCenter.default.removeObserver(activationObserver)
        }
    }

    func refresh() {
        hasFullDiskAccess = Self.checkFullDiskAccess()
        let bundlePath = Bundle.main.bundlePath
        isInstalledInApplications = bundlePath.hasPrefix("/Applications/") ||
            bundlePath.hasPrefix((NSHomeDirectory() as NSString).appendingPathComponent("Applications"))
    }

    nonisolated static func checkFullDiskAccess() -> Bool {
        let sflPath = (NSHomeDirectory() as NSString)
            .appendingPathComponent("Library/Application Support/com.apple.sharedfilelist")
        do {
            _ = try FileManager.default.contentsOfDirectory(atPath: sflPath)
            return true
        } catch {
            // Secondary fallback check in case sharedfilelist doesn't exist yet on a fresh account
            let tccTestPath = (NSHomeDirectory() as NSString)
                .appendingPathComponent("Library/Containers/com.apple.Preview/Data/Library/Preferences")
            if FileManager.default.fileExists(atPath: tccTestPath) {
                return (try? FileManager.default.contentsOfDirectory(atPath: tccTestPath)) != nil
            }
            return false
        }
    }

    func openFullDiskAccessSettings() {
        let urls = [
            "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles",
            "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Privacy_AllFiles"
        ]
        for str in urls {
            if let url = URL(string: str), NSWorkspace.shared.open(url) {
                return
            }
        }
    }

    func revealAppInFinder() {
        let bundleURL = Bundle.main.bundleURL
        NSWorkspace.shared.activateFileViewerSelecting([bundleURL])
    }
}
