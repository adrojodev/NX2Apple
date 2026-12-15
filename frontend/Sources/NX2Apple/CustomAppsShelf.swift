import AppKit
import SwiftUI
import UniformTypeIdentifiers
import NXCore
import NXModel
import NXLauncher

// Fork addition (adrojodev/NX2Apple): the "Mac apps" row of the library, for entries the player adds by hand (a native port,
// any Mac app or executable). The whole feature is in the CustomApp* files. Upstream files only call `CustomAppsShelf(width:)`,
// in lines marked "fork: custom apps".

/// The row under the library: one card per custom entry and a card that adds one. A click selects, a double click or Return
/// opens the app, a right click has the rest (rename, artwork, launch arguments, reveal, remove). Apps can be dropped on it.
struct CustomAppsShelf: View {
    let width: CGFloat
    @ObservedObject private var store = CustomAppsShelf.shared
    @EnvironmentObject private var loc: Localizer
    @State private var selected: UUID?
    @State private var dropTargeted = false

    /// One store for the window: the row is drawn on the library's page and on the All games page.
    @MainActor static let shared = CustomAppStore()

    private func t(_ key: CustomAppText.Key) -> String { CustomAppText.string(key, code: loc.lang.code) }

    var body: some View {
        let cardWidth = LibraryCarouselLayout.cardWidth(in: width)
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .center, spacing: 12) {
                Text(t(.title)).font(DS.Font.title).tracking(DS.Font.titleTracking).lineLimit(1).fixedSize()
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 12)
                Button(t(.add), action: pickApps)
                    .buttonStyle(LauncherSecondaryButtonStyle())
                    .accessibilityIdentifier("customApps.add")
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(alignment: .top, spacing: LibraryCarouselLayout.spacing) {
                    ForEach(store.entries) { entry in
                        CustomAppCard(entry: entry, available: store.isAvailable(entry), width: cardWidth, selected: selected == entry.id,
                                      missingLabel: t(.missing),
                                      select: { selected = entry.id },
                                      open: { open(entry) },
                                      menu: { menuItems(entry) })
                    }
                    addCard(width: cardWidth)
                }
                .padding(.horizontal, 10).padding(.vertical, 14)
            }
            .padding(.horizontal, -10).padding(.vertical, -14)
            if let error = store.error {
                Text(error).font(DS.Font.callout).foregroundStyle(LauncherPalette.notice).fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.horizontal, 34).padding(.top, 8).padding(.bottom, 24)
        .background(dropTargeted ? LauncherPalette.ink(0.05) : Color.clear)
        .onDrop(of: [UTType.fileURL], isTargeted: $dropTargeted, perform: drop)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("customApps.shelf")
    }

    /// The last card: the way to add an app, in a card's footprint.
    private func addCard(width: CGFloat) -> some View {
        Button(action: pickApps) {
            VStack(alignment: .leading, spacing: LibraryCardLayout.titleSpacing) {
                VStack(spacing: 8) {
                    Image(systemName: "plus").font(.system(size: 22, weight: .regular))
                    Text(t(.addHint)).font(DS.Font.callout).foregroundStyle(DS.Color.textSecondary)
                        .multilineTextAlignment(.center).padding(.horizontal, 12)
                }
                .foregroundStyle(LauncherPalette.text)
                .frame(width: width, height: width / LibraryCardLayout.aspect)
                .background(LauncherPalette.ink(0.05), in: RoundedRectangle(cornerRadius: LibraryCardLayout.radius))
                .dsCardArt(radius: LibraryCardLayout.radius, selected: false, focused: false)
                Text(t(.add)).font(DS.Font.headline).lineLimit(1)
            }
            .frame(width: width, alignment: .leading)
            .padding(LibraryCardLayout.inset)
            .contentShape(Rectangle())
        }
        .buttonStyle(DSCardButtonStyle())
        .accessibilityLabel(t(.add))
    }

    // MARK: Actions

    private func open(_ entry: CustomAppEntry) {
        selected = entry.id
        guard store.isAvailable(entry) else {
            store.error = String(format: t(.missingDetail), entry.name, entry.path)
            return
        }
        let id = entry.id
        let failed = t(.openFailed)
        CustomAppLauncher.open(entry) { problem in
            if let problem { store.error = String(format: failed, entry.name, problem) }
            else { store.error = nil; store.markOpened(id) }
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
        if store.add(paths: paths) == 0, !paths.isEmpty { store.error = t(.nothingAdded) }
        else { store.error = nil }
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

/// A custom entry's card: the footprint of a game's card, with the chosen picture or the app's own icon.
private struct CustomAppCard: View {
    let entry: CustomAppEntry
    let available: Bool
    let width: CGFloat
    let selected: Bool
    let missingLabel: String
    let select: () -> Void
    let open: () -> Void
    let menu: () -> [ManageItem]
    @State private var artwork: NSImage?
    @State private var icon: NSImage?

    var body: some View {
        let height = width / LibraryCardLayout.aspect
        Button(action: select) {
            VStack(alignment: .leading, spacing: LibraryCardLayout.titleSpacing) {
                ZStack {
                    LauncherPalette.surface
                    if let artwork {
                        ArtworkFill(image: artwork)
                    } else if let icon {
                        Image(nsImage: icon).resizable().interpolation(.high).scaledToFit().frame(height: height * 0.62)
                    } else {
                        Image(systemName: "macwindow").font(.system(size: 30, weight: .light)).foregroundStyle(DS.Color.symbolDefault)
                    }
                }
                .saturation(available ? 1 : 0).opacity(available ? 1 : 0.45)
                .frame(width: width, height: height).clipped()
                .clipShape(RoundedRectangle(cornerRadius: LibraryCardLayout.radius))
                .overlay(alignment: .topLeading) {
                    if !available { DSTag(missingLabel).padding(DS.Interaction.chipInset) }
                }
                .dsCardArt(radius: LibraryCardLayout.radius, selected: selected, focused: false)
                Text(entry.name).font(DS.Font.headline).lineLimit(1).opacity(available ? 1 : 0.6)
            }
            .frame(width: width, alignment: .leading)
            .padding(LibraryCardLayout.inset)
            .contentShape(Rectangle())
        }
        .buttonStyle(DSCardButtonStyle())
        .simultaneousGesture(TapGesture(count: 2).onEnded { open() })
        .contextMenu {
            ForEach(menu()) { item in
                if item.separatorBefore { Divider() }
                Button(role: item.destructive ? .destructive : nil) { select(); item.run() } label: { Label(item.title, systemImage: item.symbol) }
                    .disabled(!item.enabled)
            }
        }
        .help(entry.path)
        .accessibilityLabel(entry.name)
        .accessibilityValue(available ? "" : missingLabel)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityAction(named: Text(verbatim: "Open")) { open() }
        .task(id: entry.artworkPath + "|" + entry.path + "|" + String(available)) {
            artwork = entry.artworkPath.isEmpty ? nil : NSImage(contentsOfFile: entry.artworkPath)
            icon = available ? NSWorkspace.shared.icon(forFile: entry.path) : nil
        }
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

/// The small AppKit questions of the row's menu.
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

/// The row's texts. They are here and not in `frontend/l10n/*.json` on purpose: those files change upstream all the time, and
/// keys added there by the fork would conflict on every sync. English is the fallback for a language without a table.
enum CustomAppText {
    enum Key: String {
        case title, add, addHint, open, rename, artwork, artworkReset, arguments, argumentsHelp, reveal, remove, missing, missingDetail,
             openFailed, nothingAdded, pickTitle, pickPrompt, save, cancel
    }

    static func string(_ key: Key, code: String) -> String {
        let language = String(code.lowercased().prefix(2))
        return tables[language]?[key] ?? english[key] ?? key.rawValue
    }

    static let english: [Key: String] = [
        .title: "Mac apps",
        .add: "Add Mac app…",
        .addHint: "Add a native Mac app or drop it here",
        .open: "Open",
        .rename: "Rename…",
        .artwork: "Change artwork…",
        .artworkReset: "Use the app's icon",
        .arguments: "Launch arguments…",
        .argumentsHelp: "Passed to the app when it opens. Quote an argument that has spaces.",
        .reveal: "Show in Finder",
        .remove: "Remove from library",
        .missing: "Not found",
        .missingDetail: "%@ is not at %@ any more. Connect its drive or remove the entry.",
        .openFailed: "%@ did not open: %@",
        .nothingAdded: "Nothing was added: pick an app or an executable that is not in the row yet.",
        .pickTitle: "Add a Mac app to the library",
        .pickPrompt: "Choose",
        .save: "Save",
        .cancel: "Cancel"
    ]

    static let tables: [String: [Key: String]] = [
        "es": [
            .title: "Apps de Mac",
            .add: "Añadir app de Mac…",
            .addHint: "Añade una app nativa de Mac o suéltala aquí",
            .open: "Abrir",
            .rename: "Renombrar…",
            .artwork: "Cambiar ilustración…",
            .artworkReset: "Usar el icono de la app",
            .arguments: "Argumentos de inicio…",
            .argumentsHelp: "Se pasan a la app al abrirla. Pon entre comillas un argumento con espacios.",
            .reveal: "Mostrar en el Finder",
            .remove: "Quitar de la biblioteca",
            .missing: "No encontrada",
            .missingDetail: "%@ ya no está en %@. Conecta su disco o quita la entrada.",
            .openFailed: "%@ no se abrió: %@",
            .nothingAdded: "No se añadió nada: elige una app o un ejecutable que aún no esté en la fila.",
            .pickTitle: "Añadir una app de Mac a la biblioteca",
            .pickPrompt: "Elegir",
            .save: "Guardar",
            .cancel: "Cancelar"
        ],
        "zh": [
            .title: "Mac 应用",
            .add: "添加 Mac 应用…",
            .addHint: "添加原生 Mac 应用，或拖放到这里",
            .open: "打开",
            .rename: "重命名…",
            .artwork: "更换封面…",
            .artworkReset: "使用应用图标",
            .arguments: "启动参数…",
            .argumentsHelp: "打开应用时传入。带空格的参数请加引号。",
            .reveal: "在访达中显示",
            .remove: "从游戏库移除",
            .missing: "未找到",
            .missingDetail: "%@ 已不在 %@。请连接所在磁盘或移除此条目。",
            .openFailed: "%@ 未能打开：%@",
            .nothingAdded: "没有添加任何内容：请选择尚未在此行中的应用或可执行文件。",
            .pickTitle: "将 Mac 应用添加到游戏库",
            .pickPrompt: "选择",
            .save: "保存",
            .cancel: "取消"
        ]
    ]
}
