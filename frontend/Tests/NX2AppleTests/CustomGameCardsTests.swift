import SwiftUI
import XCTest
@testable import NX2Apple
@testable import NXCore
@testable import NXModel
@testable import NXLauncher

/// Fork addition (adrojodev/NX2Apple): a game added by hand is a game of the library (CustomGameLibrary.swift). It has a card
/// like any other, it is ready to play, the controller reaches it, and removing it from the library forgets its entry.
@MainActor final class CustomGameCardsTests: IsolatedDefaultsTestCase {
    private func settle() { RunLoop.main.run(until: Date().addingTimeInterval(0.4)) }

    private func makeApp(in root: URL, _ name: String) throws -> String {
        let app = root.appendingPathComponent(name + ".app")
        try FileManager.default.createDirectory(at: app.appendingPathComponent("Contents/MacOS"), withIntermediateDirectories: true)
        return app.path
    }

    func testAnAddedGameIsAGameOfTheLibraryWithItsCardAndPlay() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("custom-game-cards-" + UUID().uuidString)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        let appPath = try makeApp(in: root, "Port")
        let store = CustomAppStore(directory: root.appendingPathComponent("store"))
        let file = root.appendingPathComponent("library.json")
        let built = LibraryGame(titleID: "0100000000000000", name: "Example", inputs: ["base": ["/tmp/game.nsp"]])
        try JSONEncoder().encode([built]).write(to: file)
        let library = GameLibrary(file: file)
        CustomGameSync.attach(library, store: store)

        let id = try XCTUnwrap(CustomGameSync.add(paths: [appPath], store: store))
        store.setPlatform("Wii U", for: id)
        store.setArguments("--fullscreen", for: id)
        settle()
        let game = try XCTUnwrap(library.games.first { $0.id == id })
        XCTAssertEqual(library.games.count, 2, "one game per entry, never a second one")
        XCTAssertEqual(game.name, "Port")
        XCTAssertTrue(game.isCustomGame)
        XCTAssertTrue(game.isReady)
        XCTAssertEqual(game.primary, .play, "the hero's button is Play")
        XCTAssertEqual(game.customGamePath, appPath)
        XCTAssertEqual(game.customGameArguments, ["--fullscreen"])
        XCTAssertEqual(game.customGamePlatform, "Wii U")
        XCTAssertEqual(game.revealTarget, appPath)
        XCTAssertEqual(library.selectedID, id, "the new game is the hero")
        let state = LibraryArtworkState(game)
        XCTAssertTrue(state.mac)
        XCTAssertNil(state.chipKey, "ready on this Mac: no Not built chip")
        XCTAssertFalse(game.artworkPath.isEmpty, "it has a picture from the start")
        XCTAssertFalse(built.isCustomGame)
        XCTAssertFalse(built.isReady, "a game the launcher has not built is not ready because of this")

        // the window: its card is a card of the library, beside the other game's, and the controller reaches it and the Add game card
        let stores = LauncherStores(defaults: testDefaults), pad = PadFocus()
        let window = OffscreenWindow(size: NSSize(width: 1257, height: 974))
        window.contentView = NSHostingView(rootView: LauncherView(stores: stores, library: library, performStartupChecks: false, padFocus: pad))
        window.orderFront(nil)
        addTeardownBlock { MainActor.assumeIsolated { window.orderOut(nil); window.contentView = nil; window.close() } }
        settle()
        let addedCard = "card." + id.uuidString, builtCard = "card." + built.id.uuidString
        let addedFrame = try XCTUnwrap(pad.frame(of: addedCard)), builtFrame = try XCTUnwrap(pad.frame(of: builtCard))
        let addFrame = try XCTUnwrap(pad.frame(of: CustomGameCards.padID), "the Add game card is a target too")
        XCTAssertEqual(addedFrame.minY, builtFrame.minY, accuracy: 1, "in the same row")
        XCTAssertEqual(addedFrame.size.width, builtFrame.size.width, accuracy: 1, "with a card of the same size")
        XCTAssertGreaterThan(addFrame.minX, max(addedFrame.maxX, builtFrame.maxX) - 1, "the Add game card comes last")
        pad.show(default: addedCard)
        XCTAssertEqual(pad.focused, addedCard)
        settle()
        XCTAssertEqual(library.selectedID, id, "the controller on its card makes it the hero's game")
        XCTAssertNotNil(pad.frame(of: "hero.play"), "with the hero's Play button")
        let last = addedFrame.minX > builtFrame.minX ? addedCard : builtCard
        pad.focused = last
        pad.move(dx: 1, dy: 0)   // what right does on the library's last card (LauncherView.moveCardFocusWithPad)
        XCTAssertEqual(pad.focused, CustomGameCards.padID)
        pad.horizontal(-1)
        XCTAssertEqual(pad.focused, last, "and left comes back")

        // Remove from library forgets the entry, and the app stays
        library.remove(id)
        settle()
        XCTAssertNil(store.entry(id))
        XCTAssertFalse(library.games.contains { $0.id == id }, "it does not come back")
        XCTAssertTrue(FileManager.default.fileExists(atPath: appPath))
    }

    func testAGameWhoseAppIsGoneIsNotReadyAndItsOptionsComeBackAfterAReset() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("custom-game-cards-" + UUID().uuidString)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        let appPath = try makeApp(in: root, "Port")
        let store = CustomAppStore(directory: root.appendingPathComponent("store"))
        let library = GameLibrary(file: root.appendingPathComponent("library.json"))
        CustomGameSync.attach(library, store: store)
        let id = try XCTUnwrap(CustomGameSync.add(paths: [appPath], store: store))
        library.resetLaunchOptions(for: id)   // Reset to defaults clears every launch option, the path among them
        settle()
        XCTAssertEqual(library.games.first { $0.id == id }?.customGamePath, appPath, "the entry puts it back")
        try FileManager.default.removeItem(atPath: appPath)
        let game = try XCTUnwrap(library.games.first { $0.id == id })
        XCTAssertTrue(game.isCustomGame)
        XCTAssertFalse(game.isReady)

        // a library that still has the game while the entries' file is gone gives the entry back
        let fresh = CustomAppStore(directory: root.appendingPathComponent("other-store"))
        CustomGameSync.attach(library, store: fresh)
        XCTAssertEqual(fresh.entry(id)?.path, appPath)
        XCTAssertEqual(library.games.filter { $0.id == id }.count, 1)
    }
}
