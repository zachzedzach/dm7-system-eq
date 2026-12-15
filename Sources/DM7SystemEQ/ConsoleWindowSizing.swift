import AppKit
import SwiftUI

@MainActor
final class ConsoleWindowSizing: ObservableObject {
    static let baseSize = NSSize(width: 1_056, height: 900)
    private static let frameKey = "dm7ConsoleWindowFrame"
    private static let originalKey = "dm7ConsoleOriginalFrame"

    private weak var window: NSWindow?
    private var observers: [NSObjectProtocol] = []
    private var isLiveResizing = false
    @Published private(set) var currentScale = 1.0

    deinit {
        for observer in observers { NotificationCenter.default.removeObserver(observer) }
    }

    func attach(_ window: NSWindow) {
        guard self.window !== window else { return }
        for observer in observers { NotificationCenter.default.removeObserver(observer) }
        observers.removeAll()
        self.window = window
        window.styleMask.insert(.resizable)
        window.aspectRatio = Self.baseSize
        window.minSize = NSSize(width: 600, height: 600 * Self.baseSize.height / Self.baseSize.width)
        window.standardWindowButton(.zoomButton)?.isEnabled = true

        let defaults = UserDefaults.standard
        if let saved = defaults.string(forKey: Self.frameKey) {
            let frame = NSRectFromString(saved)
            if frame.width >= 600, frame.height >= 500 {
                window.setFrame(visibleFrame(frame, for: window), display: true)
            }
        }
        if defaults.string(forKey: Self.originalKey) == nil {
            defaults.set(NSStringFromRect(window.frame), forKey: Self.originalKey)
        }
        saveFrame()
        for name in [NSWindow.willStartLiveResizeNotification, NSWindow.didResizeNotification,
                     NSWindow.didEndLiveResizeNotification, NSWindow.didMoveNotification] {
            observers.append(NotificationCenter.default.addObserver(
                forName: name, object: window, queue: .main
            ) { [weak self] notification in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    if notification.name == NSWindow.willStartLiveResizeNotification {
                        self.isLiveResizing = true
                    } else if notification.name == NSWindow.didEndLiveResizeNotification {
                        self.isLiveResizing = false
                        self.saveFrame()
                    } else if !self.isLiveResizing {
                        self.saveFrame()
                    }
                }
            })
        }
    }

    func setScale(_ scale: Double) {
        guard let window else { return }
        let size = NSSize(width: Self.baseSize.width * scale, height: Self.baseSize.height * scale)
        var frame = window.frame
        frame.origin.x = frame.midX - size.width / 2
        frame.origin.y = frame.midY - size.height / 2
        frame.size = size
        window.setFrame(visibleFrame(frame, for: window), display: true, animate: false)
        saveFrame()
    }

    func restoreOriginalSize() {
        guard let window, let saved = UserDefaults.standard.string(forKey: Self.originalKey) else { return }
        let original = NSRectFromString(saved)
        guard original.width >= 600, original.height >= 500 else { return }
        var frame = window.frame
        frame.origin.x = frame.midX - original.width / 2
        frame.origin.y = frame.midY - original.height / 2
        frame.size = original.size
        window.setFrame(visibleFrame(frame, for: window), display: true, animate: false)
        saveFrame()
    }

    private func visibleFrame(_ frame: NSRect, for window: NSWindow) -> NSRect {
        guard let screen = window.screen ?? NSScreen.main else { return frame }
        let area = screen.visibleFrame
        var result = frame
        let factor = min(1, area.width / max(1, frame.width), area.height / max(1, frame.height))
        result.size.width *= factor
        result.size.height *= factor
        result.origin.x = min(max(result.minX, area.minX), area.maxX - result.width)
        result.origin.y = min(max(result.minY, area.minY), area.maxY - result.height)
        return result
    }

    private func saveFrame() {
        guard let window else { return }
        UserDefaults.standard.set(NSStringFromRect(window.frame), forKey: Self.frameKey)
        currentScale = min(window.frame.width / Self.baseSize.width, window.frame.height / Self.baseSize.height)
    }
}

struct ConsoleWindowAccessor: NSViewRepresentable {
    let sizing: ConsoleWindowSizing

    func makeNSView(context: Context) -> WindowView { WindowView(sizing: sizing) }
    func updateNSView(_ view: WindowView, context: Context) {}

    final class WindowView: NSView {
        private weak var sizing: ConsoleWindowSizing?

        init(sizing: ConsoleWindowSizing) {
            self.sizing = sizing
            super.init(frame: .zero)
        }

        required init?(coder: NSCoder) { fatalError() }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let window { sizing?.attach(window) }
        }

        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }
}

struct ScaledConsoleView: View {
    @ObservedObject var audio: SystemEQController
    let sizing: ConsoleWindowSizing

    var body: some View {
        GeometryReader { geometry in
            let base = ConsoleWindowSizing.baseSize
            let scale = min(geometry.size.width / base.width, geometry.size.height / base.height)
            MainView(audio: audio)
                .frame(width: base.width, height: base.height)
                .scaleEffect(scale)
                .frame(width: geometry.size.width, height: geometry.size.height)
                .background(Color(red: 21/255, green: 23/255, blue: 27/255))
        }
        .ignoresSafeArea(.container, edges: .top)
        .background(ConsoleWindowAccessor(sizing: sizing).frame(width: 0, height: 0))
    }
}
