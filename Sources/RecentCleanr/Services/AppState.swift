import AppKit
import Combine
import Foundation
import ServiceManagement
@preconcurrency import UserNotifications

enum PopoverTab: String, CaseIterable, Identifiable {
    case home = "Clean"
    case scope = "Apps & Scope"
    case settings = "Schedule"

    var id: String { rawValue }
}

@MainActor
final class AppState: ObservableObject {
    @Published var selectedTab: PopoverTab = .home
    @Published var nowTick: Date = Date()
    @Published var enabledCategories: Set<CleanupCategory> {
        didSet { saveCategories() }
    }

    @Published var scheduleInterval: ScheduleInterval {
        didSet {
            UserDefaults.standard.set(scheduleInterval.rawValue, forKey: Keys.scheduleInterval)
            reconfigureScheduleTimer()
        }
    }

    @Published var cleanOnLockOrSleep: Bool {
        didSet { UserDefaults.standard.set(cleanOnLockOrSleep, forKey: Keys.cleanOnLockOrSleep) }
    }

    @Published var cleanOnLaunch: Bool {
        didSet { UserDefaults.standard.set(cleanOnLaunch, forKey: Keys.cleanOnLaunch) }
    }

    @Published var relaunchFinderWhenIdle: Bool {
        didSet { UserDefaults.standard.set(relaunchFinderWhenIdle, forKey: Keys.relaunchFinderWhenIdle) }
    }

    @Published var forceRestartDock: Bool {
        didSet { UserDefaults.standard.set(forceRestartDock, forKey: Keys.forceRestartDock) }
    }

    @Published var showNotificationOnManualClean: Bool {
        didSet { UserDefaults.standard.set(showNotificationOnManualClean, forKey: Keys.showNotification) }
    }

    @Published private(set) var launchAtLoginEnabled: Bool = false
    @Published private(set) var isCleaning: Bool = false
    @Published private(set) var showSuccessBadge: Bool = false
    @Published private(set) var lastReport: CleanupReport?
    @Published private(set) var nextScheduledDate: Date?
    @Published private(set) var pendingFinderRefresh: Bool = false

    let permissions = PermissionMonitor()

    private var scheduleTimer: Timer?
    private var finderPollTimer: Timer?
    private var observers: [NSObjectProtocol] = []
    private var distributedObservers: [NSObjectProtocol] = []

    private enum Keys {
        static let enabledCategories = "enabledCategories_v1"
        static let scheduleInterval = "scheduleInterval_v1"
        static let cleanOnLockOrSleep = "cleanOnLockOrSleep_v1"
        static let cleanOnLaunch = "cleanOnLaunch_v1"
        static let relaunchFinderWhenIdle = "relaunchFinderWhenIdle_v1"
        static let forceRestartDock = "forceRestartDock_v1"
        static let showNotification = "showNotification_v1"
        static let lastReportData = "lastReportData_v1"
    }

    init() {
        let defaults = UserDefaults.standard

        if let savedRaw = defaults.stringArray(forKey: Keys.enabledCategories) {
            self.enabledCategories = Set(savedRaw.compactMap { CleanupCategory(rawValue: $0) })
        } else {
            self.enabledCategories = Set(CleanupCategory.allCases.filter { $0.defaultEnabled })
        }

        let rawInterval = defaults.integer(forKey: Keys.scheduleInterval)
        self.scheduleInterval = ScheduleInterval(rawValue: rawInterval) ?? .off

        self.cleanOnLockOrSleep = defaults.object(forKey: Keys.cleanOnLockOrSleep) as? Bool ?? false
        self.cleanOnLaunch = defaults.object(forKey: Keys.cleanOnLaunch) as? Bool ?? false
        self.relaunchFinderWhenIdle = defaults.object(forKey: Keys.relaunchFinderWhenIdle) as? Bool ?? true
        self.forceRestartDock = defaults.object(forKey: Keys.forceRestartDock) as? Bool ?? false
        self.showNotificationOnManualClean = defaults.object(forKey: Keys.showNotification) as? Bool ?? false

        if let data = defaults.data(forKey: Keys.lastReportData),
           let decoded = try? JSONDecoder().decode(CleanupReport.self, from: data) {
            self.lastReport = decoded
        }

        refreshLaunchAtLoginStatus()
        setupSystemEventObservers()
        reconfigureScheduleTimer()

        if cleanOnLaunch {
            Task {
                try? await Task.sleep(nanoseconds: 1_500_000_000)
                await performCleanup(trigger: .appLaunch)
            }
        }
    }

    // MARK: - Category Management

    func isCategoryEnabled(_ category: CleanupCategory) -> Bool {
        enabledCategories.contains(category)
    }

    func setCategory(_ category: CleanupCategory, enabled: Bool) {
        if enabled {
            enabledCategories.insert(category)
        } else {
            enabledCategories.remove(category)
        }
    }

