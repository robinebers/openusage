import AppKit

@MainActor
public final class AppDelegate: NSObject, NSApplicationDelegate {
    private let processStartedAt = ProcessInfo.processInfo.systemUptime
    private var container: AppContainer?
    private var statusItemController: StatusItemController?
    private var singleInstanceLock: SingleInstanceLock.Token?
    private var cliRefresh: CLIRefreshChannel?
    private let updater = UpdaterController()

    public func applicationDidFinishLaunching(_ notification: Notification) {
        AppLog.bootstrap()
        URLCache.shared = URLCache(memoryCapacity: 0, diskCapacity: 0)
        if let bundleID = Bundle.main.bundleIdentifier {
            switch SingleInstanceLock.acquire(bundleIdentifier: bundleID) {
            case .acquired(let token):
                singleInstanceLock = token
            case .alreadyRunning:
                // Hand focus to the copy that owns the lock. Best-effort: LaunchServices can briefly keep
                // a just-terminated copy in its snapshot, so skip corpses, and the peer may not be
                // visible yet — the lock, not this handoff, decides who survives.
                let myPID = NSRunningApplication.current.processIdentifier
                NSRunningApplication.runningApplications(withBundleIdentifier: bundleID)
                    .first { $0.processIdentifier != myPID && !$0.isTerminated && kill($0.processIdentifier, 0) == 0 }?
                    .activate()
                NSApp.terminate(nil)
                return
            case .failed(let message):
                AppLog.error(.lifecycle, "single-instance lock unavailable: \(message)")
            }
        }
        NSApp.disableRelaunchOnLogin()
        #if OPENUSAGE_DEVELOPMENT
        if Bundle.main.bundleIdentifier == DevelopmentDataMode.demoBundleID {
            let container = DemoSession.makeContainer(defaults: .standard)
            AppearanceSetting.applyCurrent()
            start(container)
            statusItemController = StatusItemController(container: container, updater: updater)
            return
        }
        #endif
        AppearanceSetting.applyCurrent()
        if singleInstanceLock != nil { AntigravityCLI().recoverInterruptedSignIns(defaults: .standard) }
        let container = AppContainer(telemetry: PostHogTelemetrySink(), telemetryDefaults: TelemetryRecorder.suite)
        start(container)
        Task { await APIKeyV1Files.importOnce(into: container.accounts) }
        statusItemController = StatusItemController(container: container, updater: updater)
        let launchDurationMS = Int((ProcessInfo.processInfo.systemUptime - processStartedAt) * 1_000)
        AppLog.info(.lifecycle, "launch to status item ready: \(launchDurationMS) ms")
        updater.start()
    }

    private func start(_ container: AppContainer) {
        self.container = container
        container.startRefreshing()
        if singleInstanceLock != nil, let bundleID = Bundle.main.bundleIdentifier {
            cliRefresh = CLIRefreshChannel(bundleIdentifier: bundleID)
            cliRefresh?.listen(store: container.dataStore)
        }
    }

    public func applicationWillTerminate(_ notification: Notification) {
        container?.telemetry.flush()
    }
}
