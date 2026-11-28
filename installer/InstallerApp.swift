import AppKit

@MainActor
final class InstallerWindow: NSObject, NSApplicationDelegate {
    private var window: NSWindow?
    private let status = NSTextField(wrappingLabelWithString: "安装到当前用户，桌面面板会随登录启动。")
    private let spinner = NSProgressIndicator()
    private lazy var action = NSButton(title: "安装", target: self, action: #selector(start))
    private var completed = false

    func applicationDidFinishLaunching(_ notification: Notification) {
        let title = NSTextField(labelWithString: "安装桌面用量面板")
        title.font = .systemFont(ofSize: 25, weight: .semibold)
        let subtitle = NSTextField(wrappingLabelWithString: "包含官方 Token Monitor、桌面面板和后台刷新。")
        subtitle.font = .systemFont(ofSize: 13)
        subtitle.textColor = .secondaryLabelColor
        status.font = .systemFont(ofSize: 12)
        status.textColor = .secondaryLabelColor
        status.maximumNumberOfLines = 5

        spinner.style = .spinning
        spinner.controlSize = .small
        spinner.isDisplayedWhenStopped = false
        action.keyEquivalent = "\r"
        let footer = NSStackView(views: [spinner, NSView(), action])
        footer.orientation = .horizontal
        footer.alignment = .centerY
        footer.spacing = 8
        footer.widthAnchor.constraint(greaterThanOrEqualToConstant: 382).isActive = true

        let stack = NSStackView(views: [title, subtitle, status, footer])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 14
        stack.translatesAutoresizingMaskIntoConstraints = false
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 434, height: 226),
                         styleMask: [.titled, .closable], backing: .buffered, defer: false)
        w.title = "Token Monitor Desktop Companion"
        w.isReleasedWhenClosed = false
        w.contentView?.addSubview(stack)
        if let contentView = w.contentView {
            NSLayoutConstraint.activate([
                stack.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 26),
                stack.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -26),
                stack.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 24),
                subtitle.widthAnchor.constraint(equalTo: stack.widthAnchor),
                status.widthAnchor.constraint(equalTo: stack.widthAnchor)
            ])
        }
        window = w
        w.center()
        w.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { action.isEnabled }

    @objc private func start() {
        if completed { NSApp.terminate(nil); return }
        guard let resources = Bundle.main.resourceURL else { return }
        action.isEnabled = false
        status.stringValue = "正在准备安装"
        spinner.startAnimation(nil)
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let result = Result {
                try Installation(resources: resources).install { message in
                    DispatchQueue.main.async { self?.status.stringValue = message }
                }
            }
            DispatchQueue.main.async { self?.finish(result) }
        }
    }

    private func finish(_ result: Result<Void, Error>) {
        spinner.stopAnimation(nil)
        action.isEnabled = true
        switch result {
        case .success:
            status.stringValue = "安装完成。面板和后台刷新已加入登录启动。"
            completed = true
            action.title = "完成"
        case .failure(let error):
            status.stringValue = error.localizedDescription
            action.title = "重试"
        }
    }
}

@main
struct InstallerApplication {
    @MainActor static func main() {
        if CommandLine.arguments.contains("--check-payload"), let resources = Bundle.main.resourceURL {
            do {
                try Installation(resources: resources).checkPayload { print($0) }
                print("Installable payload validated")
            } catch {
                fputs(error.localizedDescription + "\n", stderr)
                exit(1)
            }
            return
        }
        let app = NSApplication.shared
        app.setActivationPolicy(.regular)
        let delegate = InstallerWindow()
        app.delegate = delegate
        app.run()
        withExtendedLifetime(delegate) {}
    }
}
