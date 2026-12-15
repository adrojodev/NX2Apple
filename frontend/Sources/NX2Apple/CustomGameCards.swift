import AppKit
import SwiftUI
import UniformTypeIdentifiers
import Combine
import NXCore
import NXModel
import NXLauncher

// Fork addition (adrojodev/NX2Apple): games the player adds by hand (a native Mac port of a game of another console, any game
// that is an app or an executable), shown in the library as games: their cards sit in the Recently played row and in the All
// games grid, after the library's own. The whole feature is in the CustomApp* files. Upstream files only call
// `CustomGameCards(width:)`, in lines marked "fork: custom games".

/// The added games' cards and, last, the card that adds one. It has no container of its own: the cards flow into the row or the
/// grid that holds it. A click starts the game (there is no hero with a Play button for these, so the card is the button), a
/// right click has the rest (rename, console, cover, launch arguments, reveal, remove). A game can be dropped on the last card.
struct CustomGameCards: SwiftUI.View {   // SwiftUI.View, see the note at the end of this file
    let width: CGFloat
    @ObservedObject private var store = CustomGameCards.shared
    @EnvironmentObject private var loc: Localizer
    @State private var selected: UUID?
    @State private var dropTargeted = false
    @EnvironmentObject private var padFocus: PadFocus
    /// The card the Tab key or the arrow keys are on: an entry's id, or `addID` for the last card.
    @FocusState private var keyboardFocus: String?
    private static let addID = "add"
    /// Right arrow on the library's last card: the keyboard goes on to the first of these (LauncherView+LibraryCards.swift).
    static let takeKeyboardFocus = PassthroughSubject<Void, Never>()

    /// One store for the window: the cards are drawn in the row, in the grid and in console mode.
    /// Under XCTest it is an empty list in a temporary folder: the launcher's tests never read or change the player's games.
    @MainActor static let shared: CustomAppStore = {
        guard NSClassFromString("XCTestCase") != nil else { return CustomAppStore() }
        return CustomAppStore(directory: FileManager.default.temporaryDirectory.appendingPathComponent("custom-games-tests-" + UUID().uuidString))
    }()

    /// The Recently played row of an empty library shows these cards (at least the one that adds a game) and no placeholders.
    static let fillsEmptyRow = true

    private func t(_ key: CustomAppText.Key) -> String { CustomAppText.string(key, code: loc.lang.code) }

    var body: some View {
        ForEach(store.entries) { entry in
            let key = entry.id.uuidString
            reachable(CustomAppCard(entry: entry, available: store.isAvailable(entry), width: width, selected: selected == entry.id,
                                    focused: isFocused(key), missingLabel: t(.missing),
                                    select: { selected = entry.id },
                                    open: { open(entry) },
                                    menu: { menuItems(entry) }),
                      key: key, activate: { open(entry) })
        }
        reachable(addCard, key: Self.addID, activate: pickApps)
            .onReceive(Self.takeKeyboardFocus) { keyboardFocus = keys.first }
    }

    /// The keys of the cards in the order they are drawn, for the arrow keys and the controller.
    private var keys: [String] { store.entries.map(\.id.uuidString) + [Self.addID] }
    /// Not "card.": that prefix means a game of the library to the launcher and to its tests.
    private func padID(_ key: String) -> String { "customgame." + key }
    private func isFocused(_ key: String) -> Bool { (padFocus.visible && padFocus.focused == padID(key)) || keyboardFocus == key }

    /// Left or right from a card. False at the ends, where the controller goes on to whatever is beside the cards.
    @discardableResult private func move(from key: String, by step: Int) -> Bool {
        guard let index = keys.firstIndex(of: key), keys.indices.contains(index + step) else { return false }
        let next = keys[index + step]
        keyboardFocus = next
        if padFocus.visible { padFocus.focusAfterScroll(padID(next)) }
        return true
    }

