import XCTest
@testable import NXCore

/// Fork addition (adrojodev/NX2Apple): the rules of the custom Mac app entries (CustomAppEntry.swift).
final class CustomAppEntriesTests: XCTestCase {
    private var temporary: URL!

    override func setUpWithError() throws {
        temporary = FileManager.default.temporaryDirectory.appendingPathComponent("custom-app-entries-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: temporary, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: temporary) }

    private func makeApp(_ name: String) throws -> String {
        let app = temporary.appendingPathComponent(name + ".app")
        try FileManager.default.createDirectory(at: app.appendingPathComponent("Contents/MacOS"), withIntermediateDirectories: true)
        return app.path
    }

    func testDefaultNameDropsTheAppExtension() {
        XCTAssertEqual(CustomAppEntries.defaultName(forPath: "/Applications/The Wind Waker.app"), "The Wind Waker")
        XCTAssertEqual(CustomAppEntries.defaultName(forPath: "/usr/local/bin/dusk"), "dusk")
    }

    func testAnAppBundleAndAnExecutableAreLaunchableAndAPlainFileIsNot() throws {
        let app = try makeApp("Port")
        let tool = temporary.appendingPathComponent("tool")
        try Data("#!/bin/sh\n".utf8).write(to: tool)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: tool.path)
        let text = temporary.appendingPathComponent("notes.txt")
        try Data("x".utf8).write(to: text)
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: text.path)
        XCTAssertTrue(CustomAppEntries.isLaunchable(app))
        XCTAssertTrue(CustomAppEntries.isLaunchable(tool.path))
        XCTAssertFalse(CustomAppEntries.isLaunchable(text.path))
        XCTAssertFalse(CustomAppEntries.isLaunchable(temporary.path), "a folder that is not an app")
        XCTAssertFalse(CustomAppEntries.isLaunchable(temporary.appendingPathComponent("gone.app").path))
    }

    func testAddingSkipsDuplicatesAndWhatCannotLaunch() throws {
        let app = try makeApp("Port")
        let first = CustomAppEntries.adding([app, app + "/", temporary.appendingPathComponent("gone.app").path], to: [])
        XCTAssertEqual(first.map(\.name), ["Port"])
        XCTAssertEqual(CustomAppEntries.adding([app], to: first), first)
    }

    func testEntriesSurviveASaveAndALoad() throws {
        let opened = Date(timeIntervalSince1970: 1_800_000_000)
        let entries = [CustomAppEntry(name: "Wind Waker", path: "/Applications/WW.app", arguments: ["--fullscreen", "a b"],
                                      artworkPath: "/tmp/a.png", lastOpened: opened)]
        try CustomAppEntries.save(entries, to: temporary)
        XCTAssertEqual(CustomAppEntries.load(from: temporary), entries)
    }

    func testAMissingOrBrokenFileIsAnEmptyList() throws {
        XCTAssertEqual(CustomAppEntries.load(from: temporary), [])
        try Data("not json".utf8).write(to: CustomAppEntries.file(in: temporary))
        XCTAssertEqual(CustomAppEntries.load(from: temporary), [])
    }

    func testAnEntryWithOnlyAPathDecodes() throws {
        try Data(#"[{"path":"/Applications/The Wind Waker.app"}]"#.utf8).write(to: CustomAppEntries.file(in: temporary))
        let loaded = CustomAppEntries.load(from: temporary)
        XCTAssertEqual(loaded.map(\.name), ["The Wind Waker"])
        XCTAssertEqual(loaded.first?.arguments, [])
    }

    func testArgumentsSplitLikeAShellAndJoinBack() {
        XCTAssertEqual(CustomAppEntries.splitArguments("  --fullscreen  --rom \"My Game.iso\" 'a b' c\\ d \"\" "),
                       ["--fullscreen", "--rom", "My Game.iso", "a b", "c d", ""])
        XCTAssertEqual(CustomAppEntries.splitArguments(""), [])
        for arguments in [["--fullscreen"], ["a b", "", "say \"hi\"", "back\\slash"], []] {
            XCTAssertEqual(CustomAppEntries.splitArguments(CustomAppEntries.joinArguments(arguments)), arguments)
        }
    }
}
