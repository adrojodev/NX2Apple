import AppKit
import SwiftUI
import Combine
import NXCore
import NXModel
import NXLauncher

// Fork addition (adrojodev/NX2Apple): the games added by hand are games of the library. Each entry of CustomAppStore has a
// LibraryGame of its own in GameLibrary.games (the same id), so everything the library does with a game works for it: its
// card, the hero and Play, the order, the search, the artwork panel, Rename, Remove, console mode. The entry stays the source of
// what the library cannot keep for it (the app's path, its arguments, the console it is from). They ride on the game in
// `launchOptions`, under keys no launch setting uses. Upstream files call in here in lines marked "fork: custom games".

extension LibraryGame {
    static let customPathKey = "fork.custom.path"
    static let customArgumentsKey = "fork.custom.arguments"
    static let customPlatformKey = "fork.custom.platform"

    /// The app or executable Play starts, for a game added by hand. nil for a game the launcher built.
    var customGamePath: String? { launchOptions[Self.customPathKey].flatMap { $0.isEmpty ? nil : $0 } }
    var isCustomGame: Bool { customGamePath != nil }
    /// Its app is there right now (a drive that is not connected: not ready, as a built game on that drive).
    var isCustomGameReady: Bool { customGamePath.map { CustomAppEntries.isLaunchable($0) } ?? false }
    var customGameArguments: [String] { CustomAppEntries.splitArguments(launchOptions[Self.customArgumentsKey] ?? "") }
    var customGamePlatform: String { launchOptions[Self.customPlatformKey] ?? "" }

    /// Not a Switch title ID (16 hex digits), so nothing of the launcher takes it for one.
    static func customTitleID(_ id: UUID) -> String { "FORKGAME-" + id.uuidString.prefix(8) }
}

/// Keeps the library's games and the entries in step, for the app's own library.
@MainActor enum CustomGameSync {
    private(set) static weak var library: GameLibrary?
    private static var cancellables: Set<AnyCancellable> = []
    private static var projected: Set<UUID> = []   // the entries seen as games of this library since it was attached
    private static var syncing = false

    /// GameLibrary.init calls this for the app's own library (never for a test's or the gallery's, which pass a file).
    nonisolated static func attachSoon(_ library: GameLibrary) {
        ForkDefaults.register()   // the app's own library is made once, as the app starts (CustomGameSession.swift)
        DispatchQueue.main.async { [weak library] in
            MainActor.assumeIsolated { if let library { attach(library) } }
        }
    }

    static func attach(_ library: GameLibrary, store: CustomAppStore = CustomGameCards.shared) {
        self.library = library
        projected = []
        cancellables = []
        sync(store: store)
        // a change of either side, once it has landed (a @Published sends before it changes)
        library.$games.dropFirst().receive(on: DispatchQueue.main).sink { _ in MainActor.assumeIsolated { sync(store: store) } }.store(in: &cancellables)
        store.$entries.dropFirst().receive(on: DispatchQueue.main).sink { _ in MainActor.assumeIsolated { sync(store: store) } }.store(in: &cancellables)
    }

    static func sync(store: CustomAppStore = CustomGameCards.shared) {
        guard let library, !syncing else { return }
        syncing = true
        defer { syncing = false }
        // a game of the library that was added by hand and has no entry (the entries' file is gone): the entry comes back
        for game in library.games where game.isCustomGame && store.entry(game.id) == nil && !projected.contains(game.id) {
            store.restore(CustomAppEntry(id: game.id, name: game.name, path: game.customGamePath ?? "", arguments: game.customGameArguments,
                                         lastOpened: game.lastPlayed, platform: game.customGamePlatform))
        }
        var seen: Set<UUID> = []
        for entry in store.entries {
            let existing = library.games.first { $0.id == entry.id }
            if existing == nil, projected.contains(entry.id) {   // it was a game of the library and is not any more: Remove from library
                store.remove(entry.id)
                continue
            }
            var game = existing ?? LibraryGame(id: entry.id, titleID: LibraryGame.customTitleID(entry.id), name: entry.name)
            if existing == nil { game.lastPlayed = entry.lastOpened }
            game.launchOptions[LibraryGame.customPathKey] = entry.path
            game.launchOptions[LibraryGame.customArgumentsKey] = entry.arguments.isEmpty ? nil : CustomAppEntries.joinArguments(entry.arguments)
            game.launchOptions[LibraryGame.customPlatformKey] = entry.platform.isEmpty ? nil : entry.platform
            if game.artwork.hero == nil, game.artwork.thumbnail == nil,
               game.artworkPath.isEmpty || !FileManager.default.fileExists(atPath: game.artworkPath),
               let card = defaultArtwork(for: entry, in: store.directory) {
                game.artworkPath = card
            }
            if game != existing {
                library.upsert(game)
                library.invalidateArtworkStates(for: game.id)
            }
            seen.insert(entry.id)
        }
        projected = seen
    }