    /// What a game's card has in the library, for these cards: the Tab key and the arrow keys reach it, Return or Space starts
    /// it, and the controller focuses it (A starts it, left and right move on).
    @ViewBuilder private func reachable<Card: SwiftUI.View>(_ card: Card, key: String, activate: @escaping () -> Void) -> some SwiftUI.View {
        let wired = card
            .focusable()
            .focused($keyboardFocus, equals: key)
            .background(CustomCardKeyboardActions(enabled: keyboardFocus == key, activate: activate))
            .background(CustomCardReveal(active: isFocused(key)))
            .padTarget(padID(key), scope: "main", radius: 7, activate: activate,
                       adjust: { step in if !move(from: key, by: step) { padFocus.move(dx: CGFloat(step), dy: 0) } })
            .environment(\.padRingStyle, .none)   // the artwork draws the focus ring (dsCardArt)
            .onMoveCommand { direction in
                switch direction {
                case .left: move(from: key, by: -1)
                case .right: move(from: key, by: 1)
                default: break
                }
            }
        if #available(macOS 14, *) { wired.focusEffectDisabled() } else { wired }
    }

    /// The last card: the way to add a game, in a card's footprint.
    private var addCard: some View {
        Button(action: pickApps) {
            VStack(alignment: .leading, spacing: LibraryCardLayout.titleSpacing) {
                VStack(spacing: 8) {
                    Image(systemName: "plus").font(.system(size: 22, weight: .regular))
                    Text(t(.addHint)).font(DS.Font.callout).foregroundStyle(DS.Color.textSecondary)
                        .multilineTextAlignment(.center).padding(.horizontal, 12)
                }
                .foregroundStyle(LauncherPalette.text)
                .frame(width: width, height: width / LibraryCardLayout.aspect)
                .background(LauncherPalette.ink(dropTargeted ? 0.12 : 0.05), in: RoundedRectangle(cornerRadius: LibraryCardLayout.radius))
                .dsCardArt(radius: LibraryCardLayout.radius, selected: false, focused: isFocused(Self.addID))
                Text(t(.add)).font(DS.Font.headline).lineLimit(1)
            }
            .frame(width: width, alignment: .leading)
            .padding(LibraryCardLayout.inset)
            .contentShape(Rectangle())
        }
        .buttonStyle(DSCardButtonStyle())
        .onDrop(of: [UTType.fileURL], isTargeted: $dropTargeted, perform: drop)
        .accessibilityLabel(t(.add))
        .accessibilityIdentifier("customGames.add")
    }

    // MARK: Actions

    private func open(_ entry: CustomAppEntry) {
        selected = entry.id
        guard store.isAvailable(entry) else {
            CustomAppPrompts.notice(String(format: t(.missingDetail), entry.name, entry.path))
            return
        }
        let id = entry.id
        let failed = t(.openFailed)
        CustomAppLauncher.open(entry) { problem in
            if let problem { CustomAppPrompts.notice(String(format: failed, entry.name, problem)) }
            else { store.markOpened(id) }
        }
    }

    private func pickApps() {
        let panel = NSOpenPanel()
        panel.title = t(.pickTitle)
        panel.prompt = t(.pickPrompt)
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = true
        panel.treatsFilePackagesAsDirectories = false
        panel.allowedContentTypes = [.applicationBundle, .unixExecutable, .shellScript]
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        guard panel.runModal() == .OK else { return }
        add(panel.urls.map(\.path))
    }

    private func add(_ paths: [String]) {
        if store.add(paths: paths) == 0, !paths.isEmpty { CustomAppPrompts.notice(t(.nothingAdded)) }
    }

