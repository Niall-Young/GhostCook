import XCTest
import AppKit
@testable import Onecook

final class OnecookTests: XCTestCase {
    private var defaults: UserDefaults!
    private var settings: Settings!
    private var suite: String!
    override func setUp() {
        super.setUp()
        suite = "dev.nialyoung.onecook.tests." + UUID().uuidString
        defaults = UserDefaults(suiteName: suite)!
        settings = Settings(defaults: defaults)
    }
    override func tearDown() {
        defaults.removePersistentDomain(forName: suite)
        settings = nil; defaults = nil
        super.tearDown()
    }
    func testCatalogHas31UniqueControlsAndValidSymbols() {
        XCTAssertEqual(Control.all.count, 31)
        XCTAssertEqual(Set(Control.all.map(\.id)).count, 31)
        for control in Control.all {
            XCTAssertNotNil(NSImage(systemSymbolName: control.symbol, accessibilityDescription: nil), control.id)
        }
    }
    func testThemeDefaultsPersistsAndRecoversFromUnknownValue() {
        XCTAssertEqual(settings.theme, .system)
        for theme in AppTheme.allCases {
            settings.theme = theme
            XCTAssertEqual(Settings(defaults: defaults).theme, theme)
        }
        defaults.set("unknown-theme", forKey: "theme")
        XCTAssertEqual(Settings(defaults: defaults).theme, .system)
    }
    func testThemeUsesSystemAppearanceWithoutChangingSystemSetting() {
        XCTAssertNil(AppTheme.system.appearance)
        XCTAssertEqual(AppTheme.light.appearance?.name, .aqua)
        XCTAssertEqual(AppTheme.dark.appearance?.name, .darkAqua)
    }
    func testCorruptAndDuplicateOrderPreservesEveryControl() {
        defaults.set(["awake", "unknown", "awake", "desktop"], forKey: "order")
        XCTAssertEqual(Array(settings.order.prefix(2)), ["awake", "desktop"])
        XCTAssertEqual(Set(settings.order), Set(Control.all.map(\.id)))
        XCTAssertEqual(settings.order.count, 31)
    }
    func testEmptyVisibilityRemainsEmptyAfterRestoring() {
        settings.visible = []
        XCTAssertTrue(Settings(defaults: defaults).selectedControls.isEmpty)
    }
    func testUnknownVisibleIDsAndDuplicatesAreRemoved() {
        settings.visible = ["awake", "bad", "awake"]
        XCTAssertEqual(settings.visible, ["awake"])
    }
    func testMoveReordersWithoutChangingSelectedControls() {
        let selected = settings.visible
        settings.move("trueTone", before: "desktop")
        XCTAssertEqual(settings.order.first, "trueTone")
        XCTAssertEqual(settings.visible, selected)
        XCTAssertEqual(settings.selectedControls.first?.id, "trueTone")
        settings.move("trueTone", before: nil)
        XCTAssertEqual(settings.order.last, "trueTone")
    }
    func testTimersPersistAcrossSettingsInstances() {
        let deadline = Date(timeIntervalSince1970: 1800000000)
        settings.deadlines = ["awake": deadline]
        let restored = Settings(defaults: defaults)
        XCTAssertEqual(restored.deadlines["awake"], deadline)
    }
    func testCorruptStoredDataDoesNotCrash() {
        defaults.set(Data("broken".utf8), forKey: "deadlines")
        XCTAssertTrue(settings.deadlines.isEmpty)
    }
    func testConfirmationPolicyMatchesDirectCleanupActions() {
        for id in ["xcodeClean", "quitApps", "ejectDisk"] {
            XCTAssertTrue(Control.all.first { $0.id == id }!.needsConfirmation)
        }
    }
    func testDownloadsAndTrashExecuteWithoutAppConfirmation() {
        for id in ["emptyTrash", "clearDownloads", "clipboard"] {
            XCTAssertFalse(Control.all.first { $0.id == id }!.needsConfirmation)
        }
    }
    @MainActor func testClipboardClickClearsAllTypesAndShowsTemporaryFeedback() throws {
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        settings.visible = ["clipboard"]
        let store = ControlStore(settings: settings, pasteboard: pasteboard)
        let controller = ControlsViewController(store: store)
        let view = controller.view
        for english in [false, true] {
            settings.english = english
            let item = NSPasteboardItem()
            item.setString("Clipboard regression", forType: .string)
            item.setString("<b>Clipboard regression</b>", forType: .html)
            item.setString(FileManager.default.temporaryDirectory.absoluteString, forType: .fileURL)
            XCTAssertTrue(pasteboard.writeObjects([item]))
            let currentToggle = try XCTUnwrap(descendants(view).compactMap { $0 as? ControlSwitch }.first)
            currentToggle.performClick(nil)
            XCTAssertTrue(pasteboard.types?.isEmpty ?? true)
            XCTAssertNil(pasteboard.string(forType: .string))
            XCTAssertNotNil(store.state("clipboard").completedAt)
            XCTAssertFalse(store.state("clipboard").busy)
            XCTAssertFalse(store.state("clipboard").enabled)
            XCTAssertTrue(descendants(view).compactMap { $0 as? NSTextField }.contains {
                $0.stringValue == (english ? "Clipboard cleared" : "剪贴板已清空")
            })
        }
        XCTAssertTrue(try XCTUnwrap(descendants(view).compactMap { $0 as? ControlSwitch }.first).isEnabled)
        let reset = XCTNSNotificationExpectation(name: .controlsChanged, object: store)
        reset.handler = { _ in store.state("clipboard").completedAt == nil }
        wait(for: [reset], timeout: 4)
        XCTAssertTrue(descendants(view).compactMap { $0 as? NSTextField }.contains { $0.stringValue == "Clear clipboard" })
    }
    func testAppleScriptHonorsOperationTimeout() {
        XCTAssertThrowsError(try Command.script("delay 2", timeout: 0.1))
        XCTAssertEqual(try Command.script("return \"ok\"", timeout: 5), "ok")
    }
    func testAilyStatusParsesBuildPreambleAndNestedResponses() {
        XCTAssertEqual(AilyService.parseStatus("build 1\n{\"running\":true}\n"), true)
        XCTAssertEqual(AilyService.parseStatus("{\"daemon\":{\"running\":false}}"), false)
        XCTAssertEqual(AilyService.parseStatus("{\"ok\":true,\"data\":{\"running\":true}}"), true)
        XCTAssertEqual(AilyService.parseStatus("{\"ok\":false,\"error\":{\"code\":\"DAEMON_UNREACHABLE\"}}"), false)
        XCTAssertNil(AilyService.parseStatus("not JSON"))
        XCTAssertNil(AilyService.parseStatus("{\"message\":\"permission denied\"}"))
    }
    func testAilyLaunchctlJobParsingIgnoresNestedCoalitionState() {
        let failed = """
        gui/501/dev.nialyoung.onecook.aily-start.1 = {
        \tactive count = 0
        \tstate = not running
        \truns = 1
        \tlast exit code = 1
        \tresource coalition = {
        \t\tstate = active
        \t}
        }
        """
        let failedJob = AilyService.parseLaunchctlJob(failed)
        XCTAssertEqual(failedJob, AilyJobStatus(running: false, runs: 1, exitCode: 1))
        XCTAssertEqual(failedJob?.finished, true)

        let running = """
        gui/501/dev.nialyoung.onecook.aily-start.2 = {
        \tstate = running
        \truns = 1
        \tlast exit code = (never exited)
        }
        """
        let runningJob = AilyService.parseLaunchctlJob(running)
        XCTAssertEqual(runningJob, AilyJobStatus(running: true, runs: 1, exitCode: nil))
        XCTAssertEqual(runningJob?.finished, false)

        let signaled = """
        gui/501/dev.nialyoung.onecook.aily-start.3 = {
        \tstate = not running
        \truns = 1
        \tlast exit code = 15: terminated
        }
        """
        XCTAssertEqual(AilyService.parseLaunchctlJob(signaled)?.exitCode, 15)
    }
    func testAilyStartupFailureDetectsAuthRepairLoginAndGenericErrors() {
        let expiredStderr = """
        daemon failed to start within 120000ms — see /tmp/aily-cli.log
        authentication required: Saved login is invalid or no longer accepted. Sign in again to continue (env=online).
        repair: aily-cli auth repair --as 7095756091555840003 --env online
        Aily runtime build: version=0.1.44 aggregate=abc ref=abc
        """
        let expiredError = AilyService.parseStartupFailure(stdout: "", stderr: expiredStderr, exitCode: 1)
        XCTAssertEqual(
            expiredError,
            .authenticationRequired(
                detail: "authentication required: Saved login is invalid or no longer accepted. Sign in again to continue (env=online).",
                repairArguments: ["auth", "repair", "--as", "7095756091555840003", "--env", "online"],
                logPath: "/tmp/aily-cli.log"
            )
        )
        XCTAssertFalse(expiredError.localizedMessage(english: false).contains("authentication required"))
        XCTAssertFalse(expiredError.localizedMessage(english: true).contains("authentication required"))

        let expiredWithoutRepairLine = "authentication required: Saved login is invalid or no longer accepted."
        XCTAssertEqual(
            AilyService.parseStartupFailure(stdout: "", stderr: expiredWithoutRepairLine, exitCode: 1, defaultLogPath: "/tmp/default.log"),
            .authenticationRequired(
                detail: expiredWithoutRepairLine,
                repairArguments: ["auth", "repair"],
                logPath: "/tmp/default.log"
            )
        )

        let notLoggedIn = "No user logged in under env \"online\"; run `aily-cli login --env online`."
        XCTAssertEqual(
            AilyService.parseStartupFailure(stdout: "", stderr: notLoggedIn, exitCode: 1),
            .authenticationRequired(
                detail: notLoggedIn,
                repairArguments: ["login", "--env", "online"],
                logPath: nil
            )
        )

        let generic = """
        daemon failed to start within 120000ms — see /tmp/aily-cli.log
        last daemon error: dial tcp: i/o timeout
        Aily runtime build: version=0.1.44
        """
        XCTAssertEqual(
            AilyService.parseStartupFailure(stdout: "", stderr: generic, exitCode: 1),
            .failed(
                zh: "飞书 aily 启动失败。",
                en: "Failed to start Feishu aily.",
                detail: "last daemon error: dial tcp: i/o timeout",
                logPath: "/tmp/aily-cli.log"
            )
        )
    }
    func testAilySafeAuthArgumentsFiltersUntrustedFlagsAndValues() {
        XCTAssertEqual(
            AilyService.safeAuthArguments(["auth", "repair", "--as", "7095756091555840003", "--env", "online", "--extra", "evil"]),
            ["auth", "repair", "--as", "7095756091555840003", "--env", "online"]
        )
        XCTAssertEqual(
            AilyService.safeAuthArguments(["auth", "repair", "--as", "$(rm -rf /)", "--env", "invalid"]),
            ["auth", "repair"]
        )
        XCTAssertEqual(
            AilyService.safeAuthArguments(["daemon", "stop"]),
            ["auth", "repair"]
        )
        XCTAssertEqual(
            AilyService.safeAuthArguments(["login", "--env", "boe", "--as", "123"]),
            ["login", "--env", "boe"]
        )
    }
    func testBatteryLevelsBelongOnlyToTheSelectedDevice() {
        let inventory: [String: Any] = ["devices": [["My AirPods": ["device_address": "AA-BB", "battery_left": "80%", "battery_right": "70%"]], ["Other": ["battery_left": "10%"]]]]
        XCTAssertEqual(BluetoothAudio.batteryValues(inventory, name: "My AirPods", address: "aa:bb"), ["80%", "70%"])
        XCTAssertTrue(BluetoothAudio.batteryValues(inventory, name: "Missing", address: "xx").isEmpty)
    }
    func testCommandUsesLiteralArguments() throws {
        let literal = "$(whoami) `uname` ; echo unsafe"
        XCTAssertEqual(try Command.run("/usr/bin/printf", ["%s", literal]), literal)
    }
    func testCommandDoesNotBlockOnLargeOutput() throws {
        let output = try Command.run("/usr/bin/awk", ["BEGIN { for (i=0; i<20000; i++) print \"abcdefghij\" }"], timeout: 5)
        XCTAssertGreaterThan(output.utf8.count, 200000)
    }
    func testCommandTimeoutAndNonzeroExitAreErrors() {
        let start = Date()
        XCTAssertThrowsError(try Command.run("/bin/sleep", ["10"], timeout: 0.1))
        XCTAssertLessThan(Date().timeIntervalSince(start), 4)
        XCTAssertThrowsError(try Command.run("/usr/bin/false", []))
    }
    @MainActor func testTransparentPanelUsesOnlyOneShadowSource() {
        let panel = ControlsPanel(contentRect: NSRect(x: 0, y: 0, width: 360, height: 519),
                                  styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        defer { panel.close() }
        XCTAssertFalse(panel.isOpaque)
        XCTAssertEqual(panel.backgroundColor, .clear)
        if #available(macOS 26, *) { XCTAssertFalse(panel.hasShadow) }
        else { XCTAssertTrue(panel.hasShadow) }
    }
    @MainActor func testCurrentSystemUsesNativeMaterialAndRowsAreBounded() {
        let store = ControlStore(settings: settings)
        let controller = ControlsViewController(store: store)
        let view = controller.view
        view.setFrameSize(controller.panelSize)
        view.layoutSubtreeIfNeeded()
        if #available(macOS 26, *) {
            let glass = descendants(view).compactMap { $0 as? NSGlassEffectView }.first
            XCTAssertNotNil(glass)
            XCTAssertNotEqual(glass?.layer?.masksToBounds, true)
            XCTAssertEqual(glass?.contentView?.layer?.masksToBounds, true)
            XCTAssertEqual(glass?.frame, view.bounds.insetBy(dx: ControlsViewController.shadowInset, dy: ControlsViewController.shadowInset))
        }
        else { XCTAssertTrue(view is NSVisualEffectView) }
        let scroll = descendants(view).compactMap { $0 as? NSScrollView }.first!
        let scrollFrame = view.convert(scroll.bounds, from: scroll)
        XCTAssertEqual(view.bounds.maxY - scrollFrame.maxY, 12 + ControlsViewController.shadowInset, accuracy: 1)
        XCTAssertEqual(scroll.frame.height, 440, accuracy: 1)
        XCTAssertFalse(scroll.hasVerticalScroller)
        settings.visible = Control.all.map(\.id)
        controller.view.layoutSubtreeIfNeeded()
        let nextScroll = descendants(view).compactMap { $0 as? NSScrollView }.first!
        XCTAssertTrue(nextScroll.hasVerticalScroller)
        XCTAssertEqual(nextScroll.frame.height, 440, accuracy: 1)
        XCTAssertEqual(nextScroll.documentView?.subviews.count, 31)
        XCTAssertEqual(controller.desiredHeight, 519)
    }
    @MainActor func testSharedLabelsEnforceMinimumTextSize() {
        XCTAssertEqual(label("Contact", size: 10).font?.pointSize, 14)
        XCTAssertEqual(label("Title", size: 19).font?.pointSize, 19)
        XCTAssertEqual(ActionButton(title: "Settings", handler: {}).font?.pointSize, 14)
    }
    @MainActor func testPreferencesRoutingAndLocalizedControlSearch() throws {
        let controller = PreferencesController(settings: settings)
        let window = try XCTUnwrap(controller.window)
        let list = controller.controls
        _ = list.view
        for english in [false, true] {
            controller.selectPane(1)
            settings.english = english
            XCTAssertEqual(controller.selectedPane, 1)
            let search = try XCTUnwrap(descendants(list.view).compactMap { $0 as? NSSearchField }.first)
            let table = try XCTUnwrap(descendants(list.view).compactMap { $0 as? NSTableView }.first)
            XCTAssertEqual(table.numberOfRows, 31)
            XCTAssertGreaterThanOrEqual(search.font?.pointSize ?? 0, 14)
            XCTAssertEqual(search.placeholderString, english ? "Search controls" : "搜索控制项")
            search.stringValue = "aily"
            list.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification, object: search))
            XCTAssertEqual(table.numberOfRows, 1)
            search.stringValue = "no matching control"
            list.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification, object: search))
            XCTAssertEqual(table.numberOfRows, 0)
            search.stringValue = ""
            list.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification, object: search))
            XCTAssertEqual(table.numberOfRows, 31)
            controller.selectPane(0)
            XCTAssertEqual(controller.selectedPane, 0)
        }
        window.close()
    }
    @MainActor func testKeepAwakeCreatesAndReleasesRealAssertion() {
        let store = ControlStore(settings: settings)
        let control = Control.all.first { $0.id == "awake" }!
        let enabled = XCTNSNotificationExpectation(name: .controlsChanged, object: store)
        enabled.handler = { _ in store.state("awake").enabled && !store.state("awake").busy }
        store.perform(control, enabled: true, duration: 1800)
        wait(for: [enabled], timeout: 5)
        XCTAssertNotNil(settings.deadlines["awake"])
        let stopped = XCTNSNotificationExpectation(name: .controlsChanged, object: store)
        stopped.handler = { _ in !store.state("awake").enabled && !store.state("awake").busy }
        store.perform(control, enabled: false)
        wait(for: [stopped], timeout: 5)
        XCTAssertNil(settings.deadlines["awake"])
    }
    func testCommandBoolReadsNativePreferencesAndFallbacks() {
        XCTAssertTrue(Command.bool(suite, "missingTrue", fallback: true))
        XCTAssertFalse(Command.bool(suite, "missingFalse", fallback: false))
        defaults.set(true, forKey: "boolTrue")
        defaults.set(false, forKey: "boolFalse")
        defaults.set(1, forKey: "intTrue")
        defaults.set(0, forKey: "intFalse")
        defaults.set("YES", forKey: "stringYes")
        defaults.set("true", forKey: "stringTrue")
        defaults.set("1", forKey: "stringOne")
        defaults.set("false", forKey: "stringFalse")
        XCTAssertTrue(Command.bool(suite, "boolTrue"))
        XCTAssertFalse(Command.bool(suite, "boolFalse", fallback: true))
        XCTAssertTrue(Command.bool(suite, "intTrue"))
        XCTAssertFalse(Command.bool(suite, "intFalse", fallback: true))
        XCTAssertTrue(Command.bool(suite, "stringYes"))
        XCTAssertTrue(Command.bool(suite, "stringTrue"))
        XCTAssertTrue(Command.bool(suite, "stringOne"))
        XCTAssertFalse(Command.bool(suite, "stringFalse", fallback: true))
    }
    @MainActor func testRefreshUpdatesFastImmediatelyAndProbesOnlyVisibleSlowControlsConcurrently() {
        settings.visible = ["lowPower", "highPower", "feishuAily"]
        let lock = NSLock()
        var probed: [String] = []
        let releaseAily = DispatchSemaphore(value: 0)
        let store = ControlStore(
            settings: settings,
            slowProbe: { id in
                lock.lock(); probed.append(id); lock.unlock()
                if id == "feishuAily" {
                    _ = releaseAily.wait(timeout: .now() + 5)
                    return ControlState(enabled: true, available: true, known: true)
                }
                return ControlState(enabled: true, available: true, known: true)
            },
            slowFallback: { _ in nil }
        )

        store.refreshImmediate()
        XCTAssertTrue(store.state("lowPower").known)
        XCTAssertFalse(store.state("highPower").known)
        XCTAssertFalse(store.state("feishuAily").known)

        let highPowerUpdated = XCTNSNotificationExpectation(name: .controlsChanged, object: store)
        highPowerUpdated.handler = { _ in store.state("highPower").known && store.state("highPower").enabled }
        store.refreshSlow()
        wait(for: [highPowerUpdated], timeout: 3)
        XCTAssertFalse(store.state("feishuAily").enabled)

        let ailyUpdated = XCTNSNotificationExpectation(name: .controlsChanged, object: store)
        ailyUpdated.handler = { _ in store.state("feishuAily").known && store.state("feishuAily").enabled }
        releaseAily.signal()
        wait(for: [ailyUpdated], timeout: 3)

        lock.lock()
        let recorded = Set(probed)
        lock.unlock()
        XCTAssertEqual(recorded, Set(["highPower", "feishuAily"]))
    }
    @MainActor func testStaleSlowProbeDoesNotOverwriteNewerPlayerNotification() {
        settings.visible = ["music"]
        let probeStarted = DispatchSemaphore(value: 0)
        let finishProbe = DispatchSemaphore(value: 0)
        let probeFinished = XCTestExpectation(description: "slow probe completed")
        let store = ControlStore(
            settings: settings,
            slowProbe: { _ in
                probeStarted.signal()
                _ = finishProbe.wait(timeout: .now() + 5)
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { probeFinished.fulfill() }
                return ControlState(enabled: false, available: true, known: true)
            },
            slowFallback: { _ in nil }
        )

        store.refreshSlow()
        XCTAssertEqual(probeStarted.wait(timeout: .now() + 3), .success)

        let notification = Notification(
            name: Notification.Name("com.apple.Music.playerInfo"),
            object: nil,
            userInfo: ["Player State": "Playing"]
        )
        store.applyPlayerNotification(id: "music", bundle: "com.apple.Music", notification: notification)
        XCTAssertTrue(store.state("music").enabled)

        finishProbe.signal()
        wait(for: [probeFinished], timeout: 3)
        XCTAssertTrue(store.state("music").enabled)
    }
    private func descendants(_ view: NSView) -> [NSView] { view.subviews.flatMap { [$0] + descendants($0) } }
}
