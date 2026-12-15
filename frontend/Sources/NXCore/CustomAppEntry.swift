import Foundation

// Fork addition (adrojodev/NX2Apple): custom library entries for games that do not come from a Switch package, such as a
// native Mac port of a game of another console. The library shows them as games, beside the ones it built. Everything of the feature lives in files named CustomApp*, so a sync with
// LNPANDY/NX2Apple touches almost nothing of it. The hooks in upstream files are single lines marked "fork: custom apps".

/// One entry the player added by hand: an app bundle or an executable on this Mac, with the name and artwork they chose.
package struct CustomAppEntry: Codable, Identifiable, Equatable {
    package var id: UUID
    package var name: String
    /// The `.app` bundle or the executable file.
    package var path: String
    /// Passed to the app at launch.
    package var arguments: [String]
    /// A picture in the entries' artwork folder, "" for the app's own icon.
    package var artworkPath: String
    package var lastOpened: Date?
    /// The console the game is from ("Wii U", "GameCube"), shown on its card. "" for none.
    package var platform: String

    package init(id: UUID = UUID(), name: String, path: String, arguments: [String] = [], artworkPath: String = "", lastOpened: Date? = nil,
                 platform: String = "") {
        self.id = id
        self.name = name
        self.path = path
        self.arguments = arguments
        self.artworkPath = artworkPath
        self.lastOpened = lastOpened
        self.platform = platform
    }

    package init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        path = try c.decode(String.self, forKey: .path)
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? CustomAppEntries.defaultName(forPath: path)
        arguments = try c.decodeIfPresent([String].self, forKey: .arguments) ?? []
        artworkPath = try c.decodeIfPresent(String.self, forKey: .artworkPath) ?? ""
        lastOpened = try c.decodeIfPresent(Date.self, forKey: .lastOpened)
        platform = try c.decodeIfPresent(String.self, forKey: .platform) ?? ""
    }

    package var isBundle: Bool { path.lowercased().hasSuffix(".app") }
}

/// The file of the entries and the rules around it. Pure Foundation, tested in NXCoreTests.
package enum CustomAppEntries {
    /// `~/Library/Application Support/NX2Apple/custom-apps`: `entries.json` and the `artwork` folder.
    package static func defaultDirectory(home: String = NSHomeDirectory()) -> URL {
        URL(fileURLWithPath: home + "/Library/Application Support/NX2Apple/custom-apps", isDirectory: true)
    }

    package static func file(in directory: URL) -> URL { directory.appendingPathComponent("entries.json") }
    package static func artworkDirectory(in directory: URL) -> URL { directory.appendingPathComponent("artwork", isDirectory: true) }

    /// The saved entries. A missing or unreadable file is an empty list: the file is the player's own short list, never fatal.
    package static func load(from directory: URL) -> [CustomAppEntry] {
        guard let data = try? Data(contentsOf: file(in: directory)) else { return [] }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return (try? decoder.decode([CustomAppEntry].self, from: data)) ?? []
    }

    package static func save(_ entries: [CustomAppEntry], to directory: URL) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(entries).write(to: file(in: directory), options: .atomic)
    }

    /// "The Wind Waker" for `/Applications/The Wind Waker.app`.
    package static func defaultName(forPath path: String) -> String {
        let last = URL(fileURLWithPath: path).lastPathComponent
        return last.lowercased().hasSuffix(".app") ? String(last.dropLast(4)) : last
    }

    /// An app bundle, or a file the user may execute.
    package static func isLaunchable(_ path: String, fileManager: FileManager = .default) -> Bool {
        var isDirectory: ObjCBool = false
        guard fileManager.fileExists(atPath: path, isDirectory: &isDirectory) else { return false }
        if isDirectory.boolValue { return path.lowercased().hasSuffix(".app") }
        return fileManager.isExecutableFile(atPath: path)
    }

    /// `entries` with one new entry per path that is launchable and not in the list yet, in the order given.
    package static func adding(_ paths: [String], to entries: [CustomAppEntry], fileManager: FileManager = .default) -> [CustomAppEntry] {
        var result = entries
        var known = Set(entries.map { standardized($0.path) })
        for path in paths {
            let clean = standardized(path)
            guard isLaunchable(clean, fileManager: fileManager), known.insert(clean).inserted else { continue }
            result.append(CustomAppEntry(name: defaultName(forPath: clean), path: clean))
        }
        return result
    }

    package static func standardized(_ path: String) -> String {
        let clean = URL(fileURLWithPath: path).standardizedFileURL.path
        return clean.count > 1 && clean.hasSuffix("/") ? String(clean.dropLast()) : clean
    }

    /// A line of launch arguments as a shell would split it: spaces separate, single and double quotes group, a backslash
    /// keeps the next character. Nothing is expanded.
    package static func splitArguments(_ line: String) -> [String] {
        var result: [String] = []
        var current = ""
        var quote: Character?
        var escaped = false
        var started = false
        for ch in line {
            if escaped { current.append(ch); escaped = false; continue }
            if ch == "\\" && quote != "'" { escaped = true; started = true; continue }
            if let q = quote {
                if ch == q { quote = nil } else { current.append(ch) }
                continue
            }
            if ch == "\"" || ch == "'" { quote = ch; started = true; continue }
            if ch == " " || ch == "\t" || ch == "\n" {
                if started { result.append(current); current = ""; started = false }
                continue
            }
            current.append(ch)
            started = true
        }
        if started { result.append(current) }
        return result
    }

    /// The reverse of `splitArguments`, for the text field that edits them.
    package static func joinArguments(_ arguments: [String]) -> String {
        arguments.map { argument in
            if argument.isEmpty { return "\"\"" }
            guard argument.contains(where: { " \t\n\"'\\".contains($0) }) else { return argument }
            return "\"" + argument.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\""
        }.joined(separator: " ")
    }
}
