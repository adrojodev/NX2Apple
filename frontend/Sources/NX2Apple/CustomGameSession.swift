import AppKit
import ApplicationServices

// Fork addition (adrojodev/NX2Apple): the launcher as a console that is always on the big screen.
//   - It starts in console mode, which is full screen, unless the player switched "Start in console mode" off (ForkDefaults).
//   - A game added by hand goes full screen when it opens, as a built game does in console mode (CustomGameFullScreen).
//   - When a game quits, the launcher is not only the active app again: the screen goes back to its full screen Space
//     (ForkSpaceReturn). A game in full screen has a Space of its own, and macOS often lands on the desktop when that Space closes.
// Upstream files call in here in lines marked "fork:".

enum ForkDefaults {
    /// The fork's own defaults, under the player's choices: a setting changed in Settings wins.
    static func register() {
        UserDefaults.standard.register(defaults: [ConsolePrompt.startKey: true])
    }
}

/// After a game quit: makes sure the launcher's window is on the Space the player sees.
@MainActor enum ForkSpaceReturn {
    private static var generation = 0

    /// `ReturnAfterPlay.bringForward` has just activated the launcher. While the game's Space is still closing that can leave the
    /// launcher active on a Space that is not shown, so it is checked a few times and, when its window is elsewhere, asked for the
    /// way the Dock asks: opening the running app switches to the Space of its window, which activating an active app does not.
    static func ensureVisible(delays: [TimeInterval] = [0.35, 0.9, 1.8, 3.0]) {
        guard NSClassFromString("XCTestCase") == nil else { return }   // a test's process is not an app to reopen
        generation &+= 1
        let current = generation
        for delay in delays {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
                guard current == generation, let window = NSApp.windows.first(where: { $0.canBecomeMain }) else { return }
                if window.isOnActiveSpace, NSApp.isActive { window.makeKeyAndOrderFront(nil); return }
                let configuration = NSWorkspace.OpenConfiguration()
                configuration.activates = true
                NSWorkspace.shared.openApplication(at: Bundle.main.bundleURL, configuration: configuration) { _, _ in
                    DispatchQueue.main.async {
                        NSApp.activate(ignoringOtherApps: true)
                        window.makeKeyAndOrderFront(nil)
                    }
                }
            }
        }
    }

    /// A game the launcher opened took the front: nothing of an earlier return may pull the launcher over it.
    static func cancel() { generation &+= 1 }
}

/// A game added by hand, from its start to its end: full screen when it opens, the launcher back when it quits.
@MainActor enum CustomGameSession {
    static func didStart(pid: Int32, onQuit: @escaping () -> Void = {}) {
        ForkSpaceReturn.cancel()
        GameReturnWatcher.shared.didStart(pid: pid, onQuit: onQuit)   // the launcher's own watcher and its Settings switch
        CustomGameFullScreen.request(pid: pid)
    }

    /// A plain executable is not an app the workspace reports: its process says when it ends.
    static func processEnded(pid: Int32) { GameReturnWatcher.shared.quit(pid: pid) }
}

/// Puts another app's window in full screen through the accessibility interface, the one way macOS offers for a window that is
/// not ours. It needs the player's permission (System Settings > Privacy & Security > Accessibility), asked for once. A game
/// that goes full screen on its own is left alone.
@MainActor enum CustomGameFullScreen {
    private static var asked = false
    private static let attribute = "AXFullScreen" as CFString

    static var permitted: Bool { AXIsProcessTrusted() }

    /// Watches the game for a while after it opened. A game that fills a screen on its own needs nothing (and no permission is
    /// asked for). One that stays in a window is put in full screen, or, without the permission, the system asks for it once.
    static func request(pid: Int32, attempts: Int = 24, interval: TimeInterval = 0.75) {
        poll(pid: pid, left: attempts, total: attempts, interval: interval, set: false)
    }

    private static func poll(pid: Int32, left: Int, total: Int, interval: TimeInterval, set: Bool) {
        guard left > 0, let app = NSRunningApplication(processIdentifier: pid), !app.isTerminated else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + interval) {
            if fillsAScreen(pid: pid) { return }
            var didSet = set
            let waited = total - left
            if permitted {
                switch state(pid: pid) {
                case .fullScreen: return
                case .windowed(let window):
                    // once the window has had a moment to settle, and again only if it is still not full screen much later
                    if waited >= 2, !set || waited % 8 == 0 { AXUIElementSetAttributeValue(window, attribute, kCFBooleanTrue); didSet = true }
                case .noWindow: break
                }
            } else if waited >= 8, !asked {   // six seconds in a window: the system's own question, once per start of the launcher
                asked = true
                _ = AXIsProcessTrustedWithOptions([kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary)
            }
            poll(pid: pid, left: left - 1, total: total, interval: interval, set: didSet)
        }
    }

    /// The game has a window as large as a screen. Read from the window list, which needs no permission.
    static func fillsAScreen(pid: Int32) -> Bool {
        let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        let screens = NSScreen.screens.map(\.frame.size)
        return list.contains { window in
            guard (window[kCGWindowOwnerPID as String] as? Int32) == pid, (window[kCGWindowLayer as String] as? Int) == 0,
                  let bounds = window[kCGWindowBounds as String] as? [String: CGFloat],
                  let width = bounds["Width"], let height = bounds["Height"] else { return false }
            return screens.contains { abs($0.width - width) <= 2 && abs($0.height - height) <= 2 }
        }
    }

    private enum State { case noWindow, windowed(AXUIElement), fullScreen }

    private static func state(pid: Int32) -> State {
        let app = AXUIElementCreateApplication(pid)
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(app, kAXWindowsAttribute as CFString, &value) == .success,
              let windows = value as? [AXUIElement], !windows.isEmpty else { return .noWindow }
        var candidate: AXUIElement?
        for window in windows {
            var full: CFTypeRef?
            guard AXUIElementCopyAttributeValue(window, attribute, &full) == .success else { continue }   // a window that cannot be full screen
            if (full as? Bool) == true { return .fullScreen }
            var settable: DarwinBoolean = false
            if AXUIElementIsAttributeSettable(window, attribute, &settable) == .success, settable.boolValue, candidate == nil { candidate = window }
        }
        return candidate.map { .windowed($0) } ?? .noWindow
    }
}