    /// The picture of a game that has none chosen: its app's icon on a dark 16:9 card, written once beside the entries.
    static func defaultArtwork(for entry: CustomAppEntry, in directory: URL) -> String? {
        let folder = CustomAppEntries.artworkDirectory(in: directory)
        let file = folder.appendingPathComponent(entry.id.uuidString + "-card.png")
        if FileManager.default.fileExists(atPath: file.path) { return file.path }
        guard CustomAppEntries.isLaunchable(entry.path) else { return nil }
        let image = CustomAppConsoleArt.iconCard(NSWorkspace.shared.icon(forFile: entry.path))
        guard let tiff = image.tiffRepresentation, let bitmap = NSBitmapImageRep(data: tiff),
              let png = bitmap.representation(using: .png, properties: [:]) else { return nil }
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try png.write(to: file, options: .atomic)
            return file.path
        } catch { return nil }
    }

    /// Adds the apps as games and returns the first new game's id.
    @discardableResult static func add(paths: [String], store: CustomAppStore = CustomGameCards.shared) -> UUID? {
        let before = Set(store.entries.map(\.id))
        guard store.add(paths: paths) > 0 else { return nil }
        sync(store: store)
        let new = store.entries.first { !before.contains($0.id) }?.id
        if let new, let library, library.games.contains(where: { $0.id == new }) { library.selectedID = new }
        return new
    }
}

extension LauncherView {
    /// Play on a game added by hand: its app opens. False for a game the launcher built, which goes its own way.
    func playCustomGame(_ game: LibraryGame) -> Bool {
        guard game.isCustomGame else { return false }
        let name = game.displayName(loc.lang), code = loc.lang.code
        guard let path = game.customGamePath, CustomAppEntries.isLaunchable(path) else {
            CustomAppPrompts.notice(String(format: CustomAppText.string(.missingDetail, code: code), name, game.customGamePath ?? ""))
            return true
        }
        let library = library, id = game.id
        CustomAppLauncher.open(CustomAppEntry(id: id, name: name, path: path, arguments: game.customGameArguments)) { problem, pid in
            if let problem { CustomAppPrompts.notice(String(format: CustomAppText.string(.openFailed, code: code), name, problem)) }
            else { library.recordPlayed(id); if let pid { CustomGameSession.didStart(pid: pid) } }
        }
        return true
    }

    /// The Manage menu and the card's menu of a game added by hand: what makes sense for it, and nothing that builds, sends to
    /// an iPhone or deletes files. nil for a game the launcher built.
    func customGameManageItems(_ game: LibraryGame) -> [ManageItem]? {
        guard game.isCustomGame else { return nil }
        let code = loc.lang.code, id = game.id, store = CustomGameCards.shared
        func t(_ key: CustomAppText.Key) -> String { CustomAppText.string(key, code: code) }
        return [
            ManageItem(id: "custom.open", symbol: "play.fill", title: t(.open), enabled: game.isCustomGameReady) { _ = playCustomGame(game) },
            ManageItem(id: "custom.rename", symbol: "pencil", title: t(.rename), separatorBefore: true) { renaming = game },
            ManageItem(id: "custom.artwork", symbol: "photo", title: t(.artwork)) { page = .library; openArtwork(game) },
            ManageItem(id: "custom.platform", symbol: "gamecontroller", title: t(.platform)) {
                if let platform = CustomAppPrompts.text(title: t(.platform), message: t(.platformHelp), value: game.customGamePlatform,
                                                        ok: t(.save), cancel: t(.cancel)) {
                    store.setPlatform(platform, for: id)
                }
            },
            ManageItem(id: "custom.arguments", symbol: "terminal", title: t(.arguments)) {
                if let line = CustomAppPrompts.text(title: t(.arguments), message: t(.argumentsHelp),
                                                    value: CustomAppEntries.joinArguments(game.customGameArguments), ok: t(.save), cancel: t(.cancel)) {
                    store.setArguments(line, for: id)
                }
            },
            ManageItem(id: "custom.reveal", symbol: "folder", title: t(.reveal), enabled: game.isCustomGameReady) {
                if let path = game.customGamePath { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)]) }
            },
            ManageItem(id: "custom.remove", symbol: "trash", title: t(.remove), destructive: true, separatorBefore: true) { removing = game }
        ]
    }
}

/// The console a game added by hand is from ("Wii U"), among the hero's tags. Nothing for any other game.
struct CustomGamePlatformTag: SwiftUI.View {
    let game: LibraryGame
    var body: some SwiftUI.View {
        if !game.customGamePlatform.isEmpty { DSTag(game.customGamePlatform, emphasized: true) }
    }
}
