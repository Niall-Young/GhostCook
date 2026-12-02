import AppKit
import SwiftUI

@MainActor
final class PluginsPreferencesModel: ObservableObject {
    let settings: Settings
    let manager: PluginManager?

    @Published var sourceInput = ""
    @Published var installing = false
    @Published var updatingPluginID: String?
    @Published var feedbackMessage: String?
    @Published var feedbackIsError = false
    @Published var copiedSpec = false
    @Published var plugins: [InstalledPlugin] = []
    @Published var brokenPlugins: [BrokenPlugin] = []
    @Published private var revision = 0

    private var pluginsObserver: NSObjectProtocol?
    private var settingsObserver: NSObjectProtocol?

    init(settings: Settings) {
        self.settings = settings
        self.manager = settings.pluginManager
        syncFromManager()
        if let manager {
            pluginsObserver = NotificationCenter.default.addObserver(forName: .pluginsChanged, object: manager, queue: .main) { [weak self] _ in
                Task { @MainActor in self?.syncFromManager() }
            }
        }
        settingsObserver = NotificationCenter.default.addObserver(forName: .settingsChanged, object: settings, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.revision &+= 1 }
        }
    }

    deinit {
        if let pluginsObserver { NotificationCenter.default.removeObserver(pluginsObserver) }
        if let settingsObserver { NotificationCenter.default.removeObserver(settingsObserver) }
    }

    var english: Bool { settings.english }
    func text(_ zh: String, _ en: String) -> String { settings.text(zh, en) }

    func syncFromManager() {
        plugins = manager?.plugins ?? []
        brokenPlugins = manager?.brokenPlugins ?? []
        revision &+= 1
    }

    func isVisible(_ plugin: InstalledPlugin) -> Bool {
        settings.isPluginVisible(plugin)
    }

    func setVisible(_ plugin: InstalledPlugin, _ visible: Bool) {
        settings.setPluginVisible(plugin, visible: visible)
        revision &+= 1
    }

    func installFromInput() async {
        let trimmed = sourceInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let manager, !installing else { return }
        installing = true
        feedbackMessage = nil
        feedbackIsError = false
        defer { installing = false }
        do {
            let installed = try await manager.install(from: trimmed)
            sourceInput = ""
            feedbackIsError = false
            feedbackMessage = text(
                "已安装插件“\(installed.name.zh)”，并已添加到控制面板。",
                "Installed “\(installed.name.en)” and added it to the control panel."
            )
        } catch let error as PluginError {
            feedbackIsError = true
            feedbackMessage = error.localizedMessage(english: english)
        } catch {
            feedbackIsError = true
            feedbackMessage = error.localizedDescription
        }
    }

    func installFromFolderPanel() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.prompt = text("安装", "Install")
        panel.message = text("选择包含 ghostcook.json 或 plugin.json 的插件目录", "Choose a plugin folder containing ghostcook.json or plugin.json")
        guard panel.runModal() == .OK, let url = panel.url else { return }
        sourceInput = url.path
        Task { await installFromInput() }
    }

    func update(_ plugin: InstalledPlugin) async {
        guard let manager, updatingPluginID == nil else { return }
        updatingPluginID = plugin.id
        feedbackMessage = nil
        feedbackIsError = false
        defer { updatingPluginID = nil }
        do {
            let updated = try await manager.update(pluginID: plugin.id)
            feedbackIsError = false
            feedbackMessage = text(
                "已更新插件“\(updated.name.zh)”。",
                "Updated “\(updated.name.en)”."
            )
        } catch let error as PluginError {
            feedbackIsError = true
            feedbackMessage = error.localizedMessage(english: english)
        } catch {
            feedbackIsError = true
            feedbackMessage = error.localizedDescription
        }
    }

    func uninstallWithConfirmation(_ plugin: InstalledPlugin) {
        guard let manager else { return }
        let alert = NSAlert()
        alert.alertStyle = .warning
        let name = plugin.name.text(english: english)
        alert.messageText = text("卸载插件“\(name)”？", "Uninstall “\(name)”?")
        alert.informativeText = text(
            "将从 GhostCook 插件目录中移除此插件及其数据。",
            "This removes the plugin and its data from GhostCook’s plugins directory."
        )
        alert.addButton(withTitle: text("卸载", "Uninstall"))
        alert.addButton(withTitle: text("取消", "Cancel"))
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        do {
            try manager.uninstall(pluginID: plugin.id)
            feedbackIsError = false
            feedbackMessage = text("已卸载插件“\(name)”。", "Uninstalled “\(name)”.")
        } catch let error as PluginError {
            feedbackIsError = true
            feedbackMessage = error.localizedMessage(english: english)
        } catch {
            feedbackIsError = true
            feedbackMessage = error.localizedDescription
        }
    }

    func removeBroken(_ broken: BrokenPlugin) {
        guard let manager else { return }
        do {
            try manager.removeBroken(directory: broken.directory)
            feedbackIsError = false
            feedbackMessage = text("已移除“\(broken.id)”。", "Removed “\(broken.id)”.")
        } catch {
            feedbackIsError = true
            feedbackMessage = error.localizedDescription
        }
    }

    func reload() {
        manager?.reload()
        feedbackIsError = false
        feedbackMessage = text("已重新扫描插件目录。", "Reloaded plugins directory.")
    }

    func openPluginsFolder() {
        guard let manager else { return }
        try? manager.ensureDirectoryExists()
        NSWorkspace.shared.open(manager.directory)
    }

    func reveal(_ url: URL) {
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    func createStarterPlugin() {
        guard let manager else { return }
        do {
            let created = try manager.createStarterPlugin()
            NSWorkspace.shared.activateFileViewerSelecting([created.directory])
            feedbackIsError = false
            feedbackMessage = text(
                "已创建示例插件“\(created.id)”，并已在访达中显示。",
                "Created starter plugin “\(created.id)” and revealed it in Finder."
            )
        } catch let error as PluginError {
            feedbackIsError = true
            feedbackMessage = error.localizedMessage(english: english)
        } catch {
            feedbackIsError = true
            feedbackMessage = error.localizedDescription
        }
    }

    func copySpec() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(PluginManager.exampleSpecMarkdown, forType: .string)
        copiedSpec = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in
            self?.copiedSpec = false
        }
    }
}

