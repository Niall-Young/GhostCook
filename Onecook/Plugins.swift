import AppKit
import Foundation

enum ControlIcon: Equatable {
    case symbol(String)
    case file(URL, isTemplate: Bool)

    var isTemplate: Bool {
        switch self {
        case .symbol: return true
        case let .file(_, isTemplate): return isTemplate
        }
    }
}

enum ControlIconRenderer {
    static let fallbackSymbol = "puzzlepiece.extension"
    private struct CacheKey: Hashable {
        let path: String
        let modified: TimeInterval
        let isTemplate: Bool
    }
    private static let lock = NSLock()
    private static var cache: [CacheKey: NSImage] = [:]

    static func invalidateCache() {
        lock.lock()
        cache.removeAll()
        lock.unlock()
    }

    static func image(for icon: ControlIcon, completed: Bool = false) -> NSImage? {
        if completed {
            return NSImage(systemSymbolName: "checkmark.circle", accessibilityDescription: nil)
        }
        switch icon {
        case let .symbol(name):
            return NSImage(systemSymbolName: name, accessibilityDescription: nil)
                ?? NSImage(systemSymbolName: fallbackSymbol, accessibilityDescription: nil)
        case let .file(url, isTemplate):
            let modified = (try? FileManager.default.attributesOfItem(atPath: url.path)[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
            let key = CacheKey(path: url.path, modified: modified, isTemplate: isTemplate)
            lock.lock()
            if let cached = cache[key] {
                lock.unlock()
                return cached
            }
            lock.unlock()
            if let data = try? Data(contentsOf: url), let loaded = NSImage(data: data), loaded.isValid, loaded.size.width > 0, loaded.size.height > 0 {
                loaded.isTemplate = isTemplate
                lock.lock()
                cache[key] = loaded
                lock.unlock()
                return loaded
            }
            return NSImage(systemSymbolName: fallbackSymbol, accessibilityDescription: nil)
        }
    }
}

struct LocalizedText: Codable, Equatable {
    let zh: String
    let en: String

    init(_ value: String) {
        self.zh = value
        self.en = value
    }

    init(zh: String, en: String) {
        self.zh = zh
        self.en = en
    }

    init(from decoder: Decoder) throws {
        if let single = try? decoder.singleValueContainer(), let text = try? single.decode(String.self) {
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            self.zh = trimmed
            self.en = trimmed
            return
        }
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let rawZH = try container.decodeIfPresent(String.self, forKey: .zh)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let rawEN = try container.decodeIfPresent(String.self, forKey: .en)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let zhValue = (rawZH?.isEmpty == false ? rawZH : rawEN) ?? ""
        let enValue = (rawEN?.isEmpty == false ? rawEN : rawZH) ?? ""
        guard !zhValue.isEmpty || !enValue.isEmpty else {
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "Localized text cannot be empty"))
        }
        self.zh = zhValue
        self.en = enValue
    }

    func encode(to encoder: Encoder) throws {
        if zh == en {
            var container = encoder.singleValueContainer()
            try container.encode(zh)
        } else {
            var container = encoder.container(keyedBy: CodingKeys.self)
            try container.encode(zh, forKey: .zh)
            try container.encode(en, forKey: .en)
        }
    }

    func text(english: Bool) -> String { english ? en : zh }
    var isEmpty: Bool { zh.isEmpty && en.isEmpty }

    private enum CodingKeys: String, CodingKey {
        case zh, en
    }
}

enum PluginCommand: Codable, Equatable {
    case shell(String)
    case argv([String])

    init(from decoder: Decoder) throws {
        let single = try decoder.singleValueContainer()
        if let line = try? single.decode(String.self) {
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else {
                throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "Command string cannot be empty"))
            }
            self = .shell(trimmed)
            return
        }
        if let parts = try? single.decode([String].self) {
            guard let first = parts.first, !first.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "Command array cannot be empty"))
            }
            self = .argv(parts)
            return
        }
        throw DecodingError.typeMismatch(PluginCommand.self, .init(codingPath: decoder.codingPath, debugDescription: "Command must be a string or an array of strings"))
    }

    func encode(to encoder: Encoder) throws {
        var single = encoder.singleValueContainer()
        switch self {
        case let .shell(line): try single.encode(line)
        case let .argv(parts): try single.encode(parts)
        }
    }
}

struct PluginCommands: Codable, Equatable {
    let run: PluginCommand?
    let on: PluginCommand?
    let off: PluginCommand?
    let toggle: PluginCommand?
    let status: PluginCommand?

    var allCommands: [PluginCommand] {
        [run, on, off, toggle, status].compactMap { $0 }
    }
}

enum PluginControlKind: String, Codable, Equatable {
    case action
    case toggle
}

struct PluginControlManifest: Codable, Equatable {
    let id: String
    let name: LocalizedText
    let description: LocalizedText?
    let icon: String?
    let iconTemplate: Bool?
    let type: String?
    let confirm: Bool?
    let confirmMessage: LocalizedText?
    let completedMessage: LocalizedText?
    let timeout: Double?
    let commands: PluginCommands
}

struct PluginManifest: Codable, Equatable {
    let id: String?
    let name: LocalizedText
    let description: LocalizedText?
    let version: String?
    let author: String?
    let homepage: String?
    let icon: String?
    let iconTemplate: Bool?
    let type: String?
    let confirm: Bool?
    let confirmMessage: LocalizedText?
    let completedMessage: LocalizedText?
    let timeout: Double?
    let commands: PluginCommands?
    let controls: [PluginControlManifest]?
}

enum PluginInstallMethod: String, Codable, Equatable {
    case git
    case archive
    case local
    case manual
}

struct PluginRegistryEntry: Codable, Equatable {
    let source: String
    let branch: String?
    let method: PluginInstallMethod
    let installedAt: Date
    let updatedAt: Date
}

struct InstalledPluginControl: Equatable {
    let control: Control
    let pluginID: String
    let pluginDirectory: URL
    let dataDirectory: URL
    let kind: PluginControlKind
    let commands: PluginCommands
    let timeout: TimeInterval

    var hasStatusCommand: Bool { commands.status != nil }
}

struct InstalledPlugin: Identifiable, Equatable {
    let id: String
    let name: LocalizedText
    let description: LocalizedText
    let version: String?
    let author: String?
    let homepage: String?
    let icon: ControlIcon
    let directory: URL
    let source: String?
    let branch: String?
    let installMethod: PluginInstallMethod
    let controls: [InstalledPluginControl]

    var canUpdate: Bool {
        if FileManager.default.fileExists(atPath: directory.appendingPathComponent(".git").path) {
            return true
        }
        return source != nil && installMethod != .manual
    }
}

struct BrokenPlugin: Identifiable, Equatable {
    let id: String
    let directory: URL
    let reason: String
}

