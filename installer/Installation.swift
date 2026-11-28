import CryptoKit
import Darwin
import Foundation

struct InstallationError: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}

struct CommandResult {
    let status: Int32
    let data: Data
    var text: String { String(decoding: data, as: UTF8.self) }
}

enum SystemCommand {
    static func call(_ tool: String, _ arguments: [String],
                     environment: [String: String] = [:]) throws -> CommandResult {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: tool)
        process.arguments = arguments
        if !environment.isEmpty {
            process.environment = ProcessInfo.processInfo.environment.merging(environment) { _, value in value }
        }
        let stdout = Pipe()
        let stderr = Pipe()
        process.standardOutput = stdout
        process.standardError = stderr
        // The tools called here produce bounded diagnostics. Drain stderr
        // independently so the binary plist on stdout stays parseable.
        let errors = DispatchGroup()
        let errorReader = ErrorReader(stderr.fileHandleForReading)
        errors.enter()
        DispatchQueue.global().async {
            errorReader.read()
            errors.leave()
        }
        do {
            try process.run()
        } catch {
            try stdout.fileHandleForWriting.close()
            try stderr.fileHandleForWriting.close()
            errors.wait()
            throw error
        }
        let data = stdout.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        errors.wait()
        return CommandResult(status: process.terminationStatus,
                             data: process.terminationStatus == 0 ? data : data + errorReader.data)
    }

    @discardableResult
    static func require(_ tool: String, _ arguments: [String],
                        environment: [String: String] = [:]) throws -> Data {
        let result = try call(tool, arguments, environment: environment)
        guard result.status == 0 else {
            let name = URL(fileURLWithPath: tool).lastPathComponent
            throw InstallationError(message: "\(name) 失败（\(result.status)）\n\(result.text.trimmingCharacters(in: .whitespacesAndNewlines))")
        }
        return result.data
    }

    private final class ErrorReader: @unchecked Sendable {
        private let handle: FileHandle
        private(set) var data = Data()

        init(_ handle: FileHandle) { self.handle = handle }
        func read() { data = handle.readDataToEndOfFile() }
    }
}

struct Distribution: Decodable {
    let version: String
    let team: String
    let path: String
    let sha256: String
}

struct Installation {
    private let fm = FileManager.default
    private let resources: URL
    private let upstream: Distribution
    private let home = FileManager.default.homeDirectoryForCurrentUser
    private let title = "Token Monitor Desktop Companion"
    private let identifier = "io.github.token-monitor-desktop.panel"
    private var library: URL { home.appendingPathComponent("Library") }
    private var apps: URL { home.appendingPathComponent("Applications") }
    private var support: URL { library.appendingPathComponent("Application Support/\(title)") }
    private var vendorData: URL { library.appendingPathComponent("Application Support/Token Monitor") }
    private var panel: URL { apps.appendingPathComponent("\(title).app") }
    private var bundledPanel: URL { resources.appendingPathComponent("\(title).app") }
    private var image: URL { resources.appendingPathComponent(upstream.path) }
    private var agents: URL { library.appendingPathComponent("LaunchAgents") }
    private var domain: String { "gui/\(getuid())" }
    private let labels = ["io.github.token-monitor-desktop.feed", "io.github.token-monitor-desktop.collector",
                          "io.github.token-monitor-desktop.panel"]

    init(resources: URL) throws {
        self.resources = resources
        upstream = try JSONDecoder().decode(Distribution.self, from: Data(contentsOf: resources.appendingPathComponent("distribution.json")))
        guard upstream.path == URL(fileURLWithPath: upstream.path).lastPathComponent else {
            throw InstallationError(message: "官方镜像路径无效。")
        }
    }

    func checkPayload(progress: (String) -> Void) throws {
        progress("校验官方安装镜像")
        try checkImage()
        progress("校验预编译桌面面板")
        _ = try panelExecutable(bundledPanel)
        try SystemCommand.require("/usr/bin/codesign", ["--verify", "--strict", bundledPanel.path])
        guard fm.fileExists(atPath: resources.appendingPathComponent("agent/configure.cjs").path) else {
            throw InstallationError(message: "安装包缺少后台组件。")
        }
    }