struct PluginsPreferencesView: View {
    @ObservedObject var model: PluginsPreferencesModel
    let english: Bool
    @State private var showExample = false

    private func text(_ zh: String, _ en: String) -> String { english ? en : zh }

    var body: some View {
        Form {
            Section {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 8) {
                        TextField(
                            text("粘贴插件仓库链接、owner/repo 或本地路径", "Paste repo URL, owner/repo, or local path"),
                            text: $model.sourceInput
                        )
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 14))
                        .disabled(model.installing)
                        .onSubmit {
                            Task { await model.installFromInput() }
                        }

                        Button(text("安装", "Install")) {
                            Task { await model.installFromInput() }
                        }
                        .buttonStyle(.borderedProminent)
                        .disabled(model.installing || model.sourceInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

                        if model.installing {
                            ProgressView().controlSize(.small)
                        }
                    }

                    HStack(spacing: 10) {
                        Button(text("从文件夹安装…", "Install Folder…")) {
                            model.installFromFolderPanel()
                        }
                        .disabled(model.installing)

                        Button(text("打开插件目录", "Open Folder")) {
                            model.openPluginsFolder()
                        }

                        Button(text("重新加载", "Reload")) {
                            model.reload()
                        }
                        .disabled(model.installing)
                    }

                    if let feedback = model.feedbackMessage {
                        Text(feedback)
                            .font(.system(size: 14))
                            .foregroundStyle(model.feedbackIsError ? Color.red : Color.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    Text(text(
                        "支持 Git 仓库链接、GitHub owner/repo 或本地目录；也可直接把插件仓库放入插件目录。仅安装你信任来源的插件。",
                        "Supports Git URLs, GitHub owner/repo, or local folders. You can also place plugin repositories directly in the plugins folder. Only install plugins you trust."
                    ))
                    .font(.system(size: 14))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.vertical, 4)
            } header: {
                Text(text("安装插件", "Install Plugin"))
                    .font(.system(size: 14, weight: .semibold))
            }

            Section {
                if model.plugins.isEmpty {
                    Text(text(
                        "尚未安装插件。粘贴插件仓库链接即可安装，或先创建一个示例插件。",
                        "No plugins installed yet. Paste a plugin repository URL above or create a starter plugin."
                    ))
                    .font(.system(size: 14))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.vertical, 4)
                } else {
                    ForEach(model.plugins) { plugin in
                        PluginRowView(
                            plugin: plugin,
                            english: english,
                            visible: Binding(
                                get: { model.isVisible(plugin) },
                                set: { model.setVisible(plugin, $0) }
                            ),
                            updating: model.updatingPluginID == plugin.id,
                            anyUpdating: model.updatingPluginID != nil,
                            onUpdate: { Task { await model.update(plugin) } },
                            onReveal: { model.reveal(plugin.directory) },
                            onUninstall: { model.uninstallWithConfirmation(plugin) }
                        )
                    }
                }
            } header: {
                let title = model.plugins.isEmpty
                    ? text("已安装插件", "Installed Plugins")
                    : text("已安装插件（\(model.plugins.count)）", "Installed Plugins (\(model.plugins.count))")
                Text(title).font(.system(size: 14, weight: .semibold))
            }