enum PluginError: LocalizedError, Equatable {
    case invalidSource(zh: String, en: String)
    case manifestMissing
    case invalidManifest(zh: String, en: String)
    case alreadyInstalled(String)
    case pluginNotFound(String)
    case installFailed(zh: String, en: String, detail: String?)
    case updateFailed(zh: String, en: String, detail: String?)
    case executionFailed(zh: String, en: String, detail: String?)

    func localizedMessage(english: Bool) -> String {
        switch self {
        case let .invalidSource(zh, en):
            return english ? en : zh
        case .manifestMissing:
            return english
                ? "No ghostcook.json or plugin.json manifest was found in the repository root."
                : "插件仓库根目录未找到 ghostcook.json 或 plugin.json 清单文件。"
        case let .invalidManifest(zh, en):
            return english ? en : zh
        case let .alreadyInstalled(id):
            return english
                ? "Plugin “\(id)” is already installed. Update or uninstall it first."
                : "插件“\(id)”已安装，请先更新或卸载。"
        case let .pluginNotFound(id):
            return english
                ? "Plugin “\(id)” was not found."
                : "未找到插件“\(id)”。"
        case let .installFailed(zh, en, detail),
             let .updateFailed(zh, en, detail),
             let .executionFailed(zh, en, detail):
            let base = english ? en : zh
            if let detail, !detail.isEmpty { return "\(base)\n\n\(detail)" }
            return base
        }
    }

    var errorDescription: String? {
        switch self {
        case let .invalidSource(zh, en): return "\(zh) / \(en)"
        case .manifestMissing: return "未找到 ghostcook.json 或 plugin.json / Manifest missing"
        case let .invalidManifest(zh, en): return "\(zh) / \(en)"
        case let .alreadyInstalled(id): return "插件“\(id)”已安装 / Plugin “\(id)” is already installed"
        case let .pluginNotFound(id): return "未找到插件“\(id)” / Plugin “\(id)” not found"
        case let .installFailed(zh, en, detail),
             let .updateFailed(zh, en, detail),
             let .executionFailed(zh, en, detail):
            if let detail, !detail.isEmpty { return "\(zh) / \(en) (\(detail))" }
            return "\(zh) / \(en)"
        }
    }
}

struct PluginSource: Equatable {
    enum Kind: Equatable {
        case git(url: String, branch: String?, githubOwnerRepo: (owner: String, repo: String)?)
        case local(URL)

        static func == (lhs: Kind, rhs: Kind) -> Bool {
            switch (lhs, rhs) {
            case let (.git(lu, lb, lg), .git(ru, rb, rg)):
                return lu == ru && lb == rb && lg?.owner == rg?.owner && lg?.repo == rg?.repo
            case let (.local(l), .local(r)):
                return l == r
            default:
                return false
            }
        }
    }

    let original: String
    let displayText: String
    let kind: Kind

    static func parse(_ raw: String) throws -> PluginSource {
        var input = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !input.isEmpty else {
            throw PluginError.invalidSource(zh: "请输入插件仓库链接或本地路径。", en: "Enter a plugin repository URL or local path.")
        }
        guard !input.contains("\n"), !input.contains("\r"), !input.contains("\0") else {
            throw PluginError.invalidSource(zh: "仓库地址格式无效。", en: "Invalid repository address.")
        }
        // Strip surrounding quotes if pasted from a command or docs.
        if (input.hasPrefix("\"") && input.hasSuffix("\"")) || (input.hasPrefix("'") && input.hasSuffix("'")) {
            input = String(input.dropFirst().dropLast()).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        var extractedBranch: String?
        if input.lowercased().hasPrefix("git clone ") {
            let tokens = input.dropFirst("git clone ".count)
                .split(whereSeparator: \.isWhitespace)
                .map(String.init)
            var index = 0
            var foundURL: String?
            while index < tokens.count {
                let token = tokens[index]
                if (token == "-b" || token == "--branch"), index + 1 < tokens.count {
                    extractedBranch = tokens[index + 1]
                    index += 2
                } else if token.hasPrefix("-") {
                    index += 1
                } else {
                    foundURL = token
                    break
                }
            }
            guard let foundURL else {
                throw PluginError.invalidSource(zh: "无法从 git clone 命令中识别仓库地址。", en: "Could not find a repository URL in the git clone command.")
            }
            input = foundURL
        }
        guard !input.hasPrefix("-") else {
            throw PluginError.invalidSource(zh: "仓库地址不能以“-”开头。", en: "Repository URL cannot start with '-'.")
        }

        // Local file URL or path
        if input.hasPrefix("file://") {
            guard let url = URL(string: input), url.isFileURL else {
                throw PluginError.invalidSource(zh: "无效的本地文件链接。", en: "Invalid local file URL.")
            }
            let normalized = url.standardizedFileURL
            return PluginSource(original: raw, displayText: normalized.path, kind: .local(normalized))
        }
        if input.hasPrefix("/") || input.hasPrefix("~/") || input == "~" {
            let expanded = NSString(string: input).expandingTildeInPath
            let url = URL(fileURLWithPath: expanded).standardizedFileURL
            return PluginSource(original: raw, displayText: url.path, kind: .local(url))
        }

        // GitHub shorthand: owner/repo
        if !input.contains("://"), !input.contains("@"), !input.contains(" "),
           input.range(of: #"^[A-Za-z0-9][A-Za-z0-9._-]*/[A-Za-z0-9][A-Za-z0-9._-]*$"#, options: .regularExpression) != nil {
            let parts = input.split(separator: "/").map(String.init)
            let owner = parts[0]
            var repo = parts[1]
            if repo.hasSuffix(".git") { repo = String(repo.dropLast(4)) }
            guard !repo.isEmpty, owner != ".", owner != "..", repo != ".", repo != ".." else {
                throw PluginError.invalidSource(zh: "无效的 GitHub 仓库简称。", en: "Invalid GitHub owner/repo shorthand.")
            }
            let cloneURL = "https://github.com/\(owner)/\(repo).git"
            return PluginSource(original: raw, displayText: "\(owner)/\(repo)", kind: .git(url: cloneURL, branch: extractedBranch, githubOwnerRepo: (owner, repo)))
        }

        // SCP-style SSH URL: git@host:owner/repo.git
        if input.range(of: #"^[A-Za-z0-9._-]+@[A-Za-z0-9._-]+:[A-Za-z0-9._/-]+$"#, options: .regularExpression) != nil {
            return PluginSource(original: raw, displayText: input, kind: .git(url: input, branch: extractedBranch, githubOwnerRepo: nil))
        }

        // Standard remote URL: https://, http://, ssh://, git://
        guard var components = URLComponents(string: input),
              let scheme = components.scheme?.lowercased(),
              ["https", "http", "ssh", "git"].contains(scheme),
              let host = components.host, !host.isEmpty else {
            throw PluginError.invalidSource(
                zh: "请输入有效的 Git 仓库链接、GitHub owner/repo 或本地目录路径。",
                en: "Enter a valid Git repository URL, GitHub owner/repo, or local folder path."
            )
        }

        // Handle GitHub web URLs including /tree/<branch>
        if host.lowercased() == "github.com" {
            let pathParts = components.path.split(separator: "/").map(String.init)
            if pathParts.count >= 2 {
                let owner = pathParts[0]
                var repo = pathParts[1]
                if repo.hasSuffix(".git") { repo = String(repo.dropLast(4)) }
                if pathParts.count >= 4 && pathParts[2] == "tree" && extractedBranch == nil {
                    extractedBranch = pathParts.dropFirst(3).joined(separator: "/")
                }
                if !owner.isEmpty && !repo.isEmpty {
                    let cloneURL = "https://github.com/\(owner)/\(repo).git"
                    return PluginSource(
                        original: raw,
                        displayText: "\(owner)/\(repo)",
                        kind: .git(url: cloneURL, branch: extractedBranch, githubOwnerRepo: (owner, repo))
                    )
                }
            }
        }

        components.fragment = nil
        if scheme == "https" || scheme == "http" {
            components.query = nil
        }
        var cleaned = components.string ?? input
        while cleaned.hasSuffix("/") { cleaned.removeLast() }
        return PluginSource(original: raw, displayText: cleaned, kind: .git(url: cleaned, branch: extractedBranch, githubOwnerRepo: nil))
    }
}

struct PluginExecutionContext {
    let english: Bool
    let theme: AppTheme
    let frontAppBundleID: String?
    let frontAppName: String?
}

struct PluginProbeResult: Equatable {
    let state: ControlState
    let title: String?
}

struct PluginActionResult: Equatable {
    let enabled: Bool
    let message: String?
    let title: String?
}

enum PluginRunner {
    static var baseEnvironment: [String: String] {
        var env = ProcessInfo.processInfo.environment
        let existingPath = env["PATH"] ?? ""
        let prefix = "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"
        env["PATH"] = existingPath.isEmpty ? prefix : "\(prefix):\(existingPath)"
        return env
    }

