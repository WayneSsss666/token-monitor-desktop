import AppKit
import OSLog
import SwiftUI

extension Notification.Name {
    static let desktopUsageRefresh = Notification.Name("DesktopUsageRefresh")
}

private let support = FileManager.default.homeDirectoryForCurrentUser
    .appendingPathComponent("Library/Application Support/Token Monitor Desktop Companion", isDirectory: true)
private let snapshotFile = support.appendingPathComponent("snapshot.json")
private let defaultCardWidth: CGFloat = 344
private let cardHeight: CGFloat = 344

private struct Placement: Decodable {
    let left: Double
    let top: Double
    let width: CGFloat?
    let alignWithAirStats: Bool?
    let vendorAppPath: String?

    var cardWidth: CGFloat {
        guard let width, width.isFinite, width > 0 else { return defaultCardWidth }
        return width
    }

    static func load() -> Placement {
        let file = support.appendingPathComponent("placement.json")
        if let data = try? Data(contentsOf: file),
           let placement = try? JSONDecoder().decode(Placement.self, from: data) { return placement }
        return Placement(left: 16, top: 16, width: nil, alignWithAirStats: true, vendorAppPath: nil)
    }
}

private struct DesktopCard: View {
    let snapshot: WidgetSnapshot?
    let date: Date
    let width: CGFloat
    private let margin: CGFloat = 12

    var body: some View {
        ZStack {
            WidgetBackground()
            if let data = snapshot,
               Calendar.current.isDate(data.status.sourceUpdatedAt ?? data.generatedAt, inSameDayAs: date) {
                LargeDashboardWidgetView(
                    snapshot: data.selecting(.day), period: .day, page: .models, referenceDate: date,
                    selectedActivityDate: nil, quotaMode: .automatic, selectedQuotaProviderIDs: []
                )
                .environment(\.widgetVendorPalette, WidgetVendorPalette(styles: data.vendors))
                .padding(margin)
            } else {
                VStack(alignment: .leading) {
                    HStack {
                        Text(WidgetL10n.text("Models"))
                        Spacer()
                        Text("DAY").foregroundStyle(.tint)
                    }.font(.caption.weight(.semibold))
                    Spacer()
                    Text("等待本日数据").font(.subheadline.weight(.semibold))
                    Spacer()
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(margin)
            }
        }
        .frame(width: width, height: cardHeight)
        .clipShape(RoundedRectangle(cornerRadius: 27.88, style: .continuous))
        .environment(\.colorScheme, .dark)
    }
}

private final class DesktopWindow: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

@MainActor
private final class Monitor: NSObject, NSApplicationDelegate {
    private let logger = Logger(subsystem: "io.github.token-monitor-desktop.panel", category: "Refresh")
    private var window: DesktopWindow?
    private var host: NSHostingView<DesktopCard>?
    private var snapshot: WidgetSnapshot?
    private var timer: Timer?
    private var activity: NSObjectProtocol?
    private var panelWidth = Placement.load().cardWidth

