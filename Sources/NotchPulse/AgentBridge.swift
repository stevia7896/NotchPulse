import AppKit
import Foundation

struct AgentAlertEvent: Equatable, Identifiable {
    let id = UUID()
    let agent: AgentKind
    let title: String
    let subtitle: String
    let timestamp: Date
    let targetApp: String

    init(
        agent: AgentKind,
        title: String,
        subtitle: String,
        timestamp: Date,
        targetApp: String = ""
    ) {
        self.agent = agent
        self.title = title
        self.subtitle = subtitle
        self.timestamp = timestamp
        self.targetApp = targetApp
    }

    enum AgentKind: String {
        case claude
        case codex
        case grok
        case antigravity
        case generic

        var displayName: String {
            switch self {
            case .claude: return "Claude Code"
            case .codex: return "Codex"
            case .grok: return "Grok Build"
            case .antigravity: return "Antigravity"
            case .generic: return "Agent"
            }
        }

        var targetAppLabel: String {
            switch self {
            case .antigravity: return "Antigravity"
            case .grok: return "Grok Build"
            case .claude, .codex, .generic: return "Ghostty"
            }
        }
    }
}

final class AgentBridge {
    static let socketPath = "/tmp/notchpulse.sock"
    private var serverFD: Int32 = -1
    private var isRunning = false
    private let queue = DispatchQueue(label: "com.notchpulse.agentbridge", qos: .utility)
    var onEvent: ((AgentAlertEvent) -> Void)?

    func start() {
        queue.async { [weak self] in
            self?.runServer()
        }
    }

    func stop() {
        isRunning = false
        if serverFD >= 0 {
            close(serverFD)
            serverFD = -1
        }
        unlink(Self.socketPath)
    }

    private func runServer() {
        unlink(Self.socketPath)

        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { return }
        serverFD = fd

        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        let pathBytes = Self.socketPath.utf8CString
        let maxLen = MemoryLayout.size(ofValue: addr.sun_path)
        guard pathBytes.count <= maxLen else {
            close(fd)
            return
        }
        withUnsafeMutablePointer(to: &addr.sun_path) { ptr in
            ptr.withMemoryRebound(to: CChar.self, capacity: maxLen) { dest in
                for i in 0..<pathBytes.count {
                    dest[i] = pathBytes[i]
                }
            }
        }

        let addrLen = socklen_t(MemoryLayout<sockaddr_un>.size)
        let bindRes = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                bind(fd, $0, addrLen)
            }
        }
        guard bindRes == 0 else {
            close(fd)
            return
        }

        chmod(Self.socketPath, 0o600)
        guard listen(fd, 16) == 0 else {
            close(fd)
            return
        }

        isRunning = true
        while isRunning {
            let clientFD = accept(fd, nil, nil)
            if clientFD < 0 { continue }

            var buffer = [UInt8](repeating: 0, count: 4096)
            let bytesRead = read(clientFD, &buffer, buffer.count)
            close(clientFD)

            guard bytesRead > 0 else { continue }
            let data = Data(buffer[0..<bytesRead])
            handlePayload(data)
        }
    }

    private func handlePayload(_ data: Data) {
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return }
        let agentStr = (obj["agent"] as? String ?? "claude").lowercased()
        let kind: AgentAlertEvent.AgentKind = {
            if agentStr.contains("antigravity") || agentStr.contains("agy") { return .antigravity }
            if agentStr.contains("grok") { return .grok }
            if agentStr.contains("codex") { return .codex }
            if agentStr.contains("claude") { return .claude }
            return .generic
        }()

        let eventType = (obj["event"] as? String ?? "done").lowercased()
        let project = (obj["project"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let message = (obj["message"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let targetApp = (obj["target"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() ?? ""

        let title: String
        if eventType.contains("wait") || eventType.contains("permission") || eventType.contains("input") || eventType.contains("ask") || eventType.contains("approval") {
            title = "\(kind.displayName) 等待确认"
        } else {
            title = "\(kind.displayName) 已完成"
        }

        let subtitle: String
        if !project.isEmpty && !message.isEmpty {
            subtitle = "\(project) · \(message)"
        } else if !project.isEmpty {
            subtitle = project
        } else if !message.isEmpty {
            subtitle = message
        } else {
            subtitle = ""
        }

        let alert = AgentAlertEvent(
            agent: kind,
            title: title,
            subtitle: subtitle,
            timestamp: Date(),
            targetApp: targetApp
        )
        DispatchQueue.main.async { [weak self] in
            self?.onEvent?(alert)
        }
    }

    static func focusApp(for alert: AgentAlertEvent) {
        if alert.targetApp == "ghostty" {
            focusGhostty()
            return
        }
        if alert.targetApp == "grok-build" {
            focusGrokBuild()
            return
        }
        switch alert.agent {
        case .antigravity:
            focusAntigravity()
        case .grok:
            focusGrokBuild()
        case .claude, .codex, .generic:
            focusGhostty()
        }
    }

    static func focusGrokBuild() {
        let appPath = "/Applications/Grok Build.app"
        // Match by bundleURL path rather than bundle ID because Grok Build shares Cursor's bundle ID.
        if let app = NSWorkspace.shared.runningApplications.first(where: { $0.bundleURL?.path == appPath }) {
            app.activate(options: [.activateAllWindows])
            return
        }
        let appURL = URL(fileURLWithPath: appPath)
        if FileManager.default.fileExists(atPath: appURL.path) {
            NSWorkspace.shared.openApplication(at: appURL, configuration: NSWorkspace.OpenConfiguration())
        }
    }

    static func focusAntigravity() {
        let bundleIDs = ["com.google.antigravity", "com.google.antigravity-ide"]
        for bid in bundleIDs {
            if let app = NSWorkspace.shared.runningApplications.first(where: { $0.bundleIdentifier == bid }) {
                app.activate(options: [.activateAllWindows])
                return
            }
        }
        for path in ["/Applications/Antigravity.app", "/Applications/Antigravity IDE.app"] {
            if FileManager.default.fileExists(atPath: path) {
                NSWorkspace.shared.openApplication(at: URL(fileURLWithPath: path), configuration: NSWorkspace.OpenConfiguration())
                return
            }
        }
    }

    static func focusGhostty() {
        let bundleIDs = ["com.mitchellh.ghostty"]
        for bid in bundleIDs {
            if let app = NSWorkspace.shared.runningApplications.first(where: { $0.bundleIdentifier == bid }) {
                app.activate(options: [.activateAllWindows])
                return
            }
            if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bid) {
                NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
                return
            }
        }
        let fallbackURL = URL(fileURLWithPath: "/Applications/Ghostty.app")
        if FileManager.default.fileExists(atPath: fallbackURL.path) {
            NSWorkspace.shared.openApplication(at: fallbackURL, configuration: NSWorkspace.OpenConfiguration())
        }
    }
}
