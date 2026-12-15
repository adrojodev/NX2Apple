import SwiftUI
import XCTest
@testable import NX2Apple
@testable import NXCore
@testable import NXModel
@testable import NXLauncher

/// Fork addition (adrojodev/NX2Apple): the added games' cards in the library's row are controller targets beside the library's
/// own cards, so a controller reaches them and comes back.
@MainActor final class CustomGameCardsTests: IsolatedDefaultsTestCase {
    private func settle() { RunLoop.main.run(until: Date().addingTimeInterval(0.4)) }

    func testTheControllerMovesFromTheLastGameOntoAnAddedGameAndBack() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("custom-game-cards-" + UUID().uuidString)
        let app = root.appendingPathComponent("Port.app")
        try FileManager.default.createDirectory(at: app.appendingPathComponent("Contents/MacOS"), withIntermediateDirectories: true)
        let store = CustomGameCards.shared
        XCTAssertTrue(store.directory.path.hasPrefix(FileManager.default.temporaryDirectory.path), "tests never use the player's list")
        store.add(paths: [app.path])
        let entry = try XCTUnwrap(store.entries.last)
        addTeardownBlock { MainActor.assumeIsolated { store.remove(entry.id) }; try? FileManager.default.removeItem(at: root) }

        let file = root.appendingPathComponent("library.json")
        let game = LibraryGame(titleID: "0100000000000000", name: "Example", inputs: ["base": ["/tmp/game.nsp"]])
        try JSONEncoder().encode([game]).write(to: file)
        let library = GameLibrary(file: file), stores = LauncherStores(defaults: testDefaults), pad = PadFocus()
        let window = OffscreenWindow(size: NSSize(width: 1257, height: 974))
        window.contentView = NSHostingView(rootView: LauncherView(stores: stores, library: library, performStartupChecks: false, padFocus: pad))
        window.orderFront(nil)
        addTeardownBlock { MainActor.assumeIsolated { window.orderOut(nil); window.contentView = nil; window.close() } }
        settle()

        let gameCard = "card." + game.id.uuidString, added = "customgame." + entry.id.uuidString
        let gameFrame = try XCTUnwrap(pad.frame(of: gameCard)), addedFrame = try XCTUnwrap(pad.frame(of: added))
        XCTAssertNotNil(pad.frame(of: "customgame.add"), "the Add game card is a target too")
        XCTAssertEqual(addedFrame.minY, gameFrame.minY, accuracy: 1, "the added game stands in the same row")
        XCTAssertGreaterThan(addedFrame.minX, gameFrame.maxX - 1, "after the library's game")
        XCTAssertEqual(addedFrame.size.width, gameFrame.size.width, accuracy: 1, "with a card of the same size")

        pad.show(default: gameCard)
        XCTAssertEqual(pad.focused, gameCard)
        pad.move(dx: 1, dy: 0)   // what right does on the library's last card (LauncherView.moveCardFocusWithPad)
        XCTAssertEqual(pad.focused, added)
        pad.horizontal(1); settle()
        XCTAssertEqual(pad.focused, "customgame.add", "right again: the Add game card")
        pad.horizontal(-1); settle()
        XCTAssertEqual(pad.focused, added)
        pad.horizontal(-1); settle()
        XCTAssertEqual(pad.focused, gameCard, "left from the first added game: back to the library's game")
    }
}
