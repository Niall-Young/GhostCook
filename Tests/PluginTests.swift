import XCTest
import AppKit
@testable import Onecook

final class PluginTests: XCTestCase {
    private var rootDir: URL!
    private var pluginsDir: URL!
    private var dataDir: URL!
    private var suite: String!
    private var defaults: UserDefaults!

    override func setUpWithError() throws {
        try super.setUpWithError()
        rootDir = FileManager.default.temporaryDirectory.appendingPathComponent("ghostcook-plugin-tests-" + UUID().uuidString, isDirectory: true)
        pluginsDir = rootDir.appendingPathComponent("Plugins", isDirectory: true)
        dataDir = rootDir.appendingPathComponent("PluginData", isDirectory: true)
        try FileManager.default.createDirectory(at: rootDir, withIntermediateDirectories: true)
        suite = "dev.nialyoung.onecook.plugin-tests." + UUID().uuidString
        defaults = UserDefaults(suiteName: suite)!
    }

    override func tearDownWithError() throws {
        defaults.removePersistentDomain(forName: suite)
        defaults = nil
        try? FileManager.default.removeItem(at: rootDir)
        try super.tearDownWithError()
    }

    func testPluginSourceParsingSupportsGitURLsShorthandCloneCommandsAndLocalPaths() throws {
        let github = try PluginSource.parse("https://github.com/alice/cool-plugin")
        XCTAssertEqual(github.displayText, "alice/cool-plugin")
        if case let .git(url, branch, gh) = github.kind {
            XCTAssertEqual(url, "https://github.com/alice/cool-plugin.git")
            XCTAssertNil(branch)
            XCTAssertEqual(gh?.owner, "alice")
            XCTAssertEqual(gh?.repo, "cool-plugin")
        } else {
            XCTFail("Expected git source")
        }

        let githubTree = try PluginSource.parse("https://github.com/alice/cool-plugin/tree/dev/v2")
        if case let .git(url, branch, _) = githubTree.kind {
            XCTAssertEqual(url, "https://github.com/alice/cool-plugin.git")
            XCTAssertEqual(branch, "dev/v2")
        } else {
            XCTFail("Expected git source with branch")
        }

        let shorthand = try PluginSource.parse("alice/cool-plugin")
        if case let .git(url, branch, gh) = shorthand.kind {
            XCTAssertEqual(url, "https://github.com/alice/cool-plugin.git")
            XCTAssertNil(branch)
            XCTAssertEqual(gh?.owner, "alice")
            XCTAssertEqual(gh?.repo, "cool-plugin")
        } else {
            XCTFail("Expected git source from shorthand")
        }

        let cloneCmd = try PluginSource.parse("git clone -b main https://github.com/alice/cool-plugin.git")
        if case let .git(url, branch, _) = cloneCmd.kind {
            XCTAssertEqual(url, "https://github.com/alice/cool-plugin.git")
            XCTAssertEqual(branch, "main")
        } else {
            XCTFail("Expected git source from git clone command")
        }

        let ssh = try PluginSource.parse("git@github.com:alice/cool-plugin.git")
        if case let .git(url, _, _) = ssh.kind {
            XCTAssertEqual(url, "git@github.com:alice/cool-plugin.git")
        } else {
            XCTFail("Expected git source from SSH URL")
        }

        let local = try PluginSource.parse("/tmp/my-plugin")
        if case let .local(url) = local.kind {
            XCTAssertEqual(url.path, "/tmp/my-plugin")
        } else {
            XCTFail("Expected local source")
        }

        let fileURL = try PluginSource.parse("file:///tmp/my-plugin")
        if case let .local(url) = fileURL.kind {
            XCTAssertEqual(url.path, "/tmp/my-plugin")
        } else {
            XCTFail("Expected local source from file URL")
        }

        XCTAssertThrowsError(try PluginSource.parse(""))
        XCTAssertThrowsError(try PluginSource.parse("--upload-pack=evil"))
        XCTAssertThrowsError(try PluginSource.parse("https://github.com/a/b\nrm -rf /"))
        XCTAssertThrowsError(try PluginSource.parse("not a valid url"))
    }