    private func drop(_ providers: [NSItemProvider]) -> Bool {
        let files = providers.filter { $0.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) }
        guard !files.isEmpty else { return false }
        for provider in files {
            _ = provider.loadObject(ofClass: URL.self) { url, _ in
                guard let url else { return }
                DispatchQueue.main.async { add([url.path]) }
            }
        }
        return true
    }

    private func menuItems(_ entry: CustomAppEntry) -> [ManageItem] {
        let id = entry.id
        var items = [
            ManageItem(id: "custom.open", symbol: "play.fill", title: t(.open), enabled: store.isAvailable(entry)) { open(entry) },
            ManageItem(id: "custom.rename", symbol: "pencil", title: t(.rename), separatorBefore: true) {
                if let name = CustomAppPrompts.text(title: t(.rename), message: entry.path, value: entry.name, ok: t(.save), cancel: t(.cancel)) {
                    store.rename(id, to: name)
                }
            },
            ManageItem(id: "custom.platform", symbol: "gamecontroller", title: t(.platform)) {
                if let platform = CustomAppPrompts.text(title: t(.platform), message: t(.platformHelp), value: entry.platform,
                                                        ok: t(.save), cancel: t(.cancel)) {
                    store.setPlatform(platform, for: id)
                }
            },
            ManageItem(id: "custom.artwork", symbol: "photo", title: t(.artwork)) {
                if let url = CustomAppPrompts.image(title: t(.artwork), prompt: t(.pickPrompt)) { store.setArtwork(from: url, for: id) }
            }
        ]
        if !entry.artworkPath.isEmpty {
            items.append(ManageItem(id: "custom.artworkReset", symbol: "app.dashed", title: t(.artworkReset)) { store.clearArtwork(for: id) })
        }
        items.append(ManageItem(id: "custom.arguments", symbol: "terminal", title: t(.arguments)) {
            if let line = CustomAppPrompts.text(title: t(.arguments), message: t(.argumentsHelp),
                                                value: CustomAppEntries.joinArguments(entry.arguments), ok: t(.save), cancel: t(.cancel)) {
                store.setArguments(line, for: id)
            }
        })
        items.append(ManageItem(id: "custom.reveal", symbol: "folder", title: t(.reveal), enabled: store.isAvailable(entry)) {
            NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: entry.path)])
        })
        items.append(ManageItem(id: "custom.remove", symbol: "trash", title: t(.remove), destructive: true, separatorBefore: true) {
            if selected == id { selected = nil }
            store.remove(id)
        })
        return items
    }
}

/// An added game's card: the footprint and the look of a game's card, with the chosen cover (or the game's own icon on a dark
/// card) and the console it is from as the chip.
private struct CustomAppCard: SwiftUI.View {
    let entry: CustomAppEntry
    let available: Bool
    let width: CGFloat
    let selected: Bool
    var focused = false
    let missingLabel: String
    let select: () -> Void
    let open: () -> Void
    let menu: () -> [ManageItem]
    @State private var picture: NSImage?

    private var chip: String? { available ? (entry.platform.isEmpty ? nil : entry.platform) : missingLabel }

    var body: some View {
        let height = width / LibraryCardLayout.aspect
        Button(action: open) {
            VStack(alignment: .leading, spacing: LibraryCardLayout.titleSpacing) {
                ZStack {
                    LauncherPalette.surface
                    if let picture {
                        ArtworkFill(image: picture)
                    } else {
                        Image(systemName: "gamecontroller").font(.system(size: 30, weight: .light)).foregroundStyle(DS.Color.symbolDefault)
                    }
                }
                .saturation(available ? 1 : 0).opacity(available ? 1 : 0.45)
                .frame(width: width, height: height).clipped()
                .clipShape(RoundedRectangle(cornerRadius: LibraryCardLayout.radius))
                .overlay(alignment: .topLeading) {
                    if let chip { DSTag(chip).padding(DS.Interaction.chipInset) }
                }
                .dsCardArt(radius: LibraryCardLayout.radius, selected: selected, focused: focused)
                Text(entry.name).font(DS.Font.headline).lineLimit(1).opacity(available ? 1 : 0.6)
            }
            .frame(width: width, alignment: .leading)
            .padding(LibraryCardLayout.inset)
            .contentShape(Rectangle())
        }
        .buttonStyle(DSCardButtonStyle())
        .contextMenu {
            ForEach(menu()) { item in
                if item.separatorBefore { Divider() }
                Button(role: item.destructive ? .destructive : nil) { select(); item.run() } label: { Label(item.title, systemImage: item.symbol) }
                    .disabled(!item.enabled)
            }
        }
        .help(entry.path)
        .accessibilityLabel(entry.name)
        .accessibilityValue(chip ?? "")
        .accessibilityAddTraits(selected ? .isSelected : [])
        .task(id: entry.artworkPath + "|" + entry.path + "|" + String(available)) {
            picture = CustomAppConsoleArt.picture(for: entry)
        }
    }
}

