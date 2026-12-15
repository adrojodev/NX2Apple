import AppKit
import SwiftUI
import NXCore
import NXModel

// Fork addition (adrojodev/NX2Apple): the custom Mac app entries (CustomAppsShelf.swift) in console mode. They come after the
// library's games as tiles of their own, and Play opens the app. LiveConsoleDriver.swift calls the two functions here, in lines
// marked "fork: custom apps".

extension LiveConsoleDriver {
    static let customAppPrefix = "customapp."

    /// The entries whose app is on this Mac right now, as console games: ready, Mac only, no options of the engine.
    func customAppGames() -> [ConsoleGame] {
        let store = CustomAppsShelf.shared
        return store.entries.filter(store.isAvailable).map { entry in
            let picture = CustomAppConsoleArt.picture(for: entry)
            var game = ConsoleGame(id: Self.customAppPrefix + entry.id.uuidString, title: entry.name, version: "", platforms: [.mac],
                                   artwork: picture, status: .ready)
            game.icon = NSWorkspace.shared.icon(forFile: entry.path)
            game.hero = picture
            return game
        }
    }

    /// Opens the entry behind a console game. False for a game of the library, which the driver starts itself.
    func playCustomApp(_ gameID: String) -> Bool {
        guard gameID.hasPrefix(Self.customAppPrefix) else { return false }
        let store = CustomAppsShelf.shared
        guard let id = UUID(uuidString: String(gameID.dropFirst(Self.customAppPrefix.count))), let entry = store.entry(id),
              store.isAvailable(entry) else { return true }
        CustomAppLauncher.open(entry) { problem in
            if problem == nil { store.markOpened(id) } else { store.error = problem }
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