    func testManifestLoadingIconsAndSecurityValidation() throws {
        let dir = rootDir.appendingPathComponent("svg-plugin", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let svg = "<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"24\" height=\"24\" viewBox=\"0 0 24 24\"><circle cx=\"12\" cy=\"12\" r=\"9\" fill=\"#000\"/></svg>"
        try Data(svg.utf8).write(to: dir.appendingPathComponent("icon.svg"))
        let manifest = """
        {
          "id": "custom-svg",
          "name": { "zh": "自定义图标", "en": "Custom Icon" },
          "description": "SVG icon test",
          "version": "1.2.3",
          "author": "Tester",
          "commands": { "run": "echo done" }
        }
        """
        try Data(manifest.utf8).write(to: dir.appendingPathComponent("ghostcook.json"))

        let plugin = try PluginLoader.load(from: dir, dataRoot: dataDir)
        XCTAssertEqual(plugin.id, "custom-svg")
        XCTAssertEqual(plugin.controls.count, 1)
        XCTAssertEqual(plugin.controls[0].control.id, "plugin:custom-svg")
        XCTAssertTrue(plugin.controls[0].control.isAction)
        if case let .file(iconURL, isTemplate) = plugin.icon {
            XCTAssertEqual(iconURL.lastPathComponent, "icon.svg")
            XCTAssertTrue(isTemplate)
            let image = ControlIconRenderer.image(for: plugin.icon)
            XCTAssertNotNil(image)
            XCTAssertEqual(image?.isTemplate, true)
        } else {
            XCTFail("Expected auto-detected SVG file icon")
        }

        // Reject icon path traversal
        let traversalDir = rootDir.appendingPathComponent("bad-icon", isDirectory: true)
        try FileManager.default.createDirectory(at: traversalDir, withIntermediateDirectories: true)
        let badManifest = """
        {
          "id": "bad-icon",
          "name": "Bad",
          "icon": "../svg-plugin/icon.svg",
          "commands": { "run": "echo hi" }
        }
        """
        try Data(badManifest.utf8).write(to: traversalDir.appendingPathComponent("ghostcook.json"))
        XCTAssertThrowsError(try PluginLoader.load(from: traversalDir, dataRoot: dataDir))

        // Reject invalid plugin ID
        let badIDDir = rootDir.appendingPathComponent("bad-id", isDirectory: true)
        try FileManager.default.createDirectory(at: badIDDir, withIntermediateDirectories: true)
        let badIDManifest = """
        {
          "id": "../escape",
          "name": "Bad",
          "commands": { "run": "echo hi" }
        }
        """
        try Data(badIDManifest.utf8).write(to: badIDDir.appendingPathComponent("plugin.json"))
        XCTAssertThrowsError(try PluginLoader.load(from: badIDDir, dataRoot: dataDir))
    }

    func testMultiControlPluginManifestAndIconInheritance() throws {
        let dir = rootDir.appendingPathComponent("suite-plugin", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let manifest = """
        {
          "id": "dev-suite",
          "name": { "zh": "开发工具箱", "en": "Dev Suite" },
          "icon": "hammer.fill",
          "controls": [
            {
              "id": "flush",
              "name": { "zh": "刷新缓存", "en": "Flush Cache" },
              "type": "action",
              "confirm": true,
              "confirmMessage": { "zh": "确认刷新？", "en": "Confirm flush?" },
              "commands": { "run": "echo flushed" }
            },
            {
              "id": "proxy",
              "name": "Proxy",
              "icon": "network",
              "type": "toggle",
              "commands": { "on": "true", "off": "true", "status": "echo on" }
            }
          ]
        }
        """
        try Data(manifest.utf8).write(to: dir.appendingPathComponent("ghostcook.json"))

        let plugin = try PluginLoader.load(from: dir, dataRoot: dataDir)
        XCTAssertEqual(plugin.controls.count, 2)
        XCTAssertEqual(plugin.controls[0].control.id, "plugin:dev-suite:flush")
        XCTAssertEqual(plugin.controls[0].control.icon, .symbol("hammer.fill"))
        XCTAssertTrue(plugin.controls[0].control.isAction)
        XCTAssertTrue(plugin.controls[0].control.needsConfirmation)
        XCTAssertEqual(plugin.controls[0].control.confirmMessageZH, "确认刷新？")

        XCTAssertEqual(plugin.controls[1].control.id, "plugin:dev-suite:proxy")
        XCTAssertEqual(plugin.controls[1].control.icon, .symbol("network"))
        XCTAssertFalse(plugin.controls[1].control.isAction)
        XCTAssertTrue(plugin.controls[1].hasStatusCommand)
    }

    func testStatusAndActionOutputParsing() {
        XCTAssertEqual(
            PluginRunner.parseStatusOutput(CommandOutput(exitCode: 0, stdout: #"{"enabled":true,"title":"Proxy ON"}"#, stderr: "")),
            PluginProbeResult(state: ControlState(enabled: true, available: true, known: true), title: "Proxy ON")
        )
        XCTAssertEqual(
            PluginRunner.parseStatusOutput(CommandOutput(exitCode: 0, stdout: #"{"running":false,"available":false}"#, stderr: "")),
            PluginProbeResult(state: ControlState(enabled: false, available: false, known: true), title: nil)
        )
        XCTAssertTrue(PluginRunner.parseStatusOutput(CommandOutput(exitCode: 0, stdout: "on", stderr: "")).state.enabled)
        XCTAssertFalse(PluginRunner.parseStatusOutput(CommandOutput(exitCode: 0, stdout: "off", stderr: "")).state.enabled)
        XCTAssertTrue(PluginRunner.parseStatusOutput(CommandOutput(exitCode: 0, stdout: "", stderr: "")).state.enabled)
        XCTAssertFalse(PluginRunner.parseStatusOutput(CommandOutput(exitCode: 1, stdout: "", stderr: "")).state.enabled)
        XCTAssertFalse(PluginRunner.parseStatusOutput(CommandOutput(exitCode: 2, stdout: "", stderr: "")).state.known)

        XCTAssertEqual(
            PluginRunner.parseActionOutput(#"{"enabled":true,"message":"Done!","title":"Active"}"#, defaultEnabled: false),
            PluginActionResult(enabled: true, message: "Done!", title: "Active")
        )
        XCTAssertEqual(
            PluginRunner.parseActionOutput("Cache cleared", defaultEnabled: false),
            PluginActionResult(enabled: false, message: "Cache cleared", title: nil)
        )
    }

    func testInstallUpdateUninstallLocalPluginAndAutoVisibility() async throws {
        let sourceDir = rootDir.appendingPathComponent("local-source", isDirectory: true)
        try FileManager.default.createDirectory(at: sourceDir, withIntermediateDirectories: true)
        let manifestV1 = """
        {
          "id": "demo-tool",
          "name": { "zh": "演示插件", "en": "Demo Plugin" },
          "version": "1.0.0",
          "icon": "sparkles",
          "type": "action",
          "commands": { "run": "./run.sh" }
        }
        """
        try Data(manifestV1.utf8).write(to: sourceDir.appendingPathComponent("ghostcook.json"))
        // Intentionally omit +x bit to verify installer enables shebang scripts automatically
        let scriptURL = sourceDir.appendingPathComponent("run.sh")
        try Data("#!/bin/sh\necho \"Ran $GHOSTCOOK_PLUGIN_ID\"\n".utf8).write(to: scriptURL)
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: scriptURL.path)

        let manager = PluginManager(directory: pluginsDir, dataDirectory: dataDir)
        let settings = Settings(defaults: defaults, pluginManager: manager)
        XCTAssertEqual(settings.allControls.count, 31)

        let installed = try await manager.install(from: sourceDir.path)
        XCTAssertEqual(installed.id, "demo-tool")
        XCTAssertEqual(installed.version, "1.0.0")
        XCTAssertTrue(FileManager.default.isExecutableFile(atPath: installed.directory.appendingPathComponent("run.sh").path))

        // Wait a tick for main-thread notification delivery
        await MainActor.run {
            XCTAssertEqual(settings.allControls.count, 32)
            XCTAssertTrue(settings.visible.contains("plugin:demo-tool"))
            XCTAssertTrue(settings.order.contains("plugin:demo-tool"))
        }

        // Duplicate install fails cleanly
        do {
            _ = try await manager.install(from: sourceDir.path)
            XCTFail("Expected duplicate install to fail")
        } catch let error as PluginError {
            XCTAssertEqual(error, .alreadyInstalled("demo-tool"))
        }

        // User hiding plugin stays hidden after reload
        await MainActor.run {
            settings.toggleVisibility("plugin:demo-tool")
            XCTAssertFalse(settings.visible.contains("plugin:demo-tool"))
            manager.reload()
            XCTAssertFalse(settings.visible.contains("plugin:demo-tool"))
        }

        // Update from local source picks up v2.0.0
        let manifestV2 = """
        {
          "id": "demo-tool",
          "name": { "zh": "演示插件二代", "en": "Demo Plugin v2" },
          "version": "2.0.0",
          "icon": "bolt.fill",
          "type": "action",
          "commands": { "run": "./run.sh" }
        }
        """
        try Data(manifestV2.utf8).write(to: sourceDir.appendingPathComponent("ghostcook.json"))
        let updated = try await manager.update(pluginID: "demo-tool")
        XCTAssertEqual(updated.version, "2.0.0")
        XCTAssertEqual(updated.name.en, "Demo Plugin v2")

        // Uninstall removes plugin and cleans up settings
        try manager.uninstall(pluginID: "demo-tool")
        await MainActor.run {
            XCTAssertTrue(manager.plugins.isEmpty)
            XCTAssertEqual(settings.allControls.count, 31)
            XCTAssertFalse(settings.visible.contains("plugin:demo-tool"))
        }
    }

    func testGitPullUpdateForGitInstalledPlugin() async throws {
        // Create bare origin repo and seed commit v1
        let bareRepo = rootDir.appendingPathComponent("origin.git", isDirectory: true)
        let workRepo = rootDir.appendingPathComponent("work", isDirectory: true)
        try FileManager.default.createDirectory(at: bareRepo, withIntermediateDirectories: true)
        _ = try Command.run("/usr/bin/git", ["init", "--bare", bareRepo.path])
        _ = try Command.run("/usr/bin/git", ["clone", bareRepo.path, workRepo.path])
        _ = try Command.run("/usr/bin/git", ["-C", workRepo.path, "config", "user.email", "test@example.com"])
        _ = try Command.run("/usr/bin/git", ["-C", workRepo.path, "config", "user.name", "Test"])

        let v1 = #"{"id":"git-tool","name":"Git Tool","version":"1.0.0","icon":"sparkles","commands":{"run":"echo v1"}}"#
        try Data(v1.utf8).write(to: workRepo.appendingPathComponent("ghostcook.json"))
        _ = try Command.run("/usr/bin/git", ["-C", workRepo.path, "add", "."])
        _ = try Command.run("/usr/bin/git", ["-C", workRepo.path, "commit", "-m", "v1"])
        _ = try Command.run("/usr/bin/git", ["-C", workRepo.path, "push", "origin", "HEAD"])

        // Clone into pluginsDir directly (simulating a remote git-cloned plugin)
        try FileManager.default.createDirectory(at: pluginsDir, withIntermediateDirectories: true)
        let installedDir = pluginsDir.appendingPathComponent("git-tool", isDirectory: true)
        _ = try Command.run("/usr/bin/git", ["clone", bareRepo.path, installedDir.path])

        let manager = PluginManager(directory: pluginsDir, dataDirectory: dataDir)
        XCTAssertEqual(manager.plugin(forID: "git-tool")?.version, "1.0.0")
        XCTAssertEqual(manager.plugin(forID: "git-tool")?.canUpdate, true)

        // Push v2 to bare origin
        let v2 = #"{"id":"git-tool","name":"Git Tool","version":"1.1.0","icon":"sparkles","commands":{"run":"echo v2"}}"#
        try Data(v2.utf8).write(to: workRepo.appendingPathComponent("ghostcook.json"))
        _ = try Command.run("/usr/bin/git", ["-C", workRepo.path, "add", "."])
        _ = try Command.run("/usr/bin/git", ["-C", workRepo.path, "commit", "-m", "v2"])
        _ = try Command.run("/usr/bin/git", ["-C", workRepo.path, "push", "origin", "HEAD"])

        let updated = try await manager.update(pluginID: "git-tool")
        XCTAssertEqual(updated.version, "1.1.0")
    }

    @MainActor func testControlStoreRunsPluginToggleAndActionAndSurfacesErrors() throws {
        try FileManager.default.createDirectory(at: pluginsDir, withIntermediateDirectories: true)

        // Stateful toggle plugin storing flag in GHOSTCOOK_PLUGIN_DATA_DIR
        let toggleDir = pluginsDir.appendingPathComponent("flag-toggle", isDirectory: true)
        try FileManager.default.createDirectory(at: toggleDir, withIntermediateDirectories: true)
        let toggleManifest = """
        {
          "id": "flag-toggle",
          "name": { "zh": "开关插件", "en": "Flag Toggle" },
          "icon": "bolt.fill",
          "type": "toggle",
          "commands": {
            "status": "if [ -f \\"$GHOSTCOOK_PLUGIN_DATA_DIR/on\\" ]; then echo '{\\"enabled\\":true,\\"title\\":\\"Flag Active\\"}'; else echo '{\\"enabled\\":false}'; fi",
            "on": "touch \\"$GHOSTCOOK_PLUGIN_DATA_DIR/on\\"",
            "off": "rm -f \\"$GHOSTCOOK_PLUGIN_DATA_DIR/on\\""
          }
        }
        """
        try Data(toggleManifest.utf8).write(to: toggleDir.appendingPathComponent("ghostcook.json"))

        // Action plugin returning temporary completion message
        let actionDir = pluginsDir.appendingPathComponent("ping-action", isDirectory: true)
        try FileManager.default.createDirectory(at: actionDir, withIntermediateDirectories: true)
        let actionManifest = """
        {
          "id": "ping-action",
          "name": { "zh": "测试动作", "en": "Ping Action" },
          "icon": "paperplane",
          "type": "action",
          "commands": {
            "run": "echo 'Pong!'"
          }
        }
        """
        try Data(actionManifest.utf8).write(to: actionDir.appendingPathComponent("ghostcook.json"))

        // Failing plugin
        let failDir = pluginsDir.appendingPathComponent("fail-action", isDirectory: true)
        try FileManager.default.createDirectory(at: failDir, withIntermediateDirectories: true)
        let failManifest = """
        {
          "id": "fail-action",
          "name": "Fail Action",
          "icon": "xmark.circle",
          "type": "action",
          "commands": { "run": "echo 'boom' >&2; exit 42" }
        }
        """
        try Data(failManifest.utf8).write(to: failDir.appendingPathComponent("ghostcook.json"))

        let manager = PluginManager(directory: pluginsDir, dataDirectory: dataDir)
        let settings = Settings(defaults: defaults, pluginManager: manager)
        settings.visible = ["plugin:flag-toggle", "plugin:ping-action", "plugin:fail-action"]

        let store = ControlStore(settings: settings)
        let controller = ControlsViewController(store: store)
        let view = controller.view

        // Initial slow probe
        let probed = XCTNSNotificationExpectation(name: .controlsChanged, object: store)
        probed.handler = { _ in store.state("plugin:flag-toggle").known && !store.state("plugin:flag-toggle").enabled }
        store.refreshSlow()
        wait(for: [probed], timeout: 5)

        // Toggle ON
        let toggleControl = try XCTUnwrap(settings.allControls.first { $0.id == "plugin:flag-toggle" })
        let turnedOn = XCTNSNotificationExpectation(name: .controlsChanged, object: store)
        turnedOn.handler = { _ in store.state("plugin:flag-toggle").enabled && !store.state("plugin:flag-toggle").busy }
        store.perform(toggleControl, enabled: true)
        wait(for: [turnedOn], timeout: 5)

        // Probe again verifies persisted state and dynamic title
        let probedOn = XCTNSNotificationExpectation(name: .controlsChanged, object: store)
        probedOn.handler = { _ in store.pluginTitle("plugin:flag-toggle") == "Flag Active" }
        store.refreshSlow()
        wait(for: [probedOn], timeout: 5)
        XCTAssertTrue(descendants(view).compactMap { $0 as? NSTextField }.contains { $0.stringValue == "Flag Active" })

        // Action plugin sets completedAt and displays stdout message
        let actionControl = try XCTUnwrap(settings.allControls.first { $0.id == "plugin:ping-action" })
        let actionDone = XCTNSNotificationExpectation(name: .controlsChanged, object: store)
        actionDone.handler = { _ in store.state("plugin:ping-action").completedAt != nil && !store.state("plugin:ping-action").busy }
        store.perform(actionControl)
        wait(for: [actionDone], timeout: 5)
        XCTAssertTrue(descendants(view).compactMap { $0 as? NSTextField }.contains { $0.stringValue == "Pong!" })

        // Failing plugin invokes onError
        let failControl = try XCTUnwrap(settings.allControls.first { $0.id == "plugin:fail-action" })
        let failed = XCTestExpectation(description: "plugin error reported")
        store.onError = { control, error in
            XCTAssertEqual(control.id, "plugin:fail-action")
            XCTAssertTrue(error.localizedDescription.contains("boom"))
            failed.fulfill()
        }
        store.perform(failControl)
        wait(for: [failed], timeout: 5)
    }

    @MainActor func testPreferencesIncludesPluginsPaneAndStarterPluginCreation() throws {
        let manager = PluginManager(directory: pluginsDir, dataDirectory: dataDir)
        let settings = Settings(defaults: defaults, pluginManager: manager)
        let controller = PreferencesController(settings: settings)
        defer { controller.window?.close() }

        controller.selectPane(2)
        XCTAssertEqual(controller.selectedPane, 2)

        let starter = try manager.createStarterPlugin()
        XCTAssertEqual(starter.id, "hello-plugin")
        XCTAssertEqual(manager.plugins.count, 1)

        // Broken plugin detection
        let brokenDir = pluginsDir.appendingPathComponent("broken-dir", isDirectory: true)
        try FileManager.default.createDirectory(at: brokenDir, withIntermediateDirectories: true)
        manager.reload()
        XCTAssertEqual(manager.brokenPlugins.count, 1)
        XCTAssertEqual(manager.brokenPlugins[0].id, "broken-dir")

        try manager.removeBroken(directory: brokenDir)
        XCTAssertTrue(manager.brokenPlugins.isEmpty)
    }

    private func descendants(_ view: NSView) -> [NSView] { view.subviews.flatMap { [$0] + descendants($0) } }
}