    static func environment(for item: InstalledPluginControl, action: String, targetEnabled: Bool?, context: PluginExecutionContext) -> [String: String] {
        var env = baseEnvironment
        env["GHOSTCOOK_PLUGIN_ID"] = item.pluginID
        env["GHOSTCOOK_CONTROL_ID"] = item.control.id
        env["GHOSTCOOK_PLUGIN_DIR"] = item.pluginDirectory.path
        env["GHOSTCOOK_PLUGIN_DATA_DIR"] = item.dataDirectory.path
        env["GHOSTCOOK_LANG"] = context.english ? "en" : "zh"
        env["GHOSTCOOK_THEME"] = context.theme.rawValue
        env["GHOSTCOOK_ACTION"] = action
        if let targetEnabled {
            env["GHOSTCOOK_TARGET_STATE"] = targetEnabled ? "1" : "0"
        }
        if let bundleID = context.frontAppBundleID {
            env["GHOSTCOOK_FRONT_APP_BUNDLE_ID"] = bundleID
        }
        if let appName = context.frontAppName {
            env["GHOSTCOOK_FRONT_APP_NAME"] = appName
        }
        return env
    }

    static func runCommand(
        _ command: PluginCommand,
        in directory: URL,
        dataDirectory: URL,
        timeout: TimeInterval,
        environment: [String: String]
    ) throws -> CommandOutput {
        try FileManager.default.createDirectory(at: dataDirectory, withIntermediateDirectories: true)
        switch command {
        case let .shell(line):
            return try Command.execute("/bin/zsh", ["-c", line], timeout: timeout, environment: environment, workingDirectory: directory)
        case let .argv(parts):
            guard let executable = parts.first else {
                throw PluginError.executionFailed(zh: "插件命令为空。", en: "Plugin command is empty.", detail: nil)
            }
            let args = Array(parts.dropFirst())
            if executable.hasPrefix("/") {
                return try Command.execute(executable, args, timeout: timeout, environment: environment, workingDirectory: directory)
            } else if executable.contains("/") {
                let resolved = try PluginLoader.resolveContainedPath(executable, inside: directory)
                return try Command.execute(resolved.path, args, timeout: timeout, environment: environment, workingDirectory: directory)
            } else {
                return try Command.execute("/usr/bin/env", [executable] + args, timeout: timeout, environment: environment, workingDirectory: directory)
            }
        }
    }

    static func probe(_ item: InstalledPluginControl, context: PluginExecutionContext) -> PluginProbeResult {
        guard let statusCommand = item.commands.status else {
            return PluginProbeResult(state: ControlState(enabled: false, available: true, known: true), title: nil)
        }
        let env = environment(for: item, action: "status", targetEnabled: nil, context: context)
        let probeTimeout = min(item.timeout, 10)
        guard let output = try? runCommand(statusCommand, in: item.pluginDirectory, dataDirectory: item.dataDirectory, timeout: probeTimeout, environment: env) else {
            return PluginProbeResult(state: ControlState(enabled: false, available: true, known: false), title: nil)
        }
        return parseStatusOutput(output)
    }

    static func parseStatusOutput(_ output: CommandOutput) -> PluginProbeResult {
        let trimmed = output.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("{"),
           let data = trimmed.data(using: .utf8),
           let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            let enabled = (json["enabled"] as? Bool)
                ?? (json["on"] as? Bool)
                ?? (json["active"] as? Bool)
                ?? (json["running"] as? Bool)
            let available = (json["available"] as? Bool) ?? true
            let title = (json["title"] as? String).flatMap { $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : $0 }
            let message = (json["message"] as? String).flatMap { $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : $0 }
            if let enabled {
                return PluginProbeResult(
                    state: ControlState(enabled: enabled, available: available, known: true, message: message),
                    title: title
                )
            }
            if !available {
                return PluginProbeResult(
                    state: ControlState(enabled: false, available: false, known: true, message: message),
                    title: title
                )
            }
        }
        let lower = trimmed.lowercased()
        if ["1", "true", "on", "yes", "enabled", "active", "running"].contains(lower) {
            return PluginProbeResult(state: ControlState(enabled: true, available: true, known: true), title: nil)
        }
        if ["0", "false", "off", "no", "disabled", "inactive", "stopped"].contains(lower) {
            return PluginProbeResult(state: ControlState(enabled: false, available: true, known: true), title: nil)
        }
        if trimmed.isEmpty {
            if output.exitCode == 0 {
                return PluginProbeResult(state: ControlState(enabled: true, available: true, known: true), title: nil)
            }
            if output.exitCode == 1 {
                return PluginProbeResult(state: ControlState(enabled: false, available: true, known: true), title: nil)
            }
        }
        return PluginProbeResult(state: ControlState(enabled: false, available: true, known: false), title: nil)
    }

