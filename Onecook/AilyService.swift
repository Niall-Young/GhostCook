import Foundation

enum AilyError: LocalizedError, Equatable {
    case notInstalled
    case authenticationRequired(detail: String?, repairArguments: [String], logPath: String?)
    case failed(zh: String, en: String, detail: String?, logPath: String?)

    func localizedMessage(english: Bool) -> String {
        switch self {
        case .notInstalled:
            return english
                ? "Feishu aily CLI (~/.aily-cli/bin/aily-cli) is not installed."
                : "未安装飞书 aily CLI（~/.aily-cli/bin/aily-cli）。"
        case let .authenticationRequired(detail, _, _):
            let base = english
                ? "Your Feishu aily login has expired or is missing. Sign in again in your browser to start the service."
                : "飞书 aily 登录态已失效或尚未登录。点击下方按钮将在浏览器打开飞书授权页，完成登录后自动启动服务。"
            if let detail, !detail.isEmpty { return "\(base)\n\n\(detail)" }
            return base
        case let .failed(zh, en, detail, _):
            let base = english ? en : zh
            if let detail, !detail.isEmpty { return "\(base)\n\n\(detail)" }
            return base
        }
    }

    var logPath: String? {
        switch self {
        case .notInstalled: return nil
        case let .authenticationRequired(_, _, path): return path
        case let .failed(_, _, _, path): return path
        }
    }

    var errorDescription: String? {
        switch self {
        case .notInstalled:
            return "未安装飞书 aily CLI / Feishu aily CLI is not installed"
        case let .authenticationRequired(detail, _, _):
            return detail ?? "飞书 aily 登录态已失效 / Feishu aily authentication required"
        case let .failed(zh, en, detail, _):
            if let detail, !detail.isEmpty { return "\(zh) / \(en) (\(detail))" }
            return "\(zh) / \(en)"
        }
    }
}

struct AilyJobStatus: Equatable {
    let running: Bool
    let runs: Int
    let exitCode: Int32?
    var finished: Bool { !running && runs > 0 }
}