            if !model.brokenPlugins.isEmpty {
                Section {
                    ForEach(model.brokenPlugins) { broken in
                        VStack(alignment: .leading, spacing: 8) {
                            Text(broken.id)
                                .font(.system(size: 14, weight: .semibold))
                            Text(broken.reason)
                                .font(.system(size: 14))
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                            HStack(spacing: 10) {
                                Button(text("在访达中显示", "Reveal in Finder")) {
                                    model.reveal(broken.directory)
                                }
                                Button(text("移除", "Remove"), role: .destructive) {
                                    model.removeBroken(broken)
                                }
                            }
                        }
                        .padding(.vertical, 4)
                    }
                } header: {
                    Text(text("无法加载的插件", "Invalid Plugins"))
                        .font(.system(size: 14, weight: .semibold))
                }
            }

            Section {
                VStack(alignment: .leading, spacing: 10) {
                    Text(text(
                        "在插件仓库根目录放置 ghostcook.json，配置名称、图标（SF Symbol 或本地 SVG / PNG / PDF）和命令脚本即可扩展自己的能力。",
                        "Add a ghostcook.json file at your repository root with a name, an icon (SF Symbol or local SVG/PNG/PDF), and shell commands."
                    ))
                    .font(.system(size: 14))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                    HStack(spacing: 10) {
                        Button(text("创建示例插件", "Create Starter Plugin")) {
                            model.createStarterPlugin()
                        }
                        Button(model.copiedSpec ? text("已复制插件规范", "Spec Copied") : text("复制插件规范", "Copy Plugin Spec")) {
                            model.copySpec()
                        }
                    }

                    DisclosureGroup(isExpanded: $showExample) {
                        Text(Self.exampleManifestSnippet)
                            .font(.system(size: 14, design: .monospaced))
                            .textSelection(.enabled)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(10)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 8))
                            .padding(.top, 6)
                    } label: {
                        Text(text("查看 ghostcook.json 示例", "View ghostcook.json Example"))
                            .font(.system(size: 14))
                    }
                }
                .padding(.vertical, 4)
            } header: {
                Text(text("开发插件", "Build a Plugin"))
                    .font(.system(size: 14, weight: .semibold))
            }
        }
        .formStyle(.grouped)
        .font(.system(size: 14))
    }

    private static let exampleManifestSnippet = """
    {
      "id": "my-plugin",
      "name": { "zh": "我的能力", "en": "My Plugin" },
      "icon": "sparkles",
      "type": "toggle",
      "commands": {
        "status": "./status.sh",
        "on": "./on.sh",
        "off": "./off.sh"
      }
    }
    """
}