    static func parseActionOutput(_ stdout: String, defaultEnabled: Bool) -> PluginActionResult {
        let trimmed = stdout.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return PluginActionResult(enabled: defaultEnabled, message: nil, title: nil)
        }
        if trimmed.hasPrefix("{"),
           let data = trimmed.data(using: .utf8),
           let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            let enabled = (json["enabled"] as? Bool)
                ?? (json["on"] as? Bool)
                ?? (json["active"] as? Bool)
                ?? (json["running"] as? Bool)
                ?? defaultEnabled
            let message = (json["message"] as? String).flatMap { $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : $0 }
            let title = (json["title"] as? String).flatMap { $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : $0 }
            return PluginActionResult(enabled: enabled, message: message, title: title)
        }
        let firstLine = trimmed.split(whereSeparator: \.isNewline).first.map(String.init) ?? trimmed
        let shortMessage = firstLine.count <= 48 ? firstLine : nil
        return PluginActionResult(enabled: defaultEnabled, message: shortMessage, title: nil)
    }

    static func perform(_ item: InstalledPluginControl, targetEnabled: Bool, context: PluginExecutionContext) throws -> PluginActionResult {
        let command: PluginCommand
        let actionName: String
        switch item.kind {
        case .action:
            if let run = item.commands.run {
                command = run
                actionName = "run"
            } else if let toggle = item.commands.toggle {
                command = toggle
                actionName = "toggle"
            } else if let on = item.commands.on {
                command = on
                actionName = "on"
            } else {
                throw PluginError.executionFailed(zh: "插件未配置可执行命令。", en: "Plugin has no runnable command.", detail: nil)
            }
        case .toggle:
            if targetEnabled, let on = item.commands.on {
                command = on
                actionName = "on"
            } else if !targetEnabled, let off = item.commands.off {
                command = off
                actionName = "off"
            } else if let toggle = item.commands.toggle {
                command = toggle
                actionName = "toggle"
            } else {
                throw PluginError.executionFailed(zh: "插件未配置切换命令。", en: "Plugin has no toggle command.", detail: nil)
            }
        }
        let env = environment(for: item, action: actionName, targetEnabled: item.kind == .toggle ? targetEnabled : nil, context: context)
        let output = try runCommand(command, in: item.pluginDirectory, dataDirectory: item.dataDirectory, timeout: item.timeout, environment: env)
        guard output.exitCode == 0 else {
            let detail = output.stderr.isEmpty ? (output.stdout.isEmpty ? "exit code \(output.exitCode)" : output.stdout) : output.stderr
            throw PluginError.executionFailed(
                zh: "插件执行失败（退出码 \(output.exitCode)）。",
                en: "Plugin exited with status \(output.exitCode).",
                detail: detail
            )
        }
        var result = parseActionOutput(output.stdout, defaultEnabled: item.kind == .action ? false : targetEnabled)
        if item.kind == .toggle && actionName == "toggle", item.commands.status != nil {
            let probed = probe(item, context: context)
            if probed.state.known {
                result = PluginActionResult(enabled: probed.state.enabled, message: result.message, title: probed.title ?? result.title)
            }
        }
        return result
    }
}

enum PluginLoader {
    static let manifestFilenames = ["ghostcook.json", "plugin.json"]
    static let autoIconFilenames = ["icon.svg", "icon.pdf", "icon.png"]
    private static let imageExtensions: Set<String> = ["svg", "png", "pdf", "icns", "jpg", "jpeg", "webp"]