// launchd owns the one-shot startup job, so the daemon outlives GhostCook.
// No LaunchAgent is installed, and the job does not enable launch at login.
enum AilyService {
    static var executable: String { FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".aily-cli/bin/aily-cli").path }
    static var installed: Bool { FileManager.default.isExecutableFile(atPath: executable) }
    static var defaultLogPath: String {
        let stateHome = ProcessInfo.processInfo.environment["XDG_STATE_HOME"].flatMap { $0.isEmpty ? nil : $0 }
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".local/state").path
        return URL(fileURLWithPath: stateHome).appendingPathComponent("aily-cli/logs/aily-cli.log").path
    }
    static var existingLogPath: String? {
        FileManager.default.fileExists(atPath: defaultLogPath) ? defaultLogPath : nil
    }
    static var environment: [String: String] {
        var values = ProcessInfo.processInfo.environment.filter { !$0.key.hasPrefix("AILY_CLI_") }
        values["PATH"] = "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin:" + (values["PATH"] ?? "")
        return values
    }

    static func status() -> Bool? {
        guard installed, let text = try? Command.run(executable, ["daemon", "status", "--json"], timeout: 5, environment: environment, acceptedExitCodes: [0, 3]) else { return nil }
        return parseStatus(text)
    }

    static func parseStatus(_ text: String) -> Bool? {
        guard let start = text.firstIndex(of: "{"), let end = text.lastIndex(of: "}"), start <= end,
              let data = String(text[start...end]).data(using: .utf8), let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        if (json["error"] as? [String: Any])?["code"] as? String == "DAEMON_UNREACHABLE" { return false }
        if json["ok"] as? Bool == true { return (json["data"] as? [String: Any])?["running"] as? Bool ?? true }
        return json["running"] as? Bool ?? (json["daemon"] as? [String: Any])?["running"] as? Bool ?? (json["data"] as? [String: Any])?["running"] as? Bool
    }

    static func parseLaunchctlJob(_ text: String) -> AilyJobStatus? {
        var state: String?
        var runs: Int?
        var exitCode: Int32?
        for rawLine in text.split(whereSeparator: \.isNewline) {
            let line = String(rawLine)
            // Only read top-level job properties (single leading tab); skip nested coalition blocks.
            guard line.hasPrefix("\t"), !line.hasPrefix("\t\t") else { continue }
            let trimmed = line.dropFirst()
            if state == nil, trimmed.hasPrefix("state = ") {
                state = String(trimmed.dropFirst("state = ".count)).trimmingCharacters(in: .whitespaces)
            } else if runs == nil, trimmed.hasPrefix("runs = ") {
                runs = Int(trimmed.dropFirst("runs = ".count).trimmingCharacters(in: .whitespaces))
            } else if exitCode == nil, trimmed.hasPrefix("last exit code = ") {
                let value = String(trimmed.dropFirst("last exit code = ".count)).trimmingCharacters(in: .whitespaces)
                if value != "(never exited)" {
                    let token = value.prefix { $0 == "-" || $0.isNumber }
                    if let parsed = Int32(token) { exitCode = parsed }
                }
            }
        }
        guard let state, let runs else { return nil }
        return AilyJobStatus(running: state != "not running", runs: runs, exitCode: exitCode)
    }

    static func safeAuthArguments(_ arguments: [String]) -> [String] {
        let validEnvs: Set<String> = ["boe", "pre", "online", "local"]
        let isValidID: (String) -> Bool = { value in
            !value.isEmpty && value.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "." || $0 == "_" || $0 == "-") }
        }
        let mode: [String]
        let rest: ArraySlice<String>
        if arguments.prefix(2) == ["auth", "repair"] {
            mode = ["auth", "repair"]
            rest = arguments.dropFirst(2)
        } else if arguments.first == "login" {
            mode = ["login"]
            rest = arguments.dropFirst(1)
        } else {
            return ["auth", "repair"]
        }
        var result = mode
        var index = rest.startIndex
        while index < rest.endIndex {
            let flag = rest[index]
            let next = rest.index(after: index)
            if flag == "--as", mode == ["auth", "repair"], next < rest.endIndex, isValidID(rest[next]) {
                result += ["--as", rest[next]]
                index = rest.index(after: next)
            } else if flag == "--env", next < rest.endIndex, validEnvs.contains(rest[next]) {
                result += ["--env", rest[next]]
                index = rest.index(after: next)
            } else {
                index = next
            }
        }
        return result
    }

    static func parseStartupFailure(stdout: String, stderr: String, exitCode: Int32?, defaultLogPath: String? = nil) -> AilyError {
        let combined = [stderr, stdout].filter { !$0.isEmpty }.joined(separator: "\n")
        let lines = combined
            .split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && !$0.hasPrefix("Aily runtime build:") }
        let logPath = extractLogPath(from: lines) ?? defaultLogPath
        let lower = combined.lowercased()

        let repairLine = lines.first { $0.lowercased().hasPrefix("repair:") }
        let isAuthFailure = repairLine != nil
            || lower.contains("authentication required")
            || lower.contains("saved login is invalid")
            || lower.contains("passporttoken")
            || lower.contains("not logged in")
            || lower.contains("no user logged in")
            || lower.contains("aily-cli login")

        if isAuthFailure {
            let repairArgs = extractAuthArguments(from: lines)
            let detail = lines.first { $0.lowercased().hasPrefix("authentication required:") }
                ?? lines.first { $0.lowercased().contains("not logged in") || $0.lowercased().contains("no user logged in") }
                ?? lines.first
            return .authenticationRequired(detail: detail, repairArguments: repairArgs, logPath: logPath)
        }

        let detail = lines.first { $0.lowercased().hasPrefix("last daemon error:") }
            ?? lines.first { !$0.lowercased().hasPrefix("daemon failed to start") }
            ?? lines.first
            ?? exitCode.map { "exit code \($0)" }
        return .failed(
            zh: "飞书 aily 启动失败。",
            en: "Failed to start Feishu aily.",
            detail: detail,
            logPath: logPath
        )
    }

    private static func extractLogPath(from lines: [String]) -> String? {
        for line in lines {
            if let range = line.range(of: "— see ") {
                let candidate = String(line[range.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines)
                if candidate.hasPrefix("/") { return candidate }
            }
        }
        return nil
    }

    private static func extractAuthArguments(from lines: [String]) -> [String] {
        for line in lines where line.lowercased().hasPrefix("repair:") {
            let command = line.dropFirst("repair:".count).trimmingCharacters(in: .whitespacesAndNewlines)
            let tokens = command.split(whereSeparator: \.isWhitespace).map(String.init)
            if let authIndex = tokens.firstIndex(of: "auth"), tokens.dropFirst(authIndex).prefix(2) == ["auth", "repair"] {
                return safeAuthArguments(Array(tokens.dropFirst(authIndex)))
            }
        }
        for line in lines {
            let cleaned = line.replacingOccurrences(of: "`", with: " ").replacingOccurrences(of: "\"", with: " ")
            let tokens = cleaned.split(whereSeparator: \.isWhitespace).map { $0.trimmingCharacters(in: CharacterSet(charactersIn: ".,;")) }
            for index in tokens.indices where tokens[index] == "login" && index > 0 && tokens[index - 1].hasSuffix("aily-cli") {
                return safeAuthArguments(Array(tokens.dropFirst(index)))
            }
        }
        if lines.contains(where: { let lower = $0.lowercased(); return lower.contains("not logged in") || lower.contains("no user logged in") }) {
            return ["login"]
        }
        return ["auth", "repair"]
    }

    private static func runLaunchdJob(prefix: String, arguments: [String], timeout: TimeInterval, stopWhenRunning: Bool) throws -> (exitCode: Int32?, stdout: String, stderr: String, timedOut: Bool) {
        let label = "dev.nialyoung.onecook.\(prefix)." + UUID().uuidString
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(label)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: directory) }
        let outURL = directory.appendingPathComponent("stdout.log")
        let errURL = directory.appendingPathComponent("stderr.log")
        FileManager.default.createFile(atPath: outURL.path, contents: nil, attributes: [.posixPermissions: 0o600])
        FileManager.default.createFile(atPath: errURL.path, contents: nil, attributes: [.posixPermissions: 0o600])
        let domain = "gui/\(getuid())"
        let serviceTarget = domain + "/" + label
        let definition: [String: Any] = [
            "Label": label,
            "ProgramArguments": ["/usr/bin/env", "-i"] + environment.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" } + [executable] + arguments,
            "RunAtLoad": true, "KeepAlive": false, "AbandonProcessGroup": true,
            "ExitTimeOut": 1, "StandardOutPath": outURL.path, "StandardErrorPath": errURL.path
        ]
        let url = directory.appendingPathComponent("job.plist")
        try PropertyListSerialization.data(fromPropertyList: definition, format: .xml, options: 0).write(to: url)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        defer { _ = try? Command.run("/bin/launchctl", ["bootout", serviceTarget], timeout: 3) }
        _ = try Command.run("/bin/launchctl", ["bootstrap", domain, url.path], timeout: 5)

        func readOutputs() -> (String, String) {
            let stdout = (try? Data(contentsOf: outURL)).map { String(decoding: $0, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines) } ?? ""
            let stderr = (try? Data(contentsOf: errURL)).map { String(decoding: $0, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines) } ?? ""
            return (stdout, stderr)
        }

        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if let printOutput = try? Command.run("/bin/launchctl", ["print", serviceTarget], timeout: 3),
               let job = parseLaunchctlJob(printOutput), job.finished {
                let (stdout, stderr) = readOutputs()
                return (job.exitCode, stdout, stderr, false)
            }
            if stopWhenRunning && status() == true {
                let (stdout, stderr) = readOutputs()
                return (0, stdout, stderr, false)
            }
            Thread.sleep(forTimeInterval: 0.5)
        }
        let (stdout, stderr) = readOutputs()
        return (nil, stdout, stderr, true)
    }

    static func set(_ enabled: Bool) throws {
        guard installed else { throw AilyError.notInstalled }
        if !enabled {
            _ = try Command.run(executable, ["daemon", "stop", "--yes", "--timeout", "15"], timeout: 25, environment: environment, acceptedExitCodes: [0, 3])
            if status() == true {
                throw AilyError.failed(zh: "飞书 aily 服务仍在运行。", en: "Feishu aily is still running.", detail: nil, logPath: existingLogPath)
            }
            return
        }
        if status() == true { return }
        let result = try runLaunchdJob(prefix: "aily-start", arguments: ["daemon", "start"], timeout: 60, stopWhenRunning: true)
        if status() == true { return }
        if result.timedOut {
            if !result.stderr.isEmpty || !result.stdout.isEmpty {
                let parsed = parseStartupFailure(stdout: result.stdout, stderr: result.stderr, exitCode: nil, defaultLogPath: existingLogPath)
                if case .authenticationRequired = parsed { throw parsed }
            }
            throw AilyError.failed(
                zh: "飞书 aily 启动超时，请检查服务日志。",
                en: "Feishu aily startup timed out. Check its logs.",
                detail: result.stderr.isEmpty ? nil : result.stderr,
                logPath: existingLogPath
            )
        }
        throw parseStartupFailure(stdout: result.stdout, stderr: result.stderr, exitCode: result.exitCode, defaultLogPath: existingLogPath)
    }

    static func repairAndStart(arguments: [String]) throws {
        guard installed else { throw AilyError.notInstalled }
        let safeArgs = safeAuthArguments(arguments)
        let result = try runLaunchdJob(prefix: "aily-repair", arguments: safeArgs, timeout: 180, stopWhenRunning: false)
        if result.timedOut {
            throw AilyError.failed(
                zh: "飞书 aily 重新登录超时，请重试。",
                en: "Feishu aily sign-in timed out. Try again.",
                detail: nil,
                logPath: existingLogPath
            )
        }
        if result.exitCode != 0 {
            throw parseStartupFailure(stdout: result.stdout, stderr: result.stderr, exitCode: result.exitCode, defaultLogPath: existingLogPath)
        }
        if status() == true { return }
        try set(true)
    }
}