    func install(progress: (String) -> Void) throws {
        try checkPayload(progress: progress)
        if exists(panel) || exists(support) {
            try upgrade(progress: progress)
            return
        }
        let jobs = labels.map { agents.appendingPathComponent($0 + ".plist") }
        guard !jobs.contains(where: exists) else {
            throw InstallationError(message: "存在同名后台任务，请先整理已有安装。")
        }

        progress("准备官方 Token Monitor")
        let vendor = try locateVendor()
        let binary = try validateVendor(vendor)
        let configuration = vendorData.appendingPathComponent("settings.json")
        try waitForSettings(configuration, vendor: vendor)
        let settings = try dictionary(configuration)
        guard (settings["hubMode"] as? String ?? "local") == "local",
              (settings["hubUrl"] as? String ?? "").isEmpty else {
            throw InstallationError(message: "Token Monitor 已连接其他同步端。请在原软件切回本机模式后重试。")
        }
        guard !exists(vendorData.appendingPathComponent("agent.pid")) else {
            throw InstallationError(message: "Token Monitor 已有后台采集器。请停用旧采集器后重试。")
        }

        progress("安装后台刷新与桌面面板")
        try fm.createDirectory(at: apps, withIntermediateDirectories: true)
        try fm.createDirectory(at: agents, withIntermediateDirectories: true)
        try fm.createDirectory(at: support, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        let env = environment(vendor: vendor)
        var loaded: [String] = []
        var made: [URL] = []
        var installedPanel = false
        var stoppedVendor = false
        var connected = false
        do {
            try fm.copyItem(at: resources.appendingPathComponent("agent"), to: support.appendingPathComponent("agent"))
            try writePrivate([
                "host": "127.0.0.1", "port": try localPort(), "secret": makeSecret(),
                "presentation": ["currencyCode": "USD", "currencyRate": 1, "locale": "auto"]
            ], file: support.appendingPathComponent("feed-config.json"))
            try writePrivate([
                "left": 16, "top": 16, "width": 344, "alignWithAirStats": true, "vendorAppPath": vendor.path
            ], file: support.appendingPathComponent("placement.json"))

            stoppedVendor = try stop(binary)
            try configure(binary, action: "connect", environment: env)
            connected = true
            try copyPanel(to: panel)
            installedPanel = true

            let commands = [[binary.path, support.appendingPathComponent("agent/feed.cjs").path],
                            [binary.path, support.appendingPathComponent("agent/launch.cjs").path],
                            ["/usr/bin/open", "-g", panel.path]]
            for index in labels.indices {
                let label = labels[index]
                var plist: [String: Any] = ["Label": label, "ProgramArguments": commands[index], "RunAtLoad": true]
                if index < 2 {
                    plist["EnvironmentVariables"] = env
                    plist["KeepAlive"] = true
                    plist["ThrottleInterval"] = 15
                }
                let file = jobs[index]
                try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
                    .write(to: file, options: .withoutOverwriting)
                made.append(file)
                try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
                try SystemCommand.require("/bin/launchctl", ["bootstrap", domain, file.path])
                loaded.append(label)
            }
        } catch {
            for label in loaded.reversed() { _ = try? SystemCommand.call("/bin/launchctl", ["bootout", "\(domain)/\(label)"]) }
            for file in made { try? fm.removeItem(at: file) }
            if installedPanel {
                _ = try? stop(panel.appendingPathComponent("Contents/MacOS/DesktopPanel"))
                try? fm.removeItem(at: panel)
            }
            do {
                if connected { try configure(binary, action: "restore", environment: env) }
                try fm.removeItem(at: support)
            } catch let rollback {
                throw InstallationError(message: "\(error.localizedDescription)\n恢复过程需要检查：\(rollback.localizedDescription)")
            }
            if stoppedVendor { _ = try? SystemCommand.call("/usr/bin/open", ["-g", vendor.path]) }
            throw error
        }
    }

    private func upgrade(progress: (String) -> Void) throws {
        guard exists(support.appendingPathComponent("previous-settings.json")),
              exists(support.appendingPathComponent("feed-config.json")) else {
            throw InstallationError(message: "检测到其他同名安装。请保留原配置并检查已有面板来源。")
        }
        let placement = try dictionary(support.appendingPathComponent("placement.json"))
        guard let path = placement["vendorAppPath"] as? String else {
            throw InstallationError(message: "已有安装缺少官方应用路径。")
        }
        _ = try validateVendor(URL(fileURLWithPath: path))
        let executable = try panelExecutable(panel)
        guard labels.allSatisfy({ exists(agents.appendingPathComponent($0 + ".plist")) }) else {
            throw InstallationError(message: "已有安装的后台服务记录不完整。")
        }
        progress("升级桌面面板")
        let previous = try temporaryDirectory(in: apps)
        defer { try? fm.removeItem(at: previous) }
        let saved = previous.appendingPathComponent(panel.lastPathComponent)
        _ = try stop(executable)
        do {
            try fm.moveItem(at: panel, to: saved)
            try copyPanel(to: panel)
            try SystemCommand.require("/usr/bin/open", ["-g", panel.path])
        } catch {
            if exists(saved) {
                if exists(panel) { try fm.removeItem(at: panel) }
                try fm.moveItem(at: saved, to: panel)
                _ = try? SystemCommand.call("/usr/bin/open", ["-g", panel.path])
            }
            throw error
        }
    }

    private func copyPanel(to destination: URL) throws {
        let staging = try temporaryDirectory(in: apps)
        defer { try? fm.removeItem(at: staging) }
        let app = staging.appendingPathComponent(destination.lastPathComponent)
        try SystemCommand.require("/usr/bin/ditto", [bundledPanel.path, app.path])
        _ = try panelExecutable(app)
        try SystemCommand.require("/usr/bin/codesign", ["--verify", "--strict", app.path])
        try fm.moveItem(at: app, to: destination)
    }

    private func locateVendor() throws -> URL {
        let global = URL(fileURLWithPath: "/Applications/Token Monitor.app")
        let local = apps.appendingPathComponent("Token Monitor.app")
        for candidate in [global, local] where exists(candidate) {
            if (try? validateVendor(candidate)) != nil { return candidate }
        }
        guard !exists(global), !exists(local) else {
            throw InstallationError(message: "检测到其他版本的 Token Monitor。这个安装包适配官方 \(upstream.version)，请在继续前确认现有安装。")
        }

        let output = try SystemCommand.require("/usr/bin/hdiutil", ["attach", "-readonly", "-nobrowse", "-plist", image.path])
        guard let plist = try PropertyListSerialization.propertyList(from: output, format: nil) as? [String: Any],
              let entities = plist["system-entities"] as? [[String: Any]] else {
            throw InstallationError(message: "无法读取官方镜像的挂载信息。")
        }
        let device = entities.first(where: { $0["mount-point"] != nil })?["dev-entry"] as? String
        defer {
            if let device { _ = try? SystemCommand.call("/usr/bin/hdiutil", ["detach", device]) }
        }
        guard let mounted = entities.compactMap({ $0["mount-point"] as? String })
            .map({ URL(fileURLWithPath: $0).appendingPathComponent("Token Monitor.app") }).first(where: exists) else {
            throw InstallationError(message: "镜像中找不到官方应用。")
        }
        _ = try validateVendor(mounted)
        try fm.createDirectory(at: apps, withIntermediateDirectories: true)
        let temp = try temporaryDirectory(in: apps)
        defer { try? fm.removeItem(at: temp) }
        let copy = temp.appendingPathComponent(local.lastPathComponent)
        try SystemCommand.require("/usr/bin/ditto", [mounted.path, copy.path])
        _ = try validateVendor(copy)
        try fm.moveItem(at: copy, to: local)
        return local
    }

    private func validateVendor(_ app: URL) throws -> URL {
        let info = try bundleInfo(app)
        guard info["CFBundleIdentifier"] as? String == "com.javis.tokenmonitor",
              info["CFBundleShortVersionString"] as? String == upstream.version,
              let executable = info["CFBundleExecutable"] as? String else {
            throw InstallationError(message: "官方应用版本或识别码不匹配。")
        }
        try SystemCommand.require("/usr/bin/codesign", ["--verify", "--deep", "--strict", app.path])
        // codesign -dv prints signing metadata to stderr even on success.
        let infoResult = try SystemCommand.call("/usr/bin/codesign", ["-v", "-R=anchor apple generic and certificate leaf[subject.OU] = \"\(upstream.team)\"", app.path])
        guard infoResult.status == 0 else { throw InstallationError(message: "官方应用的开发团队签名不匹配。") }
        return app.appendingPathComponent("Contents/MacOS/\(executable)")
    }

    private func panelExecutable(_ app: URL) throws -> URL {
        let info = try bundleInfo(app)
        guard info["CFBundleIdentifier"] as? String == identifier,
              info["CFBundleExecutable"] as? String == "DesktopPanel" else {
            throw InstallationError(message: "现有面板识别码不匹配。")
        }
        return app.appendingPathComponent("Contents/MacOS/DesktopPanel")
    }

    private func checkImage() throws {
        let file = try FileHandle(forReadingFrom: image)
        defer { try? file.close() }
        var digest = SHA256()
        while let bytes = try file.read(upToCount: 1 << 20), !bytes.isEmpty { digest.update(data: bytes) }
        let hash = digest.finalize().map { String(format: "%02x", $0) }.joined()
        guard hash == upstream.sha256 else { throw InstallationError(message: "官方镜像 SHA‑256 校验失败。") }
    }

    private func waitForSettings(_ url: URL, vendor: URL) throws {
        guard !exists(url) else { return }
        try SystemCommand.require("/usr/bin/open", ["-g", vendor.path])
        for _ in 0..<120 {
            if exists(url) { return }
            Thread.sleep(forTimeInterval: 0.25)
        }
        throw InstallationError(message: "官方应用尚未完成首次启动。请先打开 Token Monitor，处理系统提示后重试。")
    }

    private func stop(_ executable: URL) throws -> Bool {
        let current = try pids(executable)
        for pid in current { try SystemCommand.require("/bin/kill", ["-TERM", pid]) }
        for _ in 0..<50 {
            if try pids(executable).isEmpty { return !current.isEmpty }
            Thread.sleep(forTimeInterval: 0.1)
        }
        throw InstallationError(message: "应用未在预期时间内退出。")
    }

    private func pids(_ executable: URL) throws -> [String] {
        let result = try SystemCommand.call("/usr/bin/pgrep", ["-fx", NSRegularExpression.escapedPattern(for: executable.path)])
        return result.status == 0 ? result.text.split(whereSeparator: \.isWhitespace).map(String.init) : []
    }

    private func configure(_ binary: URL, action: String, environment: [String: String]) throws {
        try SystemCommand.require(binary.path, [support.appendingPathComponent("agent/configure.cjs").path, action],
                                  environment: environment)
    }

    private func environment(vendor: URL) -> [String: String] {
        ["ELECTRON_RUN_AS_NODE": "1", "TM_VENDOR_APP": vendor.path, "TM_DESKTOP_HOME": support.path,
         "TOKEN_MONITOR_SHARED_DIR": vendorData.path, "PATH": "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"]
    }

    private func exists(_ url: URL) -> Bool { fm.fileExists(atPath: url.path) }

    private func bundleInfo(_ app: URL) throws -> [String: Any] {
        guard let value = try PropertyListSerialization.propertyList(
            from: Data(contentsOf: app.appendingPathComponent("Contents/Info.plist")), format: nil
        ) as? [String: Any] else { throw InstallationError(message: "无法读取应用信息。") }
        return value
    }

    private func dictionary(_ file: URL) throws -> [String: Any] {
        guard let value = try JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any] else {
            throw InstallationError(message: "无法读取配置文件。")
        }
        return value
    }

    private func writePrivate(_ json: [String: Any], file: URL) throws {
        try JSONSerialization.data(withJSONObject: json, options: [.sortedKeys]).write(to: file, options: .withoutOverwriting)
        try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
    }

    private func temporaryDirectory(in parent: URL) throws -> URL {
        let directory = parent.appendingPathComponent(".token-monitor-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: directory, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        return directory
    }

    private func makeSecret() -> String {
        var random = SystemRandomNumberGenerator()
        return (0..<32).map { _ in String(format: "%02x", UInt8.random(in: 0...255, using: &random)) }.joined()
    }

    private func localPort() throws -> Int {
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else { throw InstallationError(message: "无法创建本机连接。") }
        defer { close(fd) }
        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_addr.s_addr = inet_addr("127.0.0.1")
        let size = socklen_t(MemoryLayout<sockaddr_in>.size)
        let bound = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { Darwin.bind(fd, $0, size) }
        }
        var length = size
        let read = withUnsafeMutablePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { getsockname(fd, $0, &length) }
        }
        guard bound == 0, read == 0, addr.sin_port != 0 else {
            throw InstallationError(message: "无法分配本机刷新端口。")
        }
        return Int(UInt16(bigEndian: addr.sin_port))
    }
}