    static func isValidIdentifier(_ value: String) -> Bool {
        value.range(of: #"^[A-Za-z0-9][A-Za-z0-9._-]{0,63}$"#, options: .regularExpression) != nil
            && !value.contains("..")
    }

    static func sanitizeIdentifier(_ value: String) -> String {
        let filtered = value.map { ch -> Character in
            if ch.isASCII && (ch.isLetter || ch.isNumber || ch == "-" || ch == "_" || ch == ".") {
                return ch
            }
            return "-"
        }
        var text = String(filtered).trimmingCharacters(in: CharacterSet(charactersIn: ".-_"))
        while text.contains("..") { text = text.replacingOccurrences(of: "..", with: "-") }
        if text.count > 64 { text = String(text.prefix(64)) }
        return text
    }

    static func resolveContainedPath(_ relativePath: String, inside directory: URL) throws -> URL {
        let trimmed = relativePath.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !trimmed.hasPrefix("/") else {
            throw PluginError.invalidManifest(
                zh: "插件中的文件路径必须为相对路径：\(relativePath)",
                en: "Plugin file path must be relative: \(relativePath)"
            )
        }
        let base = directory.resolvingSymlinksInPath().standardizedFileURL
        let candidate = base.appendingPathComponent(trimmed).resolvingSymlinksInPath().standardizedFileURL
        let basePath = base.path.hasSuffix("/") ? base.path : base.path + "/"
        guard candidate.path.hasPrefix(basePath) else {
            throw PluginError.invalidManifest(
                zh: "插件文件路径超出插件目录范围：\(relativePath)",
                en: "Plugin file path escapes plugin directory: \(relativePath)"
            )
        }
        return candidate
    }

    static func resolveIcon(spec: String?, isTemplate: Bool?, in directory: URL) throws -> ControlIcon {
        if let rawSpec = spec?.trimmingCharacters(in: .whitespacesAndNewlines), !rawSpec.isEmpty {
            let ext = (rawSpec as NSString).pathExtension.lowercased()
            let looksLikeFile = rawSpec.contains("/") || imageExtensions.contains(ext)
            if looksLikeFile {
                let url = try resolveContainedPath(rawSpec, inside: directory)
                guard FileManager.default.fileExists(atPath: url.path) else {
                    throw PluginError.invalidManifest(
                        zh: "找不到插件图标文件：\(rawSpec)",
                        en: "Plugin icon file not found: \(rawSpec)"
                    )
                }
                return .file(url, isTemplate: isTemplate ?? true)
            }
            if let candidate = try? resolveContainedPath(rawSpec, inside: directory),
               FileManager.default.fileExists(atPath: candidate.path) {
                return .file(candidate, isTemplate: isTemplate ?? true)
            }
            if NSImage(systemSymbolName: rawSpec, accessibilityDescription: nil) != nil {
                return .symbol(rawSpec)
            }
            return .symbol(ControlIconRenderer.fallbackSymbol)
        }
        for filename in autoIconFilenames {
            let url = directory.appendingPathComponent(filename)
            if FileManager.default.fileExists(atPath: url.path),
               let contained = try? resolveContainedPath(filename, inside: directory) {
                return .file(contained, isTemplate: isTemplate ?? true)
            }
        }
        return .symbol(ControlIconRenderer.fallbackSymbol)
    }

    static func manifestURL(in directory: URL) -> URL? {
        for name in manifestFilenames {
            let url = directory.appendingPathComponent(name)
            if FileManager.default.fileExists(atPath: url.path) {
                return url
            }
        }
        return nil
    }

    static func load(
        from directory: URL,
        dataRoot: URL,
        registryEntry: PluginRegistryEntry? = nil,
        fallbackID: String? = nil
    ) throws -> InstalledPlugin {
        guard let manifestFile = manifestURL(in: directory) else {
            throw PluginError.manifestMissing
        }
        let data: Data
        do {
            data = try Data(contentsOf: manifestFile)
        } catch {
            throw PluginError.invalidManifest(
                zh: "无法读取插件清单文件。",
                en: "Could not read plugin manifest."
            )
        }
        let manifest: PluginManifest
        do {
            manifest = try JSONDecoder().decode(PluginManifest.self, from: data)
        } catch {
            throw PluginError.invalidManifest(
                zh: "插件清单 JSON 解析失败：\(error.localizedDescription)",
                en: "Failed to parse plugin manifest JSON: \(error.localizedDescription)"
            )
        }
        let rawID = manifest.id?.trimmingCharacters(in: .whitespacesAndNewlines)
        let resolvedID: String
        if let rawID, !rawID.isEmpty {
            guard isValidIdentifier(rawID) else {
                throw PluginError.invalidManifest(
                    zh: "插件 id“\(rawID)”不合法，仅允许字母、数字、点、横线和下划线。",
                    en: "Invalid plugin id “\(rawID)”. Use ASCII letters, digits, '.', '-', or '_'."
                )
            }
            resolvedID = rawID
        } else {
            let derived = sanitizeIdentifier(fallbackID ?? directory.lastPathComponent)
            guard isValidIdentifier(derived) else {
                throw PluginError.invalidManifest(
                    zh: "插件缺少合法的 id。",
                    en: "Plugin is missing a valid id."
                )
            }
            resolvedID = derived
        }

        guard !manifest.name.isEmpty else {
            throw PluginError.invalidManifest(zh: "插件缺少名称（name）。", en: "Plugin is missing a name.")
        }

        let topIcon = try resolveIcon(spec: manifest.icon, isTemplate: manifest.iconTemplate, in: directory)
        let dataDirectory = dataRoot.appendingPathComponent(resolvedID)

        var builtControls: [InstalledPluginControl] = []
        if let entries = manifest.controls {
            guard !entries.isEmpty else {
                throw PluginError.invalidManifest(zh: "插件 controls 数组不能为空。", en: "Plugin controls array cannot be empty.")
            }
            var seenControlIDs = Set<String>()
            for entry in entries {
                let cid = entry.id.trimmingCharacters(in: .whitespacesAndNewlines)
                guard isValidIdentifier(cid) else {
                    throw PluginError.invalidManifest(
                        zh: "控制项 id“\(entry.id)”不合法。",
                        en: "Invalid control id “\(entry.id)”."
                    )
                }
                guard seenControlIDs.insert(cid).inserted else {
                    throw PluginError.invalidManifest(
                        zh: "插件包含重复的控制项 id“\(cid)”。",
                        en: "Plugin contains duplicate control id “\(cid)”."
                    )
                }
                let controlIcon = entry.icon != nil
                    ? try resolveIcon(spec: entry.icon, isTemplate: entry.iconTemplate ?? manifest.iconTemplate, in: directory)
                    : topIcon
                let built = try buildControl(
                    fullID: "plugin:\(resolvedID):\(cid)",
                    pluginID: resolvedID,
                    name: entry.name,
                    description: entry.description ?? manifest.description ?? LocalizedText(""),
                    icon: controlIcon,
                    rawType: entry.type,
                    confirm: entry.confirm ?? false,
                    confirmMessage: entry.confirmMessage,
                    completedMessage: entry.completedMessage,
                    timeout: entry.timeout ?? manifest.timeout,
                    commands: entry.commands,
                    pluginDirectory: directory,
                    dataDirectory: dataDirectory
                )
                builtControls.append(built)
            }
        } else if let commands = manifest.commands {
            let built = try buildControl(
                fullID: "plugin:\(resolvedID)",
                pluginID: resolvedID,
                name: manifest.name,
                description: manifest.description ?? LocalizedText(""),
                icon: topIcon,
                rawType: manifest.type,
                confirm: manifest.confirm ?? false,
                confirmMessage: manifest.confirmMessage,
                completedMessage: manifest.completedMessage,
                timeout: manifest.timeout,
                commands: commands,
                pluginDirectory: directory,
                dataDirectory: dataDirectory
            )
            builtControls.append(built)
        } else {
            throw PluginError.invalidManifest(
                zh: "插件必须提供 commands 或 controls 配置。",
                en: "Plugin must define either 'commands' or 'controls'."
            )
        }

        let isGitRepo = FileManager.default.fileExists(atPath: directory.appendingPathComponent(".git").path)
        let source = registryEntry?.source ?? (isGitRepo ? gitRemoteOrigin(in: directory) : nil)
        let method = registryEntry?.method ?? (isGitRepo ? .git : .manual)

        return InstalledPlugin(
            id: resolvedID,
            name: manifest.name,
            description: manifest.description ?? LocalizedText(""),
            version: manifest.version?.trimmingCharacters(in: .whitespacesAndNewlines),
            author: manifest.author?.trimmingCharacters(in: .whitespacesAndNewlines),
            homepage: manifest.homepage?.trimmingCharacters(in: .whitespacesAndNewlines),
            icon: topIcon,
            directory: directory,
            source: source,
            branch: registryEntry?.branch,
            installMethod: method,
            controls: builtControls
        )
    }

    private static func buildControl(
        fullID: String,
        pluginID: String,
        name: LocalizedText,
        description: LocalizedText,
        icon: ControlIcon,
        rawType: String?,
        confirm: Bool,
        confirmMessage: LocalizedText?,
        completedMessage: LocalizedText?,
        timeout: Double?,
        commands: PluginCommands,
        pluginDirectory: URL,
        dataDirectory: URL
    ) throws -> InstalledPluginControl {
        let kind: PluginControlKind
        if let rawType = rawType?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(), !rawType.isEmpty {
            guard let parsed = PluginControlKind(rawValue: rawType) else {
                throw PluginError.invalidManifest(
                    zh: "不支持的控制项类型“\(rawType)”，仅支持 action 或 toggle。",
                    en: "Unsupported control type “\(rawType)”. Use 'action' or 'toggle'."
                )
            }
            kind = parsed
        } else if commands.on != nil || commands.off != nil || commands.toggle != nil || commands.status != nil {
            kind = .toggle
        } else {
            kind = .action
        }

        switch kind {
        case .action:
            guard commands.run != nil || commands.toggle != nil || commands.on != nil else {
                throw PluginError.invalidManifest(
                    zh: "action 类型插件必须提供 commands.run。",
                    en: "Action plugins must define commands.run."
                )
            }
        case .toggle:
            let hasOnOff = commands.on != nil && commands.off != nil
            guard hasOnOff || commands.toggle != nil else {
                throw PluginError.invalidManifest(
                    zh: "toggle 类型插件必须提供 commands.on 与 commands.off，或提供 commands.toggle。",
                    en: "Toggle plugins must define commands.on and commands.off, or commands.toggle."
                )
            }
        }

        // Validate any relative argv executables don't escape plugin directory
        for cmd in commands.allCommands {
            if case let .argv(parts) = cmd, let first = parts.first, first.contains("/"), !first.hasPrefix("/") {
                _ = try resolveContainedPath(first, inside: pluginDirectory)
            }
        }

        let symbolFallback: String
        switch icon {
        case let .symbol(name): symbolFallback = name
        case .file: symbolFallback = ControlIconRenderer.fallbackSymbol
        }
        let clampedTimeout = min(max(timeout ?? 20, 1), 600)
        let control = Control(
            id: fullID,
            symbol: symbolFallback,
            zh: name.zh,
            en: name.en,
            detailZH: description.zh,
            detailEN: description.en,
            icon: icon,
            customIsAction: kind == .action,
            customNeedsConfirmation: confirm,
            confirmMessageZH: confirmMessage?.zh,
            confirmMessageEN: confirmMessage?.en,
            completedMessageZH: completedMessage?.zh,
            completedMessageEN: completedMessage?.en,
            pluginID: pluginID
        )
        return InstalledPluginControl(
            control: control,
            pluginID: pluginID,
            pluginDirectory: pluginDirectory,
            dataDirectory: dataDirectory,
            kind: kind,
            commands: commands,
            timeout: clampedTimeout
        )
    }

    static func ensureExecutableScripts(for plugin: InstalledPlugin) {
        let fm = FileManager.default
        for item in plugin.controls {
            for command in item.commands.allCommands {
                let candidatePath: String?
                switch command {
                case let .argv(parts):
                    if let first = parts.first, first.contains("/"), !first.hasPrefix("/") {
                        candidatePath = first
                    } else {
                        candidatePath = nil
                    }
                case let .shell(line):
                    let firstToken = line.split(whereSeparator: \.isWhitespace).first.map(String.init) ?? ""
                    if firstToken.hasPrefix("./") || firstToken.hasPrefix("scripts/") || firstToken.hasPrefix("bin/") {
                        candidatePath = firstToken
                    } else {
                        candidatePath = nil
                    }
                }
                guard let candidatePath,
                      let url = try? resolveContainedPath(candidatePath, inside: plugin.directory),
                      fm.fileExists(atPath: url.path),
                      !fm.isExecutableFile(atPath: url.path),
                      let handle = try? FileHandle(forReadingFrom: url) else { continue }
                let header = try? handle.read(upToCount: 2)
                try? handle.close()
                if header == Data("#!".utf8) {
                    try? fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
                }
            }
        }
    }

    private static func gitRemoteOrigin(in directory: URL) -> String? {
        let env = PluginManager.gitEnvironment
        guard let output = try? Command.execute("/usr/bin/git", ["-C", directory.path, "remote", "get-url", "origin"], timeout: 3, environment: env),
              output.exitCode == 0, !output.stdout.isEmpty else { return nil }
        return output.stdout
    }
}

final class PluginManager: ObservableObject {
    static var defaultDirectory: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support")
        return base.appendingPathComponent("GhostCook/Plugins", isDirectory: true)
    }

