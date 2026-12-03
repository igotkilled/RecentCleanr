import AppKit
import Combine
import SwiftUI

struct MenuBarPopoverView: View {
    @ObservedObject var appState: AppState
    @ObservedObject var permissions: PermissionMonitor

    private let clockTimer = Timer.publish(every: 15, on: .main, in: .common).autoconnect()

    init(appState: AppState) {
        self.appState = appState
        self.permissions = appState.permissions
    }

    var body: some View {
        VStack(spacing: 0) {
            headerBar

            Divider()

            Group {
                switch appState.selectedTab {
                case .home:
                    homeTab
                case .scope:
                    scopeTab
                case .settings:
                    scheduleAndSettingsTab
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            Divider()

            footerBar
        }
        .frame(width: 380, height: 500)
        .onAppear {
            permissions.refresh()
            appState.refreshLaunchAtLoginStatus()
            appState.nowTick = Date()
        }
        .onReceive(clockTimer) { tick in
            appState.nowTick = tick
        }
    }

    // MARK: - Header

    private var headerBar: some View {
        VStack(spacing: 10) {
            HStack(spacing: 9) {
                ZStack {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(
                            LinearGradient(
                                colors: [Color.accentColor, Color.blue.opacity(0.75)],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                        .frame(width: 28, height: 28)
                    Image(systemName: "sparkles")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(.white)
                }

                VStack(alignment: .leading, spacing: 1) {
                    Text("RecentCleanr")
                        .font(.system(size: 14, weight: .semibold))
                    Text(statusSubtitle)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }

                Spacer()

                fdaStatusBadge
            }

            Picker("", selection: $appState.selectedTab) {
                ForEach(PopoverTab.allCases) { tab in
                    Text(tab.rawValue).tag(tab)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
        }
        .padding(.horizontal, 14)
        .padding(.top, 12)
        .padding(.bottom, 10)
    }

    private var statusSubtitle: String {
        if appState.scheduleInterval != .off, let next = appState.nextScheduledDate {
            let remaining = max(0, Int(next.timeIntervalSince(appState.nowTick)))
            return "Auto: \(appState.scheduleInterval.shortLabel) • next in \(formatDuration(remaining))"
        } else if appState.cleanOnLockOrSleep {
            return "Auto-clean on Lock / Sleep active"
        } else {
            return "\(appState.enabledCategories.count) of \(CleanupCategory.allCases.count) categories active"
        }
    }

    private var fdaStatusBadge: some View {
        Button {
            permissions.refresh()
            if !permissions.hasFullDiskAccess {
                appState.selectedTab = .home
            }
        } label: {
            HStack(spacing: 4) {
                Circle()
                    .fill(permissions.hasFullDiskAccess ? Color.green : Color.orange)
                    .frame(width: 7, height: 7)
                Text(permissions.hasFullDiskAccess ? "Full Access" : "Setup Needed")
                    .font(.system(size: 10.5, weight: .medium))
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(
                Capsule()
                    .fill((permissions.hasFullDiskAccess ? Color.green : Color.orange).opacity(0.14))
            )
        }
        .buttonStyle(.plain)
        .help(permissions.hasFullDiskAccess
              ? "Full Disk Access granted — all apps & Dock menus covered."
              : "Grant Full Disk Access to clear Dock right-click & Open Recent menus across all apps.")
    }

    // MARK: - Tab 1: Home / Clean

    private var homeTab: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                if !permissions.hasFullDiskAccess {
                    permissionSetupCard
                }

                primaryCleanCard

                quickScheduleRow

                if appState.pendingFinderRefresh {
                    deferredFinderBanner
                }

                lastCleanupCard
            }
            .padding(14)
        }
    }

    private var permissionSetupCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "lock.shield.fill")
                    .foregroundStyle(.orange)
                Text("Enable Full Disk Access for 100% Coverage")
                    .font(.system(size: 12, weight: .semibold))
            }

            Text("macOS protects Dock right-click lists and app \"Open Recent\" files (Preview, VLC, QuickTime, etc.). Toggle RecentCleanr ON in Full Disk Access once:")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            HStack(spacing: 8) {
                Button {
                    permissions.openFullDiskAccessSettings()
                } label: {
                    Label("Open Settings", systemImage: "gearshape.fill")
                        .font(.system(size: 11, weight: .medium))
                }
                .controlSize(.small)
                .buttonStyle(.borderedProminent)
                .tint(.orange)

                Button {
                    permissions.revealAppInFinder()
                } label: {
                    Label("Show App in Finder", systemImage: "folder")
                        .font(.system(size: 11, weight: .medium))
                }
                .controlSize(.small)
                .buttonStyle(.bordered)

                Spacer()

                Button {
                    permissions.refresh()
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 11))
                }
                .controlSize(.small)
                .buttonStyle(.bordered)
                .help("Re-check Full Disk Access status")
            }
        }
        .padding(11)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color.orange.opacity(0.10))
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(Color.orange.opacity(0.30), lineWidth: 1)
                )
        )
    }

    private var primaryCleanCard: some View {
        VStack(spacing: 10) {
            Button {
                Task {
                    await appState.performCleanup(trigger: .manual)
                }
            } label: {
                HStack(spacing: 10) {
                    if appState.isCleaning {
                        ProgressView()
                            .controlSize(.small)
                            .tint(.white)
                    } else if appState.showSuccessBadge {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 16, weight: .semibold))
                    } else {
                        Image(systemName: "trash.slash.fill")
                            .font(.system(size: 15, weight: .semibold))
                    }

                    Text(buttonTitle)
                        .font(.system(size: 13.5, weight: .semibold))

                    Spacer()

                    Text("⌘K")
                        .font(.system(size: 11, weight: .medium, design: .rounded))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Color.white.opacity(0.2))
                        .clipShape(RoundedRectangle(cornerRadius: 4))
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 14)
                .padding(.vertical, 11)
                .frame(maxWidth: .infinity)
                .background(
                    LinearGradient(
                        colors: appState.showSuccessBadge
                            ? [Color.green, Color.teal]
                            : [Color.accentColor, Color.blue],
                        startPoint: .leading,
                        endPoint: .trailing
                    )
                )
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                .shadow(color: Color.accentColor.opacity(0.22), radius: 4, y: 2)
            }
            .buttonStyle(.plain)
            .disabled(appState.isCleaning || appState.enabledCategories.isEmpty)
            .keyboardShortcut("k", modifiers: [.command])

            Text("Wipes Finder Recent Folders, Open Recent & Dock menus (VLC, Preview, QuickTime & all apps), Open/Save dialogs & QuickLook cache.")
                .font(.system(size: 10.5))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var buttonTitle: String {
        if appState.isCleaning {
            return "Clearing Recent History…"
        } else if appState.showSuccessBadge {
            return "All Recent Files Cleared!"
        } else {
            return "Clear All Recent Files Now"
        }
    }

    private var quickScheduleRow: some View {
        HStack(spacing: 8) {
            Image(systemName: "timer")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
            Text("Auto-Clean Schedule")
                .font(.system(size: 12, weight: .medium))
            Spacer()
            Picker("", selection: $appState.scheduleInterval) {
                ForEach(ScheduleInterval.allCases) { interval in
                    Text(interval.label).tag(interval)
                }
            }
            .labelsHidden()
            .controlSize(.small)
            .frame(width: 155)
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 8)
        .background(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(Color(nsColor: .controlBackgroundColor))
        )
    }

    private var deferredFinderBanner: some View {
        HStack(spacing: 8) {
            Image(systemName: "arrow.triangle.2.circlepath.circle.fill")
                .foregroundStyle(.blue)
            Text("Active Finder file transfer detected — Finder menu will refresh automatically once your copy completes.")
                .font(.system(size: 10.5))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(9)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Color.blue.opacity(0.09))
        )
    }

    private var lastCleanupCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Last Cleanup Summary")
                    .font(.system(size: 11.5, weight: .semibold))
                Spacer()
                if let report = appState.lastReport {
                    Text("\(report.trigger.rawValue) • \(relativeDateString(report.timestamp))")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                }
            }

            if let report = appState.lastReport {
                Divider()
                VStack(spacing: 5) {
                    ForEach(report.stats) { stat in
                        HStack(spacing: 7) {
                            Image(systemName: stat.category.iconName)
                                .font(.system(size: 10.5))
                                .foregroundStyle(.secondary)
                                .frame(width: 14)
                            Text(stat.category.title)
                                .font(.system(size: 11))
                                .lineLimit(1)
                            Spacer()
                            if let note = stat.note {
                                Text(note)
                                    .font(.system(size: 10.5))
                                    .foregroundStyle(note.contains("Needs") ? .orange : .secondary)
                            } else {
                                Text(stat.itemsCleaned > 0 ? "\(stat.itemsCleaned) cleared" : "Clean")
                                    .font(.system(size: 10.5, weight: .medium))
                                    .foregroundStyle(stat.itemsCleaned > 0 ? .primary : .secondary)
                            }
                        }
                    }
                }
                Divider()
                HStack {
                    Label("Zero filenames logged", systemImage: "hand.raised.fill")
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Text(String(format: "Completed in %.2fs", report.durationSeconds))
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                }
            } else {
                Text("No cleanup run yet. Click \"Clear All Recent Files Now\" above to wipe recent entries everywhere.")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .padding(.vertical, 4)
            }
        }
        .padding(11)
        .background(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(Color(nsColor: .controlBackgroundColor))
        )
    }

    // MARK: - Tab 2: Apps & Scope

    private var scopeTab: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                Text("Choose which recent histories to wipe during manual and scheduled cleanups:")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .padding(.bottom, 2)

                ForEach(CleanupCategory.allCases) { cat in
                    categoryRow(cat)
                }
            }
            .padding(14)
        }
    }

    private func categoryRow(_ category: CleanupCategory) -> some View {
        let isOn = Binding<Bool>(
            get: { appState.isCategoryEnabled(category) },
            set: { appState.setCategory(category, enabled: $0) }
        )

        return HStack(alignment: .top, spacing: 10) {
            Toggle("", isOn: isOn)
                .labelsHidden()
                .toggleStyle(.checkbox)
                .padding(.top, 2)

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 5) {
                    Image(systemName: category.iconName)
                        .font(.system(size: 11))
                        .foregroundStyle(Color.accentColor)
                    Text(category.title)
                        .font(.system(size: 12, weight: .medium))
                }

                Text(category.subtitle)
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                FlowAppPills(apps: category.sampleApps)
                    .padding(.top, 2)
            }

            Spacer(minLength: 0)
        }
        .padding(9)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Color(nsColor: .controlBackgroundColor))
        )
    }

    // MARK: - Tab 3: Schedule & Settings

    private var scheduleAndSettingsTab: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                // Automatic Schedule Section
                settingsGroup(title: "Automatic Cleanup Schedule", icon: "clock.badge.checkmark") {
                    HStack {
                        Text("Run cleanup automatically:")
                            .font(.system(size: 12))
                        Spacer()
                        Picker("", selection: $appState.scheduleInterval) {
                            ForEach(ScheduleInterval.allCases) { interval in
                                Text(interval.label).tag(interval)
                            }
                        }
                        .labelsHidden()
                        .frame(width: 165)
                    }

                    if let next = appState.nextScheduledDate, appState.scheduleInterval != .off {
                        Text("Next scheduled cleanup: \(next.formatted(date: .omitted, time: .shortened))")
                            .font(.system(size: 10.5))
                            .foregroundStyle(.secondary)
                    }

                    Divider()

                    Toggle(isOn: $appState.cleanOnLockOrSleep) {
                        VStack(alignment: .leading, spacing: 1) {
                            Text("Clean automatically when Mac locks or sleeps")
                                .font(.system(size: 12))
                            Text("Wipes all recent files the instant you lock your screen or close the lid.")
                                .font(.system(size: 10.5))
                                .foregroundStyle(.secondary)
                        }
                    }

                    Toggle(isOn: $appState.cleanOnLaunch) {
                        Text("Clean automatically when RecentCleanr starts")
                            .font(.system(size: 12))
                    }
                }

                // Behavior & System Integration
                settingsGroup(title: "System & Startup Behavior", icon: "gearshape.2") {
                    Toggle(
                        isOn: Binding(
                            get: { appState.launchAtLoginEnabled },
                            set: { appState.setLaunchAtLogin($0) }
                        )
                    ) {
                        Text("Launch RecentCleanr at Login")
                            .font(.system(size: 12))
                    }

                    Toggle(isOn: $appState.relaunchFinderWhenIdle) {
                        VStack(alignment: .leading, spacing: 1) {
                            Text("Refresh Finder menu immediately (Safe Mode)")
                                .font(.system(size: 12))
                            Text("Relaunches Finder so Go > Recent Folders empties right away; automatically waits if Finder is copying or moving files.")
                                .font(.system(size: 10.5))
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }

                    Toggle(isOn: $appState.forceRestartDock) {
                        VStack(alignment: .leading, spacing: 1) {
                            Text("Also restart Dock on manual cleanup")
                                .font(.system(size: 12))
                            Text("Usually unnecessary (Dock menus update live via sharedfilelistd), but available if you want a hard Dock reload.")
                                .font(.system(size: 10.5))
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }

                    Toggle(isOn: $appState.showNotificationOnManualClean) {
                        Text("Show macOS notification after manual cleanup")
                            .font(.system(size: 12))
                    }
                }

                // Permissions Quick Check
                settingsGroup(title: "Permissions", icon: "checkmark.shield") {
                    HStack {
                        Circle()
                            .fill(permissions.hasFullDiskAccess ? Color.green : Color.orange)
                            .frame(width: 8, height: 8)
                        Text(permissions.hasFullDiskAccess
                             ? "Full Disk Access is active"
                             : "Full Disk Access not yet enabled")
                            .font(.system(size: 12, weight: .medium))
                        Spacer()
                        Button("System Settings…") {
                            permissions.openFullDiskAccessSettings()
                        }
                        .controlSize(.small)
                    }
                }
            }
            .padding(14)
        }
    }

    private func settingsGroup<Content: View>(
        title: String,
        icon: String,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            Label(title, systemImage: icon)
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(.secondary)

            VStack(alignment: .leading, spacing: 9) {
                content()
            }
            .padding(11)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(Color(nsColor: .controlBackgroundColor))
            )
        }
    }

    // MARK: - Footer

    private var footerBar: some View {
        HStack {
            Text("v1.0 • Privacy Menu Bar Cleaner")
                .font(.system(size: 10.5))
                .foregroundStyle(.secondary)

            Spacer()

            Button("Quit") {
                NSApplication.shared.terminate(nil)
            }
            .buttonStyle(.plain)
            .font(.system(size: 11, weight: .medium))
            .foregroundStyle(.secondary)
            .keyboardShortcut("q", modifiers: [.command])
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
    }

    // MARK: - Formatting Helpers

    private func formatDuration(_ seconds: Int) -> String {
        if seconds < 60 { return "<1m" }
        let mins = seconds / 60
        if mins < 60 { return "\(mins)m" }
        let hours = mins / 60
        let remMins = mins % 60
        return remMins > 0 ? "\(hours)h \(remMins)m" : "\(hours)h"
    }

    private func relativeDateString(_ date: Date) -> String {
        let diff = Int(appState.nowTick.timeIntervalSince(date))
        if diff < 15 { return "just now" }
        if diff < 60 { return "\(diff)s ago" }
        let mins = diff / 60
        if mins < 60 { return "\(mins)m ago" }
        let hours = mins / 60
        if hours < 24 { return "\(hours)h ago" }
        return date.formatted(date: .abbreviated, time: .shortened)
    }
}

private struct FlowAppPills: View {
    let apps: [String]

    var body: some View {
        HStack(spacing: 4) {
            ForEach(apps.prefix(5), id: \.self) { app in
                Text(app)
                    .font(.system(size: 9.5, weight: .medium))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 1.5)
                    .background(
                        RoundedRectangle(cornerRadius: 4, style: .continuous)
                            .fill(Color.primary.opacity(0.06))
                    )
            }
        }
    }
}
