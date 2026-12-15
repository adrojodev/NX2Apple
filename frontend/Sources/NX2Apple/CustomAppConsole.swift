import AppKit
import SwiftUI
import NXCore
import NXModel

// Fork addition (adrojodev/NX2Apple): the games added by hand in console mode. They are games of the library
// (CustomGameLibrary.swift), so the console lists them itself. Play opens the app: LiveConsoleDriver.swift calls in here, in the
// line marked "fork: custom games".

extension LiveConsoleDriver {
    /// Play on a game added by hand: its app opens, with none of the engine's start (no cloud check, no launch overlay).
    /// False for a game the launcher built, which the driver starts itself.
    func playCustomApp(_ gameID: String) -> Bool {
        guard let game = libraryGame(gameID), game.isCustomGame else { return false }
        guard let path = game.customGamePath, CustomAppEntries.isLaunchable(path) else { return true }
        let library = library, id = game.id
        CustomAppLauncher.open(CustomAppEntry(id: id, name: game.name, path: path, arguments: game.customGameArguments)) { problem, pid in
            if problem == nil { library.recordPlayed(id); if let pid { CustomGameSession.didStart(pid: pid) } }
        }
        return true
    }
}

/// A tile's picture for an entry: the chosen artwork, or the app's icon centred on a dark 16:9 card (an icon stretched over a
/// tile would be a blur). Kept per entry and file, so a refresh of the console draws nothing again.
@MainActor enum CustomAppConsoleArt {
    private static var cache: [String: NSImage] = [:]

    static func picture(for entry: CustomAppEntry) -> NSImage? {
        let key = entry.id.uuidString + "|" + entry.artworkPath + "|" + entry.path
        if let cached = cache[key] { return cached }
        let image: NSImage?
        if !entry.artworkPath.isEmpty, let chosen = NSImage(contentsOfFile: entry.artworkPath) { image = chosen }
        else { image = iconCard(NSWorkspace.shared.icon(forFile: entry.path)) }
        if let image { cache[key] = image }
        return image
    }

    static func iconCard(_ icon: NSImage, size: NSSize = NSSize(width: 1280, height: 720)) -> NSImage {
        NSImage(size: size, flipped: false) { rect in
            NSGradient(starting: NSColor(calibratedWhite: 0.16, alpha: 1), ending: NSColor(calibratedWhite: 0.07, alpha: 1))?
                .draw(in: rect, angle: -90)
            let side = rect.height * 0.56
            icon.draw(in: NSRect(x: rect.midX - side / 2, y: rect.midY - side / 2, width: side, height: side),
                      from: .zero, operation: .sourceOver, fraction: 1)
            return true
        }
    }
}