private struct PluginRowView: View {
    let plugin: InstalledPlugin
    let english: Bool
    @Binding var visible: Bool
    let updating: Bool
    let anyUpdating: Bool
    let onUpdate: () -> Void
    let onReveal: () -> Void
    let onUninstall: () -> Void

    private func text(_ zh: String, _ en: String) -> String { english ? en : zh }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .center, spacing: 12) {
                PluginIconThumbnail(icon: plugin.icon)

                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 8) {
                        Text(plugin.name.text(english: english))
                            .font(.system(size: 14, weight: .semibold))
                            .fixedSize(horizontal: false, vertical: true)
                        if let version = plugin.version, !version.isEmpty {
                            Text(version.hasPrefix("v") ? version : "v\(version)")
                                .font(.system(size: 14))
                                .foregroundStyle(.secondary)
                        }
                    }

                    let detail = plugin.description.text(english: english)
                    if !detail.isEmpty {
                        Text(detail)
                            .font(.system(size: 14))
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    let metadata = metadataLine
                    if !metadata.isEmpty {
                        Text(metadata)
                            .font(.system(size: 14))
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }

                Spacer(minLength: 8)

                Toggle("", isOn: $visible)
                    .toggleStyle(.switch)
                    .labelsHidden()
                    .accessibilityLabel(plugin.name.text(english: english))
            }

            HStack(spacing: 10) {
                if plugin.canUpdate {
                    Button(text("更新", "Update"), action: onUpdate)
                        .disabled(anyUpdating)
                    if updating {
                        ProgressView().controlSize(.small)
                    }
                }

                Button(text("在访达中显示", "Reveal in Finder"), action: onReveal)

                Spacer()

                Button(text("卸载", "Uninstall"), role: .destructive, action: onUninstall)
                    .disabled(updating)
            }
        }
        .padding(.vertical, 4)
    }

    private var metadataLine: String {
        var parts: [String] = []
        if plugin.controls.count > 1 {
            parts.append(text("\(plugin.controls.count) 个控制项", "\(plugin.controls.count) controls"))
        }
        if let author = plugin.author, !author.isEmpty {
            parts.append(author)
        }
        if let source = plugin.source, !source.isEmpty {
            parts.append(shortSource(source))
        }
        return parts.joined(separator: " · ")
    }

    private func shortSource(_ raw: String) -> String {
        if let parsed = try? PluginSource.parse(raw) {
            return parsed.displayText
        }
        return raw
    }
}

private struct PluginIconThumbnail: View {
    let icon: ControlIcon

    var body: some View {
        let nsImage = ControlIconRenderer.image(for: icon)
            ?? NSImage(systemSymbolName: ControlIconRenderer.fallbackSymbol, accessibilityDescription: nil)
            ?? NSImage()
        Group {
            if icon.isTemplate {
                Image(nsImage: nsImage)
                    .renderingMode(.template)
                    .resizable()
                    .scaledToFit()
                    .foregroundStyle(.secondary)
            } else {
                Image(nsImage: nsImage)
                    .renderingMode(.original)
                    .resizable()
                    .scaledToFit()
            }
        }
        .frame(width: 20, height: 20)
        .frame(width: 32, height: 32)
        .background(Color.secondary.opacity(0.12), in: RoundedRectangle(cornerRadius: 8))
        .accessibilityHidden(true)
    }
}
