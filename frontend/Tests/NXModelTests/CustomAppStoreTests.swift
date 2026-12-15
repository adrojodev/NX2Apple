import XCTest
@testable import NXModel
@testable import NXCore

/// Fork addition (adrojodev/NX2Apple): `CustomAppStore` in a temporary folder, without SwiftUI.
@MainActor final class CustomAppStoreTests: XCTestCase {
    private var temporary: URL!
    private var directory: URL { temporary.appendingPathComponent("store") }

    override func setUpWithError() throws {
        temporary = FileManager.default.temporaryDirectory.appendingPathComponent("custom-app-store-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: temporary, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: temporary) }

    private func makeApp(_ name: String) throws -> String {
        let app = temporary.appendingPathComponent(name + ".app")
        try FileManager.default.createDirectory(at: app.appendingPathComponent("Contents/MacOS"), withIntermediateDirectories: true)
        return app.path
    }

    func testAddedEntriesAreSavedAndReadByANewStore() throws {
        let store = CustomAppStore(directory: directory)
        XCTAssertEqual(store.add(paths: [try makeApp("Wind Waker"), try makeApp("Other")]), 2)
        XCTAssertEqual(store.add(paths: [try makeApp("Wind Waker")]), 0)
        XCTAssertEqual(CustomAppStore(directory: directory).entries.map(\.name), ["Wind Waker", "Other"])
    }

    func testRenameArgumentsAndOpenedAreKept() throws {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let store = CustomAppStore(directory: directory, now: { now })
        store.add(paths: [try makeApp("Port")])
        let id = try XCTUnwrap(store.entries.first?.id)
        store.rename(id, to: "  The Wind Waker ")
        store.setArguments("--fullscreen \"a b\"", for: id)
        store.markOpened(id)
        store.setPlatform(" Wii U ", for: id)
        let saved = try XCTUnwrap(CustomAppStore(directory: directory).entry(id))
        XCTAssertEqual(saved.name, "The Wind Waker")
        XCTAssertEqual(saved.arguments, ["--fullscreen", "a b"])
        XCTAssertEqual(saved.lastOpened, now)
        XCTAssertEqual(saved.platform, "Wii U")
        store.rename(id, to: "   ")
        XCTAssertEqual(store.entry(id)?.name, "Port", "an empty name goes back to the app's own")
    }

    func testArtworkIsCopiedAndRemovedWithTheEntryButTheAppStays() throws {
        let app = try makeApp("Port")
        let picture = temporary.appendingPathComponent("cover.PNG")
        try Data("png".utf8).write(to: picture)
        let store = CustomAppStore(directory: directory)
        store.add(paths: [app])
        let id = try XCTUnwrap(store.entries.first?.id)
        store.setArtwork(from: picture, for: id)
        let copy = try XCTUnwrap(store.entry(id)?.artworkPath)
        XCTAssertTrue(copy.hasPrefix(CustomAppEntries.artworkDirectory(in: directory).path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: copy))
        store.remove(id)
        XCTAssertTrue(store.entries.isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: copy))
        XCTAssertTrue(FileManager.default.fileExists(atPath: picture.path), "the original picture is the player's")
        XCTAssertTrue(FileManager.default.fileExists(atPath: app), "removing an entry never deletes the app")
    }

    func testAnEntryWhoseAppIsGoneIsNotAvailable() throws {
        let app = try makeApp("Port")
        let store = CustomAppStore(directory: directory)
        store.add(paths: [app])
        let entry = try XCTUnwrap(store.entries.first)
        XCTAssertTrue(store.isAvailable(entry))
        try FileManager.default.removeItem(atPath: app)
        XCTAssertFalse(store.isAvailable(entry))
    }
}
