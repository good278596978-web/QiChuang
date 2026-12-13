import SwiftUI
import AppKit

@MainActor final class AppLifecycle: NSObject, NSApplicationDelegate {
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
}

// Keep SwiftUI's existing window delegate for all events except a user close.
private final class MainWindowDelegate: NSObject, NSWindowDelegate {
    weak var original: NSWindowDelegate?

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        NSApp.hide(nil)
        return false
    }

    override func responds(to selector: Selector!) -> Bool {
        super.responds(to:selector) || original?.responds(to:selector) == true
    }

    override func forwardingTarget(for selector: Selector!) -> Any? {
        original?.responds(to:selector) == true ? original : super.forwardingTarget(for:selector)
    }
}

struct BackgroundOnClose: NSViewRepresentable {
    final class Attachment: NSView {
        private let bridge = MainWindowDelegate()
        override func viewWillMove(toWindow newWindow: NSWindow?) {
            if let old = window, old.delegate === bridge {
                old.delegate = bridge.original
            }
            super.viewWillMove(toWindow:newWindow)
        }
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard let window, window.delegate !== bridge else { return }
            bridge.original = window.delegate
            window.delegate = bridge
        }
    }
    func makeNSView(context:Context) -> Attachment { Attachment() }
    func updateNSView(_ nsView: Attachment, context: Context) {}
}