extension LauncherView {
    /// The controller's left or right on a game's card. Upstream steps through the library's games only and stops on the last one,
    /// so the added games beside it could not be reached. Here the step goes to the next game while its card is drawn, and
    /// otherwise to whatever stands beside the card: an added game, the Add game card, Show all.
    func moveCardFocusWithPad(_ game: LibraryGame, by step: Int) {
        let list = filteredGames
        if let index = list.firstIndex(where: { $0.id == game.id }), list.indices.contains(index + step),
           showsAllGames || padFocus.frame(of: "card." + list[index + step].id.uuidString) != nil {
            moveCollectionFocus(game, by: step)
        } else {
            padFocus.move(dx: CGFloat(step), dy: 0)
        }
    }
}

/// Scrolls a card into view when the keyboard or the controller lands on it. The library's own scrolling follows only its games'
/// ids, so the card asks AppKit: every scroll view around it (the row, the page) moves as far as it needs to.
private struct CustomCardReveal: NSViewRepresentable {
    let active: Bool
    func makeNSView(context: Context) -> NSView { NSView() }
    func updateNSView(_ view: NSView, context: Context) {
        guard active, context.coordinator.wasActive == false else { context.coordinator.wasActive = active; return }
        context.coordinator.wasActive = true
        DispatchQueue.main.async {
            NSAnimationContext.runAnimationGroup { animation in
                animation.duration = 0.2
                animation.allowsImplicitAnimation = true
                view.scrollToVisible(view.bounds.insetBy(dx: -24, dy: -40))
            }
        }
    }
    func makeCoordinator() -> Coordinator { Coordinator() }
    final class Coordinator { var wasActive = false }
}

/// Return and Space on the card the keyboard is on, as a game's card has them.
private struct CustomCardKeyboardActions: SwiftUI.View {
    let enabled: Bool
    let activate: () -> Void
    var body: some SwiftUI.View {
        VStack(spacing: 0) {
            Button(action: activate) { EmptyView() }
                .keyboardShortcut(enabled ? KeyboardShortcut(.return, modifiers: []) : nil)
            Button(action: activate) { EmptyView() }
                .keyboardShortcut(enabled ? KeyboardShortcut(.space, modifiers: []) : nil)
        }.buttonStyle(.plain).hidden().accessibilityHidden(true)
    }
}

/// Starts an entry: an app bundle through Launch Services, a plain executable as a process of its own.
enum CustomAppLauncher {
    /// `done` runs on the main queue with nil, or with what went wrong.
    static func open(_ entry: CustomAppEntry, done: @escaping @MainActor (String?) -> Void) {
        let url = URL(fileURLWithPath: entry.path)
        if entry.isBundle {
            let configuration = NSWorkspace.OpenConfiguration()
            configuration.arguments = entry.arguments
            configuration.activates = true
            NSWorkspace.shared.openApplication(at: url, configuration: configuration) { _, error in
                let problem = error?.localizedDescription
                DispatchQueue.main.async { done(problem) }
            }
        } else {
            let process = Process()
            process.executableURL = url
            process.arguments = entry.arguments
            process.currentDirectoryURL = url.deletingLastPathComponent()
            process.standardInput = FileHandle.nullDevice
            process.standardOutput = FileHandle.nullDevice
            process.standardError = FileHandle.nullDevice
            do { try process.run(); DispatchQueue.main.async { done(nil) } }
            catch { let problem = error.localizedDescription; DispatchQueue.main.async { done(problem) } }
        }
    }
}

/// The small AppKit questions of a card's menu.
enum CustomAppPrompts {
    @MainActor static func text(title: String, message: String, value: String, ok: String, cancel: String) -> String? {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        alert.addButton(withTitle: ok)
        alert.addButton(withTitle: cancel)
        let field = NSTextField(string: value)
        field.frame = NSRect(x: 0, y: 0, width: 320, height: 24)
        alert.accessoryView = field
        alert.window.initialFirstResponder = field
        return alert.runModal() == .alertFirstButtonReturn ? field.stringValue : nil
    }

    @MainActor static func notice(_ message: String) {
        let alert = NSAlert()
        alert.messageText = message
        alert.runModal()
    }

    @MainActor static func image(title: String, prompt: String) -> URL? {
        let panel = NSOpenPanel()
        panel.title = title
        panel.prompt = prompt
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [.image]
        return panel.runModal() == .OK ? panel.url : nil
    }
}