    static var defaultDataDirectory: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support")
        return base.appendingPathComponent("GhostCook/PluginData", isDirectory: true)
    }

    static var gitEnvironment: [String: String] {
        var env = PluginRunner.baseEnvironment
        env["GIT_TERMINAL_PROMPT"] = "0"
        return env
    }

    let directory: URL
    let dataDirectory: URL
    private let registryURL: URL

    @Published private(set) var plugins: [InstalledPlugin] = []
    @Published private(set) var brokenPlugins: [BrokenPlugin] = []
    private var controlLookup: [String: InstalledPluginControl] = [:]

    var controls: [Control] {
        plugins.flatMap { $0.controls.map(\.control) }
    }

    init(directory: URL = PluginManager.defaultDirectory, dataDirectory: URL = PluginManager.defaultDataDirectory) {
        self.directory = directory
        self.dataDirectory = dataDirectory
        self.registryURL = directory.appendingPathComponent(".registry.json")
        reload()
    }

    func control(forID id: String) -> InstalledPluginControl? {
        controlLookup[id]
    }

    func plugin(forID id: String) -> InstalledPlugin? {
        plugins.first { $0.id == id }
    }

    func ensureDirectoryExists() throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    func reload() {
        ControlIconRenderer.invalidateCache()
        let fm = FileManager.default
        let registry = readRegistry()
        var loaded: [InstalledPlugin] = []
        var broken: [BrokenPlugin] = []
        var seenPluginIDs = Set<String>()
        var lookup: [String: InstalledPluginControl] = [:]

        if let entries = try? fm.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles]) {
            let dirs = entries.filter {
                (try? $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true
            }.sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }

            for dir in dirs {
                let folderName = dir.lastPathComponent
                do {
                    let entry = registry[folderName]
                    let plugin = try PluginLoader.load(from: dir, dataRoot: dataDirectory, registryEntry: entry)
                    guard seenPluginIDs.insert(plugin.id).inserted else {
                        broken.append(BrokenPlugin(
                            id: folderName,
                            directory: dir,
                            reason: "重复的插件 ID：\(plugin.id) / Duplicate plugin ID: \(plugin.id)"
                        ))
                        continue
                    }
                    loaded.append(plugin)
                    for item in plugin.controls {
                        lookup[item.control.id] = item
                    }
                } catch let error as PluginError {
                    broken.append(BrokenPlugin(id: folderName, directory: dir, reason: error.errorDescription ?? error.localizedDescription))
                } catch {
                    broken.append(BrokenPlugin(id: folderName, directory: dir, reason: error.localizedDescription))
                }
            }
        }

        let apply = {
            self.plugins = loaded
            self.brokenPlugins = broken
            self.controlLookup = lookup
            NotificationCenter.default.post(name: .pluginsChanged, object: self)
        }
        if Thread.isMainThread { apply() } else { DispatchQueue.main.sync(execute: apply) }
    }

    func install(from rawSource: String, replaceExisting: Bool = false) async throws -> InstalledPlugin {
        let source = try PluginSource.parse(rawSource)
        try ensureDirectoryExists()

        let installedID: String = try await Task.detached(priority: .userInitiated) { [directory, dataDirectory] in
            let fm = FileManager.default
            let stagingRoot = fm.temporaryDirectory.appendingPathComponent("ghostcook-plugin-install-" + UUID().uuidString, isDirectory: true)
            try fm.createDirectory(at: stagingRoot, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            defer { try? fm.removeItem(at: stagingRoot) }

            let stagedDir = stagingRoot.appendingPathComponent("plugin", isDirectory: true)
            let method = try Self.fetchSource(source, to: stagedDir)
            let fallbackName = Self.fallbackName(for: source)
            let stagedPlugin = try PluginLoader.load(from: stagedDir, dataRoot: dataDirectory, fallbackID: fallbackName)
            PluginLoader.ensureExecutableScripts(for: stagedPlugin)

            let destination = directory.appendingPathComponent(stagedPlugin.id, isDirectory: true)
            if fm.fileExists(atPath: destination.path) {
                guard replaceExisting else {
                    throw PluginError.alreadyInstalled(stagedPlugin.id)
                }
                let backup = stagingRoot.appendingPathComponent("backup", isDirectory: true)
                try fm.moveItem(at: destination, to: backup)
                do {
                    try fm.moveItem(at: stagedDir, to: destination)
                } catch {
                    try? fm.moveItem(at: backup, to: destination)
                    throw error
                }
            } else {
                try fm.moveItem(at: stagedDir, to: destination)
            }

            var registry = Self.readRegistry(at: directory.appendingPathComponent(".registry.json"))
            let now = Date()
            let existingDate = registry[stagedPlugin.id]?.installedAt ?? now
            let branch: String?
            switch source.kind {
            case let .git(_, b, _): branch = b
            case .local: branch = nil
            }
            registry[stagedPlugin.id] = PluginRegistryEntry(
                source: source.original.trimmingCharacters(in: .whitespacesAndNewlines),
                branch: branch,
                method: method,
                installedAt: existingDate,
                updatedAt: now
            )
            Self.writeRegistry(registry, to: directory.appendingPathComponent(".registry.json"))
            return stagedPlugin.id
        }.value

        await MainActor.run { self.reload() }
        guard let installed = plugin(forID: installedID) else {
            throw PluginError.installFailed(zh: "插件安装后未能加载。", en: "Plugin could not be loaded after installation.", detail: nil)
        }
        return installed
    }

    func update(pluginID: String) async throws -> InstalledPlugin {
        guard let existing = plugin(forID: pluginID) else {
            throw PluginError.pluginNotFound(pluginID)
        }
        let fm = FileManager.default
        let isGitRepo = fm.fileExists(atPath: existing.directory.appendingPathComponent(".git").path)

        if existing.installMethod != .local && isGitRepo {
            try await Task.detached(priority: .userInitiated) { [directory = existing.directory, dataDirectory, registryURL = self.registryURL] in
                let output = try Command.execute(
                    "/usr/bin/git",
                    ["-C", directory.path, "pull", "--ff-only"],
                    timeout: 60,
                    environment: Self.gitEnvironment
                )
                guard output.exitCode == 0 else {
                    let detail = output.stderr.isEmpty ? output.stdout : output.stderr
                    throw PluginError.updateFailed(
                        zh: "拉取插件更新失败。",
                        en: "Failed to pull plugin updates.",
                        detail: detail
                    )
                }
                let loaded = try PluginLoader.load(from: directory, dataRoot: dataDirectory)
                PluginLoader.ensureExecutableScripts(for: loaded)
                var registry = Self.readRegistry(at: registryURL)
                if let entry = registry[pluginID] {
                    registry[pluginID] = PluginRegistryEntry(
                        source: entry.source,
                        branch: entry.branch,
                        method: entry.method,
                        installedAt: entry.installedAt,
                        updatedAt: Date()
                    )
                    Self.writeRegistry(registry, to: registryURL)
                }
            }.value
            await MainActor.run { self.reload() }
            guard let updated = plugin(forID: pluginID) else {
                throw PluginError.updateFailed(zh: "更新后未能重新加载插件。", en: "Could not reload plugin after update.", detail: nil)
            }
            return updated
        }

        guard let sourceText = existing.source else {
            throw PluginError.updateFailed(zh: "此插件没有记录来源地址，无法自动更新。", en: "This plugin has no recorded source and cannot be updated automatically.", detail: nil)
        }
        return try await install(from: sourceText, replaceExisting: true)
    }

    func uninstall(pluginID: String) throws {
        guard let existing = plugin(forID: pluginID) else {
            throw PluginError.pluginNotFound(pluginID)
        }
        try removeItemSafely(existing.directory, inside: directory)
        let dataDir = dataDirectory.appendingPathComponent(pluginID)
        if FileManager.default.fileExists(atPath: dataDir.path) {
            try? removeItemSafely(dataDir, inside: dataDirectory)
        }
        var registry = readRegistry()
        registry.removeValue(forKey: pluginID)
        registry.removeValue(forKey: existing.directory.lastPathComponent)
        Self.writeRegistry(registry, to: registryURL)
        reload()
    }

    func removeBroken(directory target: URL) throws {
        try removeItemSafely(target, inside: directory)
        var registry = readRegistry()
        registry.removeValue(forKey: target.lastPathComponent)
        Self.writeRegistry(registry, to: registryURL)
        reload()
    }

    func createStarterPlugin(named preferredID: String = "hello-plugin") throws -> InstalledPlugin {
        try ensureDirectoryExists()
        let fm = FileManager.default
        var candidateID = PluginLoader.sanitizeIdentifier(preferredID)
        if candidateID.isEmpty { candidateID = "hello-plugin" }
        var suffix = 2
        while fm.fileExists(atPath: directory.appendingPathComponent(candidateID).path) {
            candidateID = "\(preferredID)-\(suffix)"
            suffix += 1
        }
        let targetDir = directory.appendingPathComponent(candidateID, isDirectory: true)
        try fm.createDirectory(at: targetDir, withIntermediateDirectories: true)

        let manifestJSON = """
        {
          "id": "\(candidateID)",
          "name": {
            "zh": "示例插件",
            "en": "Starter Plugin"
          },
          "description": {
            "zh": "复制并修改此目录，快速打造你的专属 GhostCook 能力",
            "en": "Edit this folder to build your own GhostCook superpower"
          },
          "version": "1.0.0",
          "icon": "sparkles",
          "type": "action",
          "completedMessage": {
            "zh": "示例已运行",
            "en": "Starter ran"
          },
          "commands": {
            "run": "./run.sh"
          }
        }
        """
        let script = """
        #!/bin/zsh
        set -euo pipefail
        /usr/bin/osascript -e 'display notification "Hello from GhostCook Plugin!" with title "GhostCook"'
        echo "OK"
        """
        try Data(manifestJSON.utf8).write(to: targetDir.appendingPathComponent("ghostcook.json"))
        let scriptURL = targetDir.appendingPathComponent("run.sh")
        try Data(script.utf8).write(to: scriptURL)
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: scriptURL.path)

        reload()
        guard let created = plugin(forID: candidateID) else {
            throw PluginError.installFailed(zh: "无法加载创建的示例插件。", en: "Could not load created starter plugin.", detail: nil)
        }
        return created
    }

    private func removeItemSafely(_ target: URL, inside parent: URL) throws {
        let base = parent.resolvingSymlinksInPath().standardizedFileURL.path
        let candidate = target.resolvingSymlinksInPath().standardizedFileURL.path
        let prefix = base.hasSuffix("/") ? base : base + "/"
        guard candidate.hasPrefix(prefix), candidate != base else {
            throw PluginError.invalidManifest(zh: "拒绝删除插件目录之外的路径。", en: "Refusing to remove a path outside the plugins directory.")
        }
        try FileManager.default.removeItem(at: target)
    }

    private func readRegistry() -> [String: PluginRegistryEntry] {
        Self.readRegistry(at: registryURL)
    }

    private static func readRegistry(at url: URL) -> [String: PluginRegistryEntry] {
        guard let data = try? Data(contentsOf: url),
              let decoded = try? JSONDecoder().decode([String: PluginRegistryEntry].self, from: data) else {
            return [:]
        }
        return decoded
    }

    private static func writeRegistry(_ registry: [String: PluginRegistryEntry], to url: URL) {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let data = try? encoder.encode(registry) {
            try? data.write(to: url, options: .atomic)
        }
    }

    private static func fallbackName(for source: PluginSource) -> String {
        switch source.kind {
        case let .local(url):
            return url.lastPathComponent
        case let .git(url, _, github):
            if let github { return github.repo }
            let last = url.split(separator: "/").last.map(String.init) ?? "plugin"
            return last.hasSuffix(".git") ? String(last.dropLast(4)) : last
        }
    }

    private static func fetchSource(_ source: PluginSource, to destination: URL) throws -> PluginInstallMethod {
        let fm = FileManager.default
        switch source.kind {
        case let .local(localURL):
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: localURL.path, isDirectory: &isDir), isDir.boolValue else {
                throw PluginError.installFailed(
                    zh: "本地插件目录不存在。",
                    en: "Local plugin directory does not exist.",
                    detail: localURL.path
                )
            }
            try fm.copyItem(at: localURL, to: destination)
            return .local

        case let .git(url, branch, github):
            var args = ["clone", "--depth", "1"]
            if let branch, !branch.isEmpty, !branch.hasPrefix("-") {
                args += ["--branch", branch]
            }
            args += ["--", url, destination.path]
            do {
                let output = try Command.execute("/usr/bin/git", args, timeout: 60, environment: gitEnvironment)
                if output.exitCode == 0 {
                    return .git
                }
                let detail = output.stderr.isEmpty ? output.stdout : output.stderr
                if let github, shouldFallbackToGitHubArchive(stderr: detail) {
                    try? fm.removeItem(at: destination)
                    try downloadGitHubArchive(owner: github.owner, repo: github.repo, branch: branch, to: destination)
                    return .archive
                }
                throw PluginError.installFailed(
                    zh: "克隆插件仓库失败。",
                    en: "Failed to clone plugin repository.",
                    detail: detail
                )
            } catch let error as PluginError {
                throw error
            } catch {
                if let github {
                    try? fm.removeItem(at: destination)
                    try downloadGitHubArchive(owner: github.owner, repo: github.repo, branch: branch, to: destination)
                    return .archive
                }
                throw PluginError.installFailed(
                    zh: "克隆插件仓库失败。",
                    en: "Failed to clone plugin repository.",
                    detail: error.localizedDescription
                )
            }
        }
    }

    private static func shouldFallbackToGitHubArchive(stderr: String) -> Bool {
        let lower = stderr.lowercased()
        return lower.contains("xcrun: error")
            || lower.contains("command line developer tools")
            || lower.contains("xcode-select")
            || lower.contains("no such file or directory")
    }

    private static func downloadGitHubArchive(owner: String, repo: String, branch: String?, to destination: URL) throws {
        let archivePath: String
        if let branch, !branch.isEmpty {
            let encoded = branch.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? branch
            archivePath = "https://github.com/\(owner)/\(repo)/archive/refs/heads/\(encoded).zip"
        } else {
            archivePath = "https://github.com/\(owner)/\(repo)/archive/HEAD.zip"
        }
        guard let url = URL(string: archivePath) else {
            throw PluginError.installFailed(zh: "无效的 GitHub 归档链接。", en: "Invalid GitHub archive URL.", detail: archivePath)
        }
        let fm = FileManager.default
        let workDir = fm.temporaryDirectory.appendingPathComponent("ghostcook-archive-" + UUID().uuidString, isDirectory: true)
        try fm.createDirectory(at: workDir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        defer { try? fm.removeItem(at: workDir) }

        let zipURL = workDir.appendingPathComponent("repo.zip")
        let curlOutput = try Command.execute(
            "/usr/bin/curl",
            ["-fsSL", "--max-time", "60", "-o", zipURL.path, url.absoluteString],
            timeout: 65,
            environment: gitEnvironment
        )
        guard curlOutput.exitCode == 0 else {
            throw PluginError.installFailed(
                zh: "下载 GitHub 插件压缩包失败。",
                en: "Failed to download GitHub plugin archive.",
                detail: curlOutput.stderr
            )
        }
        let extractDir = workDir.appendingPathComponent("extract", isDirectory: true)
        try fm.createDirectory(at: extractDir, withIntermediateDirectories: true)
        let dittoOutput = try Command.execute("/usr/bin/ditto", ["-xk", zipURL.path, extractDir.path], timeout: 30)
        guard dittoOutput.exitCode == 0 else {
            throw PluginError.installFailed(
                zh: "解压插件压缩包失败。",
                en: "Failed to extract plugin archive.",
                detail: dittoOutput.stderr
            )
        }
        let items = try fm.contentsOfDirectory(at: extractDir, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles])
        guard let root = items.first else {
            throw PluginError.installFailed(zh: "插件压缩包为空。", en: "Plugin archive is empty.", detail: nil)
        }
        try fm.moveItem(at: root, to: destination)
    }

    static let exampleSpecMarkdown = """
    # GhostCook Plugin Spec (`ghostcook.json`)

    Place a `ghostcook.json` file at the root of your Git repository:

    ```json
    {
      "id": "my-superpower",
      "name": { "zh": "我的开挂能力", "en": "My Superpower" },
      "description": { "zh": "一键开关自定义能力", "en": "Toggle a custom workflow" },
      "version": "1.0.0",
      "author": "Your Name",
      "icon": "sparkles",
      "type": "toggle",
      "commands": {
        "status": "./status.sh",
        "on": "./on.sh",
        "off": "./off.sh"
      }
    }
    ```

    - `icon`: SF Symbol name (e.g. `"sparkles"`, `"bolt.fill"`) or relative file path (`"icon.svg"`, `"icon.png"`, `"icon.pdf"`). Defaults to monochrome template rendering; set `"iconTemplate": false` for multicolor images.
    - `type`: `"action"` (one-shot, uses `commands.run`) or `"toggle"` (uses `commands.on` + `commands.off` or `commands.toggle`, plus optional `commands.status`).
    - Multi-control plugins: replace top-level `commands` with a `"controls": [ ... ]` array.
    - Environment variables passed to scripts: `GHOSTCOOK_PLUGIN_DIR`, `GHOSTCOOK_PLUGIN_DATA_DIR`, `GHOSTCOOK_LANG`, `GHOSTCOOK_ACTION`, `GHOSTCOOK_TARGET_STATE`, `GHOSTCOOK_FRONT_APP_BUNDLE_ID`, `GHOSTCOOK_FRONT_APP_NAME`.
    """
}
