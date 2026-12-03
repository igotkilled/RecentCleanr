import AppKit
import SwiftUI

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        // Ensure pure menu bar agent behavior (no Dock icon)
        NSApp.setActivationPolicy(.accessory)

        // Prevent duplicate running instances
        if let bundleID = Bundle.main.bundleIdentifier {
            let running = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID)
            if running.count > 1 {
                for app in running where app != NSRunningApplication.current {
                    // Another instance is already running; exit quietly
                    NSApp.terminate(nil)
                    return
                }
            }
        }
    }
}

@main
struct RecentCleanrApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var appState = AppState()

    var body: some Scene {
        MenuBarExtra {
            MenuBarPopoverView(appState: appState)
        } label: {
            Image(systemName: menuBarSymbolName)
                .symbolRenderingMode(.hierarchical)
                .accessibilityLabel("RecentCleanr")
        }
        .menuBarExtraStyle(.window)
    }

    private var menuBarSymbolName: String {
        if appState.isCleaning {
            return "arrow.triangle.2.circlepath"
        } else if appState.showSuccessBadge {
            return "checkmark.circle.fill"
        } else if appState.scheduleInterval != .off {
            return "clock.badge.checkmark"
        } else {
            return "sparkles"
        }
    }
}
