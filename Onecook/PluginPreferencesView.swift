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
            feedbackMessage = text("已安装“\(installed.name.zh)”", "Installed “\(installed.name.en)”")
        } catch let error as PluginError {
            feedbackIsError = true
            feedbackMessage = error.localizedMessage(english: english)
        } catch {
            feedbackIsError = true
            feedbackMessage = error.localizedDescription
        }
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
            feedbackMessage = text("已更新“\(updated.name.zh)”", "Updated “\(updated.name.en)”")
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
        alert.messageText = text("卸载“\(name)”？", "Uninstall “\(name)”?")
        alert.informativeText = text("将移除此插件及其本地数据。", "This removes the plugin and its local data.")
        alert.addButton(withTitle: text("卸载", "Uninstall"))
        alert.addButton(withTitle: text("取消", "Cancel"))
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        do {
            try manager.uninstall(pluginID: plugin.id)
            feedbackMessage = nil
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
            feedbackMessage = nil
        } catch {
            feedbackIsError = true
            feedbackMessage = error.localizedDescription
        }
    }
}

struct PluginsPreferencesView: View {
    @ObservedObject var model: PluginsPreferencesModel
    let english: Bool

    private func text(_ zh: String, _ en: String) -> String { english ? en : zh }

    var body: some View {
        Form {
            Section {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 8) {
                        TextField(
                            "",
                            text: $model.sourceInput,
                            prompt: Text(text("粘贴插件仓库链接", "Paste plugin repository URL"))
                        )
                        .labelsHidden()
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 14))
                        .frame(maxWidth: .infinity)
                        .disabled(model.installing)
                        .onSubmit {
                            Task { await model.installFromInput() }
                        }

                        if model.installing {
                            ProgressView().controlSize(.small)
                        } else {
                            Button(text("安装", "Install")) {
                                Task { await model.installFromInput() }
                            }
                            .disabled(model.sourceInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        }
                    }

                    if let feedback = model.feedbackMessage {
                        Text(feedback)
                            .font(.system(size: 14))
                            .foregroundStyle(model.feedbackIsError ? Color.red : Color.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            } header: {
                Text(text("安装插件", "Install Plugin"))
                    .font(.system(size: 14, weight: .semibold))
            }

            Section {
                if model.plugins.isEmpty {
                    Text(text("暂无插件", "No plugins installed"))
                        .font(.system(size: 14))
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(model.plugins) { plugin in
                        PluginRowView(
                            plugin: plugin,
                            english: english,
                            updating: model.updatingPluginID == plugin.id,
                            anyUpdating: model.updatingPluginID != nil,
                            onUpdate: { Task { await model.update(plugin) } },
                            onUninstall: { model.uninstallWithConfirmation(plugin) }
                        )
                    }
                }
            } header: {
                Text(text("已安装", "Installed"))
                    .font(.system(size: 14, weight: .semibold))
            }

            if !model.brokenPlugins.isEmpty {
                Section {
                    ForEach(model.brokenPlugins) { broken in
                        HStack(spacing: 12) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(broken.id)
                                    .font(.system(size: 14, weight: .medium))
                                Text(broken.reason)
                                    .font(.system(size: 14))
                                    .foregroundStyle(.secondary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            Spacer(minLength: 8)
                            Button(text("移除", "Remove"), role: .destructive) {
                                model.removeBroken(broken)
                            }
                        }
                    }
                } header: {
                    Text(text("无法加载", "Invalid"))
                        .font(.system(size: 14, weight: .semibold))
                }
            }
        }
        .formStyle(.grouped)
        .font(.system(size: 14))
    }
}

private struct PluginRowView: View {
    let plugin: InstalledPlugin
    let english: Bool
    let updating: Bool
    let anyUpdating: Bool
    let onUpdate: () -> Void
    let onUninstall: () -> Void

    private func text(_ zh: String, _ en: String) -> String { english ? en : zh }

    var body: some View {
        HStack(spacing: 12) {
            PluginIconView(icon: plugin.icon)

            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(plugin.name.text(english: english))
                    .font(.system(size: 14))
                    .lineLimit(1)
                if let version = plugin.version, !version.isEmpty {
                    Text(version.hasPrefix("v") ? version : "v\(version)")
                        .font(.system(size: 14))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }

            Spacer(minLength: 8)

            if updating {
                ProgressView().controlSize(.small)
            } else if plugin.canUpdate {
                Button(text("更新", "Update"), action: onUpdate)
                    .disabled(anyUpdating)
            }

            Button(text("卸载", "Uninstall"), role: .destructive, action: onUninstall)
                .disabled(updating)
        }
    }
}

private struct PluginIconView: View {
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
        .accessibilityHidden(true)
    }
}