    private func saveCategories() {
        let raw = enabledCategories.map(\.rawValue)
        UserDefaults.standard.set(raw, forKey: Keys.enabledCategories)
    }

    // MARK: - Launch at Login

    func refreshLaunchAtLoginStatus() {
        launchAtLoginEnabled = (SMAppService.mainApp.status == .enabled)
    }

    func setLaunchAtLogin(_ enabled: Bool) {
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
        } catch {
            // If registration requires approval in System Settings > Login Items, open Settings if needed
        }
        refreshLaunchAtLoginStatus()
    }

    // MARK: - Cleanup Execution

    func performCleanup(trigger: CleanupTrigger) async {
        guard !isCleaning else { return }
        isCleaning = true
        permissions.refresh()

        let options = CleanupOptions(
            enabledCategories: enabledCategories,
            relaunchFinderWhenIdle: relaunchFinderWhenIdle,
            forceRestartDock: forceRestartDock && trigger == .manual
        )

        let report = await Task.detached(priority: .userInitiated) {
            CleanupEngine.runCleanup(options: options, trigger: trigger)
        }.value

        isCleaning = false
        lastReport = report
        permissions.refresh()

        if let encoded = try? JSONEncoder().encode(report) {
            UserDefaults.standard.set(encoded, forKey: Keys.lastReportData)
        }

        if report.finderRefreshDeferred {
            startDeferredFinderWatcher()
        } else {
            pendingFinderRefresh = false
            finderPollTimer?.invalidate()
            finderPollTimer = nil
        }

        // Reset schedule countdown from completion time if a recurring schedule is active
        if scheduleInterval != .off {
            reconfigureScheduleTimer()
        }

        // Visual feedback in menu bar icon
        showSuccessBadge = true
        Task {
            try? await Task.sleep(nanoseconds: 2_800_000_000)
            showSuccessBadge = false
        }

        if trigger == .manual && showNotificationOnManualClean {
            postCompletionNotification(report: report)
        }
    }

    // MARK: - Schedule & Event Watchers

    private func reconfigureScheduleTimer() {
        scheduleTimer?.invalidate()
        scheduleTimer = nil

        guard let seconds = scheduleInterval.seconds else {
            nextScheduledDate = nil
            return
        }

        let target = Date().addingTimeInterval(seconds)
        nextScheduledDate = target

        // Poll lightly every 15s against wall-clock target date so Mac sleep/wake never drifts or stalls
        scheduleTimer = Timer.scheduledTimer(withTimeInterval: 15.0, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, let due = self.nextScheduledDate else { return }
                if Date() >= due {
                    await self.performCleanup(trigger: .scheduled)
                }
            }
        }
    }

    private func startDeferredFinderWatcher() {
        pendingFinderRefresh = true
        finderPollTimer?.invalidate()
        var attempts = 0

        finderPollTimer = Timer.scheduledTimer(withTimeInterval: 5.0, repeats: true) { [weak self] timer in
            attempts += 1
            if attempts > 1440 { // Give up after 2 hours
                timer.invalidate()
                Task { @MainActor in self?.pendingFinderRefresh = false }
                return
            }
            Task.detached {
                if CleanupEngine.relaunchFinderIfNowIdle() {
                    await MainActor.run { [weak self] in
                        self?.pendingFinderRefresh = false
                        self?.finderPollTimer?.invalidate()
                        self?.finderPollTimer = nil
                    }
                }
            }
        }
    }

    private func setupSystemEventObservers() {
        let wsnc = NSWorkspace.shared.notificationCenter

        // Wake notification: immediately check if scheduled run came due while sleeping
        let wakeObs = wsnc.addObserver(
            forName: NSWorkspace.didWakeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, let due = self.nextScheduledDate else { return }
                if Date() >= due {
                    await self.performCleanup(trigger: .scheduled)
                }
            }
        }
        observers.append(wakeObs)

        // Screen sleep notification
        let sleepObs = wsnc.addObserver(
            forName: NSWorkspace.screensDidSleepNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, self.cleanOnLockOrSleep else { return }
                await self.performCleanup(trigger: .screenLockOrSleep)
            }
        }
        observers.append(sleepObs)

        // Screen lock notification
        let lockObs = DistributedNotificationCenter.default().addObserver(
            forName: NSNotification.Name("com.apple.screenIsLocked"),
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, self.cleanOnLockOrSleep else { return }
                await self.performCleanup(trigger: .screenLockOrSleep)
            }
        }
        distributedObservers.append(lockObs)
    }

    private func postCompletionNotification(report: CleanupReport) {
        let center = UNUserNotificationCenter.current()
        center.requestAuthorization(options: [.alert, .sound]) { granted, _ in
            guard granted else { return }
            let content = UNMutableNotificationContent()
            content.title = "Recent Files Cleared"
            content.body = "Wiped recent histories across \(report.stats.count) categories in \(String(format: "%.2f", report.durationSeconds))s."
            let req = UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil)
            center.add(req)
        }
    }
}
