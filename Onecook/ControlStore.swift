import AppKit
import IOBluetooth
import IOKit.pwr_mgt
import Intents

final class ControlStore {
    static let fastIDs: Set<String> = [
        "desktop", "darkMode", "awake", "hideDock", "hiddenFiles", "hideWidgets",
        "stageManager", "lowPower", "muteMic", "airpods", "nightShift", "trueTone", "dnd"
    ]
    static let slowIDs: Set<String> = ["highPower", "music", "spotify", "feishuAily"]

    let settings: Settings
    let cleaning = CleaningController()
    private let pasteboard: NSPasteboard
    private let slowProbe: (String) -> ControlState?
    private let slowFallback: (String) -> ControlState?
    private let cleanupQueue = DispatchQueue(label: "dev.nialyoung.onecook.cleanup", qos: .userInitiated)
    private let ailyQueue = DispatchQueue(label: "dev.nialyoung.onecook.aily", qos: .userInitiated)
    private let pluginQueue = DispatchQueue(label: "dev.nialyoung.onecook.plugins", qos: .userInitiated, attributes: .concurrent)
    private let queue = DispatchQueue(label: "dev.nialyoung.onecook.operations", qos: .userInitiated)
    private let probeQueue = DispatchQueue(label: "dev.nialyoung.onecook.probe", qos: .userInitiated, attributes: .concurrent)
    private(set) var states: [String: ControlState] = [:]
    private var pluginTitles: [String: String] = [:]
    private var pluginCompletionMessages: [String: String] = [:]
    private var assertion: IOPMAssertionID = 0
    private var activeFastProbes: Set<String> = []
    private var activeProbes: Set<String> = []
    private var generations: [String: UInt64] = [:]
    private var lastVisibleIDs: Set<String>
    private var observing = false
    private var bluetoothConnectNotification: IOBluetoothUserNotification?
    private var bluetoothDisconnectNotifications: [String: IOBluetoothUserNotification] = [:]
    private var timer: Timer?
    private var shutdownID: UUID?
    private var focusAuthorizationRequested = false
    private var retryAfter: [String: Date] = [:]
    private(set) var audioDeviceName: String?
    var previousApp: NSRunningApplication?
    var onError: ((Control, Error) -> Void)?
    var onBeforeExternalUI: (() -> Void)?
    init(
        settings: Settings,
        pasteboard: NSPasteboard = .general,
        slowProbe: @escaping (String) -> ControlState? = ControlStore.defaultSlowProbe,
        slowFallback: @escaping (String) -> ControlState? = ControlStore.defaultImmediateSlowFallback
    ) {
        self.settings = settings
        self.pasteboard = pasteboard
        self.slowProbe = slowProbe
        self.slowFallback = slowFallback
        self.lastVisibleIDs = Set(settings.selectedControls.map(\.id))
        for control in Control.all { states[control.id] = ControlState(known: control.isAction) }
        syncPluginStates()
        if let manager = settings.pluginManager {
            NotificationCenter.default.addObserver(self, selector: #selector(pluginsChanged), name: .pluginsChanged, object: manager)
        }
        cleaning.onScreenStopped = { [weak self] in self?.states["cleanScreen"]?.enabled = false; self?.changed() }
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in self?.tick() }
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(wake), name: NSWorkspace.didWakeNotification, object: nil)
    }
    deinit {
        timer?.invalidate()
        stopObserving()
        NotificationCenter.default.removeObserver(self)
        NSWorkspace.shared.notificationCenter.removeObserver(self)
    }
    func state(_ id: String) -> ControlState { states[id] ?? ControlState() }
    func pluginTitle(_ id: String) -> String? { pluginTitles[id] }
    func pluginCompletionMessage(_ id: String) -> String? { pluginCompletionMessages[id] }
    func changed() { NotificationCenter.default.post(name: .controlsChanged, object: self) }
    private var visibleIDs: Set<String> { Set(settings.selectedControls.map(\.id)) }
    private func bumpGeneration(_ id: String) { generations[id, default: 0] &+= 1 }

    private func makePluginContext() -> PluginExecutionContext {
        PluginExecutionContext(
            english: settings.english,
            theme: settings.theme,
            frontAppBundleID: previousApp?.bundleIdentifier,
            frontAppName: previousApp?.localizedName
        )
    }

    @objc private func pluginsChanged() {
        syncPluginStates()
        changed()
    }

    private func syncPluginStates() {
        let validIDs = Set(settings.allControls.map(\.id))
        for key in Array(states.keys) where !validIDs.contains(key) {
            states.removeValue(forKey: key)
            pluginTitles.removeValue(forKey: key)
            pluginCompletionMessages.removeValue(forKey: key)
        }
        for control in settings.pluginManager?.controls ?? [] where states[control.id] == nil {
            let hasStatus = settings.pluginManager?.control(forID: control.id)?.hasStatusCommand ?? false
            states[control.id] = ControlState(known: control.isAction || !hasStatus)
        }
    }

    func startObserving() {
        guard !observing else { return }
        observing = true
        bluetoothConnectNotification = IOBluetoothDevice.register(
            forConnectNotifications: self,
            selector: #selector(bluetoothConnected(_:device:))
        )
        for device in BluetoothAudio.audioDevices where device.isConnected() {
            registerBluetoothDisconnect(for: device)
        }
        DistributedNotificationCenter.default().addObserver(
            self,
            selector: #selector(systemDarkModeChanged),
            name: Notification.Name("AppleInterfaceThemeChangedNotification"),
            object: nil
        )
        DistributedNotificationCenter.default().addObserver(
            self,
            selector: #selector(musicPlayerStateChanged(_:)),
            name: Notification.Name("com.apple.Music.playerInfo"),
            object: nil
        )
        DistributedNotificationCenter.default().addObserver(
            self,
            selector: #selector(spotifyPlayerStateChanged(_:)),
            name: Notification.Name("com.spotify.client.PlaybackStateChanged"),
            object: nil
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(lowPowerModeChanged),
            name: .NSProcessInfoPowerStateDidChange,
            object: nil
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(settingsChanged(_:)),
            name: .settingsChanged,
            object: settings
        )
        NSWorkspace.shared.notificationCenter.addObserver(
            self,
            selector: #selector(applicationTerminated(_:)),
            name: NSWorkspace.didTerminateApplicationNotification,
            object: nil
        )
    }

    func stopObserving() {
        guard observing else { return }
        observing = false
        bluetoothConnectNotification?.unregister()
        bluetoothConnectNotification = nil
        for notification in bluetoothDisconnectNotifications.values { notification.unregister() }
        bluetoothDisconnectNotifications.removeAll()
        DistributedNotificationCenter.default().removeObserver(self)
        NotificationCenter.default.removeObserver(self, name: .NSProcessInfoPowerStateDidChange, object: nil)
        NotificationCenter.default.removeObserver(self, name: .settingsChanged, object: settings)
        NSWorkspace.shared.notificationCenter.removeObserver(self, name: NSWorkspace.didTerminateApplicationNotification, object: nil)
    }

    private func registerBluetoothDisconnect(for device: IOBluetoothDevice) {
        let key = device.addressString ?? device.name ?? ""
        guard !key.isEmpty, bluetoothDisconnectNotifications[key] == nil else { return }
        if let notification = device.register(forDisconnectNotification: self, selector: #selector(bluetoothDisconnected(_:device:))) {
            bluetoothDisconnectNotifications[key] = notification
        }
    }

    @objc private func bluetoothConnected(_ notification: IOBluetoothUserNotification, device: IOBluetoothDevice) {
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            if BluetoothAudio.isAudioDevice(device) {
                self.registerBluetoothDisconnect(for: device)
            }
            self.refreshImmediate(ids: ["airpods"])
        }
    }

    @objc private func bluetoothDisconnected(_ notification: IOBluetoothUserNotification, device: IOBluetoothDevice) {
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            let key = device.addressString ?? device.name ?? ""
            if let existing = self.bluetoothDisconnectNotifications.removeValue(forKey: key) {
                existing.unregister()
            }
            self.refreshImmediate(ids: ["airpods"])
        }
    }

    @objc private func systemDarkModeChanged() {
        DispatchQueue.main.async { [weak self] in self?.refreshImmediate(ids: ["darkMode"]) }
    }

    @objc private func lowPowerModeChanged() {
        DispatchQueue.main.async { [weak self] in self?.refreshImmediate(ids: ["lowPower"]) }
    }

    @objc private func musicPlayerStateChanged(_ notification: Notification) {
        applyPlayerNotification(id: "music", bundle: "com.apple.Music", notification: notification)
    }

    @objc private func spotifyPlayerStateChanged(_ notification: Notification) {
        applyPlayerNotification(id: "spotify", bundle: "com.spotify.client", notification: notification)
    }

    func applyPlayerNotification(id: String, bundle: String, notification: Notification) {
        guard let playerState = notification.userInfo?["Player State"] as? String else { return }
        let normalized = playerState.lowercased()
        let playing = normalized == "playing"
        let apply = { [weak self] in
            guard let self, self.states[id]?.busy != true else { return }
            let installed = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundle) != nil
            self.bumpGeneration(id)
            self.apply(ControlState(enabled: playing, available: installed, known: true), for: id)
            self.changed()
        }
        if Thread.isMainThread { apply() } else { DispatchQueue.main.async(execute: apply) }
    }

    @objc private func applicationTerminated(_ notification: Notification) {
        guard let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
              let bundle = app.bundleIdentifier else { return }
        let id: String
        switch bundle {
        case "com.apple.Music": id = "music"
        case "com.spotify.client": id = "spotify"
        default: return
        }
        DispatchQueue.main.async { [weak self] in
            guard let self, self.states[id]?.busy != true else { return }
            let installed = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundle) != nil
            self.bumpGeneration(id)
            self.apply(ControlState(enabled: false, available: installed, known: true), for: id)
            self.changed()
        }
    }

    @objc private func settingsChanged(_ notification: Notification) {
        let current = visibleIDs
        let added = current.subtracting(lastVisibleIDs)
        lastVisibleIDs = current
        guard !added.isEmpty else { return }
        refresh(ids: added)
    }

    @objc private func wake() { refresh(); tick() }

    private func apply(_ value: ControlState, for id: String) {
        guard states[id]?.busy != true else { return }
        var next = value
        if !next.known { next.enabled = states[id]?.enabled ?? false }
        next.message = states[id]?.message
        states[id] = next
    }

    static func defaultImmediateSlowFallback(_ id: String) -> ControlState? {
        switch id {
        case "music":
            let installed = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.Music") != nil
            let running = !NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.Music").isEmpty
            return (installed && running) ? nil : ControlState(enabled: false, available: installed, known: true)
        case "spotify":
            let installed = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.spotify.client") != nil
            let running = !NSRunningApplication.runningApplications(withBundleIdentifier: "com.spotify.client").isEmpty
            return (installed && running) ? nil : ControlState(enabled: false, available: installed, known: true)
        case "feishuAily":
            return AilyService.installed ? nil : ControlState(enabled: false, available: false, known: true)
        default:
            return nil
        }
    }

    func refreshImmediate(ids: Set<String>? = nil) {
        let targetIDs = ids ?? visibleIDs
        let fastTargets = targetIDs.intersection(Self.fastIDs)
        let slowTargets = targetIDs.intersection(Self.slowIDs)
        var didUpdate = false
        if !fastTargets.isEmpty {
            let awake = states["awake"]?.enabled ?? false
            let (snapshot, audioName) = Self.readFastSnapshot(ids: fastTargets, awake: awake)
            for (id, value) in snapshot where states[id]?.busy != true {
                bumpGeneration(id)
                apply(value, for: id)
                didUpdate = true
            }
            if fastTargets.contains("airpods") {
                audioDeviceName = audioName
                didUpdate = true
            }
        }
        for id in slowTargets where states[id]?.busy != true {
            if let fallback = slowFallback(id) {
                bumpGeneration(id)
                apply(fallback, for: id)
                didUpdate = true
            }
        }
        if didUpdate { changed() }
    }

    func refreshSlow(ids: Set<String>? = nil) {
        let requested = ids ?? visibleIDs
        let builtInTargets = requested.intersection(Self.slowIDs)
        let pluginTargets = requested.compactMap { id -> InstalledPluginControl? in
            guard let item = settings.pluginManager?.control(forID: id), item.hasStatusCommand else { return nil }
            return item
        }
        guard !builtInTargets.isEmpty || !pluginTargets.isEmpty else { return }
        var immediateUpdate = false
        for id in builtInTargets {
            guard states[id]?.busy != true, !activeProbes.contains(id) else { continue }
            if let fallback = slowFallback(id) {
                bumpGeneration(id)
                apply(fallback, for: id)
                immediateUpdate = true
                continue
            }
            activeProbes.insert(id)
            let gen = generations[id] ?? 0
            let probe = slowProbe
            probeQueue.async { [weak self] in
                let result = probe(id)
                DispatchQueue.main.async {
                    guard let self else { return }
                    self.activeProbes.remove(id)
                    guard self.generations[id] ?? 0 == gen, self.states[id]?.busy != true, let result else { return }
                    self.apply(result, for: id)
                    self.changed()
                }
            }
        }
        let context = makePluginContext()
        for item in pluginTargets {
            let id = item.control.id
            guard states[id]?.busy != true, !activeProbes.contains(id) else { continue }
            activeProbes.insert(id)
            let gen = generations[id] ?? 0
            probeQueue.async { [weak self] in
                let result = PluginRunner.probe(item, context: context)
                DispatchQueue.main.async {
                    guard let self else { return }
                    self.activeProbes.remove(id)
                    guard self.generations[id] ?? 0 == gen, self.states[id]?.busy != true else { return }
                    self.apply(result.state, for: id)
                    self.pluginTitles[id] = result.title
                    self.changed()
                }
            }
        }
        if immediateUpdate { changed() }
    }

    func refresh(ids: Set<String>? = nil) {
        let targetIDs = ids ?? visibleIDs
        let fastTargets = targetIDs.intersection(Self.fastIDs).subtracting(activeFastProbes)
        if !fastTargets.isEmpty {
            activeFastProbes.formUnion(fastTargets)
            let awake = states["awake"]?.enabled ?? false
            var snapshotGenerations: [String: UInt64] = [:]
            for id in fastTargets { snapshotGenerations[id] = generations[id] ?? 0 }
            probeQueue.async { [weak self] in
                let (snapshot, audioName) = Self.readFastSnapshot(ids: fastTargets, awake: awake)
                DispatchQueue.main.async {
                    guard let self else { return }
                    self.activeFastProbes.subtract(fastTargets)
                    for (id, value) in snapshot where self.states[id]?.busy != true && self.generations[id] ?? 0 == snapshotGenerations[id] {
                        self.apply(value, for: id)
                    }
                    if fastTargets.contains("airpods"), self.generations["airpods"] ?? 0 == snapshotGenerations["airpods"] {
                        self.audioDeviceName = audioName
                    }
                    self.changed()
                }
            }
        }
        refreshSlow(ids: targetIDs)
    }

    private static func readFastSnapshot(ids: Set<String>, awake: Bool) -> ([String: ControlState], String?) {
        var result: [String: ControlState] = [:]
        var audioName: String?
        func add(_ id: String, _ enabled: Bool, available: Bool = true, known: Bool = true) {
            result[id] = ControlState(enabled: enabled, available: available, known: known)
        }
        if ids.contains("desktop") { add("desktop", !Command.bool("com.apple.finder", "CreateDesktop", fallback: true)) }
        if ids.contains("darkMode") { add("darkMode", Command.globalString("AppleInterfaceStyle") == "Dark") }
        if ids.contains("awake") { add("awake", awake) }
        if ids.contains("hideDock") { add("hideDock", Command.bool("com.apple.dock", "autohide")) }
        if ids.contains("hiddenFiles") { add("hiddenFiles", Command.bool("com.apple.finder", "AppleShowAllFiles")) }
        if ids.contains("hideWidgets") {
            add("hideWidgets", Command.bool("com.apple.WindowManager", "StandardHideWidgets") && Command.bool("com.apple.WindowManager", "StageManagerHideWidgets"))
        }
        if ids.contains("stageManager") { add("stageManager", Command.bool("com.apple.WindowManager", "GloballyEnabled")) }
        if ids.contains("lowPower") { add("lowPower", ProcessInfo.processInfo.isLowPowerModeEnabled) }
        if ids.contains("muteMic") {
            let muted = SystemAudio.inputMuted()
            add("muteMic", muted ?? false, known: muted != nil)
        }
        if ids.contains("airpods") {
            let device = BluetoothAudio.preferred
            add("airpods", device?.isConnected() ?? false, available: device != nil)
            audioName = device?.name
        }
        if ids.contains("nightShift") { result["nightShift"] = DisplayFeatures.state("nightShift") }
        if ids.contains("trueTone") { result["trueTone"] = DisplayFeatures.state("trueTone") }
        if ids.contains("dnd") {
            let focus = INFocusStatusCenter.default
            let focused = focus.authorizationStatus == .authorized ? focus.focusStatus.isFocused : nil
            add("dnd", focused ?? false, known: focused != nil)
        }
        return (result, audioName)
    }

    static func defaultSlowProbe(_ id: String) -> ControlState? {
        switch id {
        case "highPower":
            let power = (try? Command.run("/usr/bin/pmset", ["-g", "custom"], timeout: 3)) ?? ""
            let supported = power.range(of: #"(?m)^\s*(highpowermode|powermode)\s+"#, options: .regularExpression) != nil
            let enabled = power.range(of: #"(?m)^\s*(highpowermode\s+1|powermode\s+2)"#, options: .regularExpression) != nil
            return ControlState(enabled: enabled, available: supported, known: supported)
        case "music":
            let installed = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.Music") != nil
            let running = !NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.Music").isEmpty
            let playing = running ? try? Command.script("tell application \"Music\" to get player state as string") : "stopped"
            return ControlState(enabled: playing == "playing", available: installed, known: playing != nil)
        case "spotify":
            let installed = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.spotify.client") != nil
            let running = !NSRunningApplication.runningApplications(withBundleIdentifier: "com.spotify.client").isEmpty
            let playing = running ? try? Command.script("tell application \"Spotify\" to get player state as string") : "stopped"
            return ControlState(enabled: playing == "playing", available: installed, known: playing != nil)
        case "feishuAily":
            let aily = AilyService.status()
            return ControlState(enabled: aily ?? false, available: AilyService.installed, known: aily != nil)
        default:
            return nil
        }
    }
    func perform(_ control: Control, enabled: Bool? = nil, duration: TimeInterval? = nil) {
        guard !state(control.id).busy else { return }
        if control.id == "dnd", !focusAuthorizationRequested, INFocusStatusCenter.default.authorizationStatus == .notDetermined {
            focusAuthorizationRequested = true
            INFocusStatusCenter.default.requestAuthorization { [weak self] _ in
                DispatchQueue.main.async { self?.perform(control, enabled: enabled, duration: duration) }
            }
            return
        }
        let target = enabled ?? !state(control.id).enabled
        if states[control.id] == nil { states[control.id] = ControlState(known: control.isAction) }
        bumpGeneration(control.id)
        states[control.id]?.busy = true
        states[control.id]?.message = nil
        states[control.id]?.completedAt = nil
        pluginCompletionMessages.removeValue(forKey: control.id)
        changed()
        if let pluginControl = settings.pluginManager?.control(forID: control.id) {
            let context = makePluginContext()
            pluginQueue.async {
                do {
                    let result = try PluginRunner.perform(pluginControl, targetEnabled: target, context: context)
                    DispatchQueue.main.async {
                        if let title = result.title { self.pluginTitles[control.id] = title }
                        if control.isAction, let message = result.message {
                            self.pluginCompletionMessages[control.id] = message
                        }
                        self.complete(control, enabled: result.enabled, duration: nil, error: nil)
                    }
                } catch {
                    DispatchQueue.main.async {
                        self.complete(control, enabled: target, duration: nil, error: error)
                    }
                }
            }
            return
        }
        let front = previousApp
        let protected = settings.protectedVolumes
        if ["dnd", "lowPower", "highPower", "frontApp", "hideWindow", "lockScreen", "cleanScreen"].contains(control.id) { onBeforeExternalUI?() }
        if ["cleanScreen", "lockKeyboard", "clipboard", "frontApp", "hideWindow", "quitApps"].contains(control.id) {
            do {
                switch control.id {
                case "cleanScreen": cleaning.setScreen(target, settings: settings)
                case "lockKeyboard": try cleaning.setKeyboard(target)
                case "clipboard":
                    pasteboard.clearContents()
                    guard pasteboard.types?.isEmpty ?? true else {
                        throw OperationError("剪贴板未能清空，请重试 / Could not clear the clipboard; try again")
                    }
                case "frontApp":
                    let apps = NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular && $0.processIdentifier != getpid() && $0 != front }
                    _ = apps.first?.activate(options: .activateIgnoringOtherApps)
                case "hideWindow": _ = front?.hide()
                case "quitApps":
                    for app in NSWorkspace.shared.runningApplications where app.activationPolicy == .regular && app.processIdentifier != getpid() && app != front && app.bundleIdentifier != "com.apple.finder" { app.terminate() }
                default: break
                }
                complete(control, enabled: target, duration: duration, error: nil)
            } catch { complete(control, enabled: target, duration: nil, error: error) }
            return
        }
        let operationQueue: DispatchQueue
        if ["emptyTrash", "clearDownloads", "xcodeClean"].contains(control.id) {
            operationQueue = cleanupQueue
        } else if control.id == "feishuAily" {
            operationQueue = ailyQueue
        } else {
            operationQueue = queue
        }
        operationQueue.async {
            do {
                try self.execute(control.id, enabled: target, protected: protected)
                DispatchQueue.main.async { self.complete(control, enabled: target, duration: duration, error: nil) }
            } catch { DispatchQueue.main.async { self.complete(control, enabled: target, duration: nil, error: error) } }
        }
    }
    func repairFeishuAily(arguments: [String]) {
        guard let control = Control.all.first(where: { $0.id == "feishuAily" }), !state(control.id).busy else { return }
        bumpGeneration(control.id)
        states[control.id]?.busy = true
        states[control.id]?.message = nil
        states[control.id]?.completedAt = nil
        changed()
        ailyQueue.async {
            do {
                try AilyService.repairAndStart(arguments: arguments)
                DispatchQueue.main.async { self.complete(control, enabled: true, duration: nil, error: nil) }
            } catch {
                DispatchQueue.main.async { self.complete(control, enabled: true, duration: nil, error: error) }
            }
        }
    }
    private func complete(_ control: Control, enabled: Bool, duration: TimeInterval?, error: Error?) {
        bumpGeneration(control.id)
        states[control.id]?.busy = false
        if let error {
            states[control.id]?.message = error.localizedDescription
            if settings.deadlines[control.id] != nil { retryAfter[control.id] = Date().addingTimeInterval(60) }
            onError?(control, error)
        } else {
            states[control.id]?.enabled = control.isAction ? false : enabled
            states[control.id]?.known = true
            if control.isTimed {
                if enabled, let duration { settings.deadlines[control.id] = Date().addingTimeInterval(duration) }
                else { settings.deadlines.removeValue(forKey: control.id) }
                retryAfter.removeValue(forKey: control.id)
            }
            if control.isAction {
                let completedAt = Date()
                states[control.id]?.completedAt = completedAt
                states[control.id]?.message = settings.text("已完成", "Completed")
                DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in
                    guard let self, self.states[control.id]?.completedAt == completedAt else { return }
                    self.states[control.id]?.completedAt = nil
                    self.states[control.id]?.message = nil
                    self.pluginCompletionMessages.removeValue(forKey: control.id)
                    self.changed()
                }
            }
        }
        changed()
    }
    private func execute(_ id: String, enabled: Bool, protected: [String]) throws {
        let literal = enabled ? "true" : "false"
        switch id {
        case "awake":
            if enabled && assertion == 0 {
                var value: IOPMAssertionID = 0
                let code = IOPMAssertionCreateWithName(kIOPMAssertionTypePreventUserIdleDisplaySleep as CFString, IOPMAssertionLevel(kIOPMAssertionLevelOn), "GhostCook keep awake" as CFString, &value)
                guard code == kIOReturnSuccess else { throw OperationError("无法保持唤醒 / Cannot prevent sleep") }
                assertion = value
            } else if !enabled && assertion != 0 { IOPMAssertionRelease(assertion); assertion = 0 }
        case "desktop": try Command.set("com.apple.finder", "CreateDesktop", !enabled); _ = try? Command.run("/usr/bin/killall", ["Finder"])
        case "darkMode": try Command.script("tell application \"System Events\" to tell appearance preferences to set dark mode to \(literal)")
        case "hideDock": try Command.set("com.apple.dock", "autohide", enabled); _ = try Command.run("/usr/bin/killall", ["Dock"])
        case "hiddenFiles": try Command.set("com.apple.finder", "AppleShowAllFiles", enabled); _ = try? Command.run("/usr/bin/killall", ["Finder"])
        case "hideWidgets":
            try Command.set("com.apple.WindowManager", "StandardHideWidgets", enabled)
            try Command.set("com.apple.WindowManager", "StageManagerHideWidgets", enabled)
            _ = try Command.run("/usr/bin/killall", ["Dock"])
        case "stageManager": try Command.set("com.apple.WindowManager", "GloballyEnabled", enabled); _ = try Command.run("/usr/bin/killall", ["Dock"])
        case "muteMic":
            if enabled, let value = Int(try Command.script("input volume of (get volume settings)")), value > 0 { settings.defaults.set(value, forKey: "previousInputVolume") }
            let saved = settings.defaults.integer(forKey: "previousInputVolume")
            try Command.script("set volume input volume \(enabled ? 0 : (saved > 0 ? saved : 50))")
            if !enabled { settings.defaults.removeObject(forKey: "previousInputVolume") }
        case "airpods": try BluetoothAudio.setConnected(enabled)
        case "nightShift", "trueTone": try DisplayFeatures.set(id, enabled)
        case "dnd": try ControlCenter.set(menu: "com.apple.menuextra.focusmode", checkbox: "focus-mode-activity-com.apple.donotdisturb.mode.default", enabled: enabled, focus: true)
        case "lowPower", "highPower": try ControlCenter.set(menu: "com.apple.menuextra.battery", checkbox: id == "lowPower" ? "energy-mode-low" : "energy-mode-high", enabled: enabled)
        case "music", "spotify": try Command.script("tell application \"\(id == "music" ? "Music" : "Spotify")\" to \(enabled ? "play" : "pause")")
        case "screenSaver": _ = try Command.run("/usr/bin/open", ["-a", "ScreenSaverEngine"])
        case "displaySleep": _ = try Command.run("/usr/bin/pmset", ["displaysleepnow"])
        case "lockScreen": try Command.script("tell application \"System Events\" to keystroke \"q\" using {control down, command down}")
        case "emptyTrash": try Command.script("with timeout of 3600 seconds\ntell application \"Finder\" to empty trash\nend timeout", timeout: 3610)
        case "clearDownloads", "xcodeClean":
            let directory = id == "clearDownloads" ? FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first! : FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Developer/Xcode/DerivedData")
            if FileManager.default.fileExists(atPath: directory.path) {
                for item in try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil) { try FileManager.default.trashItem(at: item, resultingItemURL: nil) }
            }
        case "ejectDisk": try Volumes.eject(excluding: protected)
        case "feishuAily": try AilyService.set(enabled)
        default: throw OperationError("无法执行此控制项 / Unsupported control")
        }
    }
    private func tick() {
        let now = Date()
        for (id, deadline) in settings.deadlines where deadline <= now && (retryAfter[id] ?? .distantPast) <= now && !state(id).busy {
            if let control = Control.all.first(where: { $0.id == id }) { perform(control, enabled: false) }
        }
        if !settings.deadlines.isEmpty { changed() }
    }
    func shutdown(completion: @escaping () -> Void) {
        let id = UUID()
        shutdownID = id
        timer?.invalidate()
        cleaning.stopAll()
        let timedIDs = Array(settings.deadlines.keys)
        queue.async {
            var failed: [String: Date] = [:]
            for id in timedIDs {
                do { try self.execute(id, enabled: false, protected: []) }
                catch { failed[id] = Date() }
            }
            if self.assertion != 0 { IOPMAssertionRelease(self.assertion); self.assertion = 0 }
            // terminate() can run a nested AppKit event loop while a main-queue
            // Swift task is still on the stack. That loop cannot re-enter the
            // main dispatch queue, so deliver the reply through the run loop.
            RunLoop.main.perform(inModes: [.common]) {
                guard self.shutdownID == id else { return }
                self.settings.deadlines = failed
                completion()
            }
        }
    }
    func resumeAfterCancelledShutdown() {
        shutdownID = nil
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in self?.tick() }
    }
}