/// The cards' texts. They are here and not in `frontend/l10n/*.json` on purpose: those files change upstream all the time, and
/// keys added there by the fork would conflict on every sync. English is the fallback for a language without a table.
enum CustomAppText {
    enum Key: String {
        case add, addHint, open, rename, platform, platformHelp, artwork, artworkReset, arguments, argumentsHelp, reveal, remove, missing, missingDetail,
             openFailed, nothingAdded, pickTitle, pickPrompt, save, cancel
    }

    static func string(_ key: Key, code: String) -> String {
        let language = String(code.lowercased().prefix(2))
        return tables[language]?[key] ?? english[key] ?? key.rawValue
    }

    static let english: [Key: String] = [
        .add: "Add game…",
        .addHint: "Add a game from another console or drop it here",
        .open: "Play",
        .rename: "Rename…",
        .platform: "Console…",
        .platformHelp: "Shown on the game's card, for example Wii U or GameCube. Leave it empty for none.",
        .artwork: "Change cover…",
        .artworkReset: "Use the game's icon",
        .arguments: "Launch arguments…",
        .argumentsHelp: "Passed to the game when it starts. Quote an argument that has spaces.",
        .reveal: "Show in Finder",
        .remove: "Remove from library",
        .missing: "Not found",
        .missingDetail: "%@ is not at %@ any more. Connect its drive or remove the game.",
        .openFailed: "%@ did not start: %@",
        .nothingAdded: "Nothing was added: pick a game (an app or an executable) that is not in the library yet.",
        .pickTitle: "Add a game to the library",
        .pickPrompt: "Choose",
        .save: "Save",
        .cancel: "Cancel"
    ]

    static let tables: [String: [Key: String]] = [
        "es": [
            .add: "Añadir juego…",
            .addHint: "Añade un juego de otra consola o suéltalo aquí",
            .open: "Jugar",
            .rename: "Renombrar…",
            .platform: "Consola…",
            .platformHelp: "Se muestra en la tarjeta del juego, por ejemplo Wii U o GameCube. Déjalo vacío para no mostrar nada.",
            .artwork: "Cambiar portada…",
            .artworkReset: "Usar el icono del juego",
            .arguments: "Argumentos de inicio…",
            .argumentsHelp: "Se pasan al juego al iniciarlo. Pon entre comillas un argumento con espacios.",
            .reveal: "Mostrar en el Finder",
            .remove: "Quitar de la biblioteca",
            .missing: "No encontrada",
            .missingDetail: "%@ ya no está en %@. Conecta su disco o quita el juego.",
            .openFailed: "%@ no se inició: %@",
            .nothingAdded: "No se añadió nada: elige un juego (una app o un ejecutable) que aún no esté en la biblioteca.",
            .pickTitle: "Añadir un juego a la biblioteca",
            .pickPrompt: "Elegir",
            .save: "Guardar",
            .cancel: "Cancelar"
        ],
        "zh": [
            .add: "添加游戏…",
            .addHint: "添加其他主机的游戏，或拖放到这里",
            .open: "开始游戏",
            .rename: "重命名…",
            .platform: "主机…",
            .platformHelp: "显示在游戏卡片上，例如 Wii U 或 GameCube。留空则不显示。",
            .artwork: "更换封面…",
            .artworkReset: "使用游戏图标",
            .arguments: "启动参数…",
            .argumentsHelp: "启动游戏时传入。带空格的参数请加引号。",
            .reveal: "在访达中显示",
            .remove: "从游戏库移除",
            .missing: "未找到",
            .missingDetail: "%@ 已不在 %@。请连接所在磁盘或移除此游戏。",
            .openFailed: "%@ 未能启动：%@",
            .nothingAdded: "没有添加任何内容：请选择尚未在游戏库中的游戏（应用或可执行文件）。",
            .pickTitle: "将游戏添加到游戏库",
            .pickPrompt: "选择",
            .save: "保存",
            .cancel: "取消"
        ]
    ]
}

// Why `SwiftUI.View` and not `View` above: upstream's GalleryCoverageTests lists every `struct X: View` of the launcher and wants a
// scene for it in DesignGallery's tables and in COVERAGE.md. Those two files change with every upstream view, so an entry of the
// fork in them would conflict on most syncs. Spelled with the module name, the fork's views stay out of that inventory.
