import Foundation
import Combine
import NXCore

/// Fork addition (adrojodev/NX2Apple): the store of the custom Mac app entries (CustomAppEntry.swift). It owns the list and its
/// file. Opening an app and asking for a file reach it from the view, which has AppKit.
@MainActor package final class CustomAppStore: ObservableObject {
    @Published package private(set) var entries: [CustomAppEntry]
    /// The last thing that went wrong, shown under the row until the next action.
    @Published package var error: String?

    package let directory: URL
    private let fileManager: FileManager
    private let now: () -> Date

    package init(directory: URL = CustomAppEntries.defaultDirectory(), fileManager: FileManager = .default, now: @escaping () -> Date = Date.init) {
        self.directory = directory
        self.fileManager = fileManager
        self.now = now
        entries = CustomAppEntries.load(from: directory)
        if !entries.isEmpty { save() }   // an entry written by hand without an id keeps the one it got here
    }

    package func entry(_ id: UUID) -> CustomAppEntry? { entries.first { $0.id == id } }

    /// Whether the entry's app is still where it was (an unplugged drive, a deleted app).
    package func isAvailable(_ entry: CustomAppEntry) -> Bool { CustomAppEntries.isLaunchable(entry.path, fileManager: fileManager) }

    /// Adds the launchable paths that are not entries yet. Returns how many were added.
    @discardableResult package func add(paths: [String]) -> Int {
        let updated = CustomAppEntries.adding(paths, to: entries, fileManager: fileManager)
        let added = updated.count - entries.count
        if added > 0 { entries = updated; save() }
        return added
    }

    /// Puts back an entry that is known elsewhere (the library still has its game) and missing here.
    package func restore(_ entry: CustomAppEntry) {
        guard !entry.path.isEmpty, self.entry(entry.id) == nil else { return }
        entries.append(entry)
        save()
    }

    package func rename(_ id: UUID, to name: String) {
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        update(id) { $0.name = clean.isEmpty ? CustomAppEntries.defaultName(forPath: $0.path) : clean }
    }

    package func setArguments(_ line: String, for id: UUID) {
        update(id) { $0.arguments = CustomAppEntries.splitArguments(line) }
    }

    package func setPlatform(_ platform: String, for id: UUID) {
        update(id) { $0.platform = platform.trimmingCharacters(in: .whitespacesAndNewlines) }
    }

    package func markOpened(_ id: UUID) { update(id) { $0.lastOpened = now() } }

    /// Copies the picture into the artwork folder, so the entry keeps it when the original moves.
    package func setArtwork(from source: URL, for id: UUID) {
        guard entry(id) != nil else { return }
        let folder = CustomAppEntries.artworkDirectory(in: directory)
        let ext = source.pathExtension.isEmpty ? "png" : source.pathExtension.lowercased()
        // a new file name each time: an image cache keyed by path never shows the old picture
        let target = folder.appendingPathComponent("\(id.uuidString)-\(Int(now().timeIntervalSince1970)).\(ext)")
        do {
            try fileManager.createDirectory(at: folder, withIntermediateDirectories: true)
            if fileManager.fileExists(atPath: target.path) { try fileManager.removeItem(at: target) }
            try fileManager.copyItem(at: source, to: target)
        } catch {
            self.error = error.localizedDescription
            return
        }
        let old = entry(id)?.artworkPath ?? ""
        update(id) { $0.artworkPath = target.path }
        removeOwnedArtwork(old)
    }

    package func clearArtwork(for id: UUID) {
        let old = entry(id)?.artworkPath ?? ""
        update(id) { $0.artworkPath = "" }
        removeOwnedArtwork(old)
    }

    /// Removes the entry and its copied artwork. The app itself is never touched.
    package func remove(_ id: UUID) {
        guard let index = entries.firstIndex(where: { $0.id == id }) else { return }
        let old = entries[index].artworkPath
        entries.remove(at: index)
        save()
        removeOwnedArtwork(old)
    }

    private func update(_ id: UUID, _ change: (inout CustomAppEntry) -> Void) {
        guard let index = entries.firstIndex(where: { $0.id == id }) else { return }
        var entry = entries[index]
        change(&entry)
        guard entry != entries[index] else { return }
        entries[index] = entry
        save()
    }

    private func save() {
        do { try CustomAppEntries.save(entries, to: directory); error = nil }
        catch { self.error = error.localizedDescription }
    }

    /// Deletes a picture only when it is one this store copied into its own folder.
    private func removeOwnedArtwork(_ path: String) {
        guard !path.isEmpty else { return }
        let folder = CustomAppEntries.artworkDirectory(in: directory).standardizedFileURL.path
        guard URL(fileURLWithPath: path).standardizedFileURL.path.hasPrefix(folder + "/") else { return }
        try? fileManager.removeItem(atPath: path)
    }
}