    func applicationDidFinishLaunching(_ notification: Notification) {
        let rect = NSRect(x: 0, y: 0, width: panelWidth, height: cardHeight)
        let window = DesktopWindow(contentRect: rect, styleMask: [.borderless, .nonactivatingPanel],
                                   backing: .buffered, defer: false)
        window.title = "Token Monitor Dashboard"
        window.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopWindow)) + 1)
        window.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
        window.backgroundColor = .clear
        window.isOpaque = false
        window.hasShadow = false
        window.hidesOnDeactivate = false

        let view = NSHostingView(rootView: DesktopCard(snapshot: nil, date: Date(), width: panelWidth))
        let menu = NSMenu()
        menu.addItem(withTitle: "立即刷新", action: #selector(refreshNow), keyEquivalent: "").target = self
        menu.addItem(withTitle: "打开 Token Monitor", action: #selector(openTokenMonitor), keyEquivalent: "").target = self
        menu.addItem(.separator())
        menu.addItem(withTitle: "退出桌面面板", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        view.menu = menu
        window.contentView = view
        self.window = window
        host = view
        refresh(trigger: "start")
        place()
        window.orderFrontRegardless()

        activity = ProcessInfo.processInfo.beginActivity(
            options: [.userInitiatedAllowingIdleSystemSleep], reason: "Read the desktop data every minute"
        )
        let timer = Timer(timeInterval: 60, target: self, selector: #selector(tick), userInfo: nil, repeats: true)
        timer.tolerance = 1
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
        NSWorkspace.shared.notificationCenter.addObserver(
            self, selector: #selector(wake), name: NSWorkspace.didWakeNotification, object: nil
        )
        NotificationCenter.default.addObserver(
            self, selector: #selector(place), name: NSApplication.didChangeScreenParametersNotification, object: nil
        )
        NotificationCenter.default.addObserver(
            self, selector: #selector(refreshNow), name: .desktopUsageRefresh, object: nil
        )
    }

    func applicationWillTerminate(_ notification: Notification) {
        timer?.invalidate()
        if let activity { ProcessInfo.processInfo.endActivity(activity) }
    }

    @objc private func tick() { place(); refresh(trigger: "minute") }
    @objc private func wake() { refresh(trigger: "wake") }
    @objc private func refreshNow() { refresh(trigger: "manual") }
    @objc private func openTokenMonitor() {
        let app = Placement.load().vendorAppPath ?? "/Applications/Token Monitor.app"
        NSWorkspace.shared.open(URL(fileURLWithPath: app))
    }

    @objc private func place() {
        guard let window, let screen = NSScreen.screens.first else { return }
        let placement = Placement.load()
        let area = screen.visibleFrame
        let width = min(placement.cardWidth, area.width - 8)
        let left = max(area.minX + 4, min(area.minX + placement.left, area.maxX - width - 4))
        let bottom = max(area.minY + 4, area.maxY - placement.top - cardHeight)
        let fallback = NSRect(x: left, y: bottom, width: width, height: cardHeight)
        let aligned = placement.alignWithAirStats == false ? nil : frameBelowAirStats(primary: screen)
        let frame = aligned ?? fallback
        if panelWidth != frame.width {
            panelWidth = frame.width
            host?.rootView = DesktopCard(snapshot: snapshot, date: Date(), width: frame.width)
        }
        if window.frame != frame { window.setFrame(frame, display: true) }
    }

    private func frameBelowAirStats(primary: NSScreen) -> NSRect? {
        let matches = NSRunningApplication.runningApplications(withBundleIdentifier: "com.airstat.AirStats")
        guard let pid = matches.first?.processIdentifier,
              let windows = CGWindowListCopyWindowInfo(.optionOnScreenOnly, kCGNullWindowID) as? [[String: Any]]
        else { return nil }

        let level = Int(CGWindowLevelForKey(.desktopWindow)) + 1
        for window in windows {
            guard window[kCGWindowOwnerPID as String] as? Int == Int(pid),
                  window[kCGWindowLayer as String] as? Int == level,
                  let raw = window[kCGWindowBounds as String] as? [String: Any],
                  let bounds = CGRect(dictionaryRepresentation: raw as CFDictionary),
                  bounds.width >= 276 else { continue }
            let frame = NSRect(x: bounds.minX, y: primary.frame.maxY - bounds.maxY - 14 - cardHeight,
                               width: bounds.width, height: cardHeight)
            if NSScreen.screens.contains(where: { $0.visibleFrame.contains(frame) }) { return frame }
        }
        return nil
    }

    private func refresh(trigger: String) {
        let next = WidgetSnapshot.load(from: snapshotFile)
        if let next { snapshot = next }
        host?.rootView = DesktopCard(snapshot: snapshot, date: Date(), width: panelWidth)
        let models = snapshot?.periods[.day]?.models.count ?? 0
        let subscriptions = snapshot?.quota.count ?? 0
        let balance = snapshot?.quota.contains { $0.balance != nil } ?? false
        let timestamp = snapshot.map { ($0.status.sourceUpdatedAt ?? $0.generatedAt).ISO8601Format() } ?? "none"
        logger.notice("Refresh trigger=\(trigger, privacy: .public) source=\(next != nil) snapshot=\(timestamp, privacy: .public) models=\(models) subscriptions=\(subscriptions) balance=\(balance)")
    }
}

@main
struct DesktopUsageApplication {
    @MainActor static func main() throws {
        let app = NSApplication.shared
        #if PANEL_PREVIEW
        let arguments = CommandLine.arguments
        if arguments.count == 3 || arguments.count == 4 {
            let data = WidgetSnapshot.load(from: URL(fileURLWithPath: arguments[1]))
            let width = arguments.count == 4 ? Double(arguments[3]).map { CGFloat($0) } : nil
            let renderer = ImageRenderer(content: DesktopCard(snapshot: data, date: Date(), width: width ?? defaultCardWidth))
            renderer.scale = 2
            guard let image = renderer.nsImage,
                  let tiff = image.tiffRepresentation, let bitmap = NSBitmapImageRep(data: tiff),
                  let png = bitmap.representation(using: .png, properties: [:]) else {
                throw CocoaError(.fileWriteUnknown)
            }
            try png.write(to: URL(fileURLWithPath: arguments[2]))
            return
        }
        #endif
        app.setActivationPolicy(.accessory)
        let monitor = Monitor()
        app.delegate = monitor
        app.run()
        withExtendedLifetime(monitor) {}
    }
}
