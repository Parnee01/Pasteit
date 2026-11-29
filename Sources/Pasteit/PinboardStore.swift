import AppKit

/// The colour of a pinboard's tab and of its cards' top band.
enum PinboardColor: String, Codable, CaseIterable {
    case red, orange, yellow, green, teal, blue, pink, gray

    var color: NSColor {
        switch self {
        case .red: .systemRed
        case .orange: .systemOrange
        case .yellow: .systemYellow
        case .green: .systemGreen
        case .teal: .systemTeal
        case .blue: .systemBlue
        case .pink: .systemPink
        case .gray: .systemGray
        }
    }

    var title: String { rawValue.capitalized }
}

/// A named collection of items kept on purpose: snippets, links, pictures, templates.
struct Pinboard: Codable, Identifiable, Equatable {
    var id = UUID()
    var name: String
    var color: PinboardColor
    var items: [ClipItem] = []
}

extension Pinboard {
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? "Pinboard"
        color = try c.decodeIfPresent(PinboardColor.self, forKey: .color) ?? .blue
        items = try c.decodeIfPresent([ClipItem].self, forKey: .items) ?? []
    }
}

/// The pinboards, in pinboards.json, and the files of what is pinned, in a vault of their own: the history is trimmed and
/// cleared without touching them. Pinning copies an item, so the original can age out of the history. Used from the main
/// thread only.
final class PinboardStore: ItemFiles {
    private(set) var boards: [Pinboard] = []
    var onChange: () -> Void = {}
    let folder: URL
    let vault: ItemVault

    private let file: DebouncedFile<[Pinboard]>

    static let unreadablePrefix = "pinboards-unreadable-"

    init(folder: URL) {
        self.folder = folder
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        vault = ItemVault(folder: folder)
        let url = folder.appendingPathComponent("pinboards.json")
        file = DebouncedFile(url: url, label: "pasteit.pinboards.writer")
        var readable = true
        if let data = try? Data(contentsOf: url) {
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            if let saved = try? decoder.decode([Pinboard].self, from: data) {
                boards = saved
            } else { // unreadable: kept aside, never written over
                readable = false
                let aside = folder.appendingPathComponent("\(Self.unreadablePrefix)\(Int(Date().timeIntervalSince1970)).json")
                try? FileManager.default.moveItem(at: url, to: aside)
            }
        }
        // Not while an unreadable list is set aside: it still refers to its files.
        if readable, !ItemVault.hasFile(withPrefix: Self.unreadablePrefix, in: folder) { vault.sweep(keeping: boards.flatMap(\.items)) }
    }

    func imageURL(for item: ClipItem) -> URL? { vault.imageURL(for: item) }
    func thumbnailURL(for item: ClipItem) -> URL? { vault.thumbnailURL(for: item) }
    func richData(for item: ClipItem) -> [String: Data] { vault.richData(for: item) }

    // MARK: Boards

    func board(_ id: UUID) -> Pinboard? { boards.first { $0.id == id } }

    /// A new pinboard at the end; a name already in use gets a number ("Work 2"), and with no colour given the first one not
    /// yet used (then round again).
    @discardableResult
    func addBoard(named name: String, color: PinboardColor? = nil) -> Pinboard {
        let used = Set(boards.map(\.color))
        let chosen = color ?? PinboardColor.allCases.first { !used.contains($0) } ?? PinboardColor.allCases[boards.count % PinboardColor.allCases.count]
        let board = Pinboard(name: uniqueName(name, excluding: nil), color: chosen)
        boards.append(board)
        changed()
        return board
    }

    func rename(_ id: UUID, to name: String) {
        guard let i = boards.firstIndex(where: { $0.id == id }) else { return }
        boards[i].name = uniqueName(name, excluding: id)
        changed()
    }

    func recolor(_ id: UUID, to color: PinboardColor) {
        guard let i = boards.firstIndex(where: { $0.id == id }), boards[i].color != color else { return }
        boards[i].color = color
        changed()
    }

    /// Moves a pinboard `offset` places along the tabs (negative: left), stopping at the ends.
    func moveBoard(_ id: UUID, by offset: Int) {
        guard let i = boards.firstIndex(where: { $0.id == id }) else { return }
        let to = max(0, min(boards.count - 1, i + offset))
        guard to != i else { return }
        boards.insert(boards.remove(at: i), at: to)
        changed()
    }

    /// Deletes a pinboard and everything pinned on it, files included.
    func deleteBoard(_ id: UUID) {
        guard let i = boards.firstIndex(where: { $0.id == id }) else { return }
        boards.remove(at: i).items.forEach(vault.delete)
        changed()
    }

    private func uniqueName(_ wanted: String, excluding id: UUID?) -> String {
        let base = wanted.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Pinboard" : wanted.trimmingCharacters(in: .whitespacesAndNewlines)
        let taken = Set(boards.filter { $0.id != id }.map { $0.name.lowercased() })
        guard taken.contains(base.lowercased()) else { return base }
        var n = 2
        while taken.contains("\(base) \(n)".lowercased()) { n += 1 }
        return "\(base) \(n)"
    }

    // MARK: Items

    func item(_ id: UUID) -> ClipItem? { boards.lazy.flatMap(\.items).first { $0.id == id } }

    func owns(_ id: UUID) -> Bool { item(id) != nil }

    func boardID(containing itemID: UUID) -> UUID? { boards.first { $0.items.contains { $0.id == itemID } }?.id }

    /// Pins a copy of `item` (its files copied from `source`) on a pinboard, at the front unless told otherwise. Pinning what
    /// is already there moves it to the front. Nil if the pinboard is gone or the item's picture is.
    @discardableResult
    func pin(_ item: ClipItem, from source: any ItemFiles, to boardID: UUID, at index: Int = 0) -> ClipItem? {
        guard let b = boards.firstIndex(where: { $0.id == boardID }) else { return nil }
        if let i = boards[b].items.firstIndex(where: { $0.key == item.key && $0.trigger == nil }) {
            let existing = boards[b].items.remove(at: i)
            boards[b].items.insert(existing, at: min(max(index, 0), boards[b].items.count))
            changed()
            return existing
        }
        guard var pinned = vault.copy(item, from: source, as: UUID()) else { return nil }
        pinned.date = Date()
        pinned.trigger = nil // an abbreviation belongs to one snippet
        boards[b].items.insert(pinned, at: min(max(index, 0), boards[b].items.count))
        changed()
        return pinned
    }

    /// A snippet made from scratch: text with an optional name and abbreviation. Nil if the pinboard is gone.
    @discardableResult
    func addSnippet(text: String, name: String?, trigger: String?, isTemplate: Bool, to boardID: UUID) -> ClipItem? {
        guard let b = boards.firstIndex(where: { $0.id == boardID }) else { return nil }
        var snippet = ClipItem.text(text)
        snippet.name = Self.clean(name)
        snippet.trigger = Self.clean(trigger)
        snippet.isTemplate = isTemplate
        boards[b].items.insert(snippet, at: 0)
        changed()
        return snippet
    }

    /// Changes what a pinned item says or is called. The text, abbreviation and template flag only apply to text, links and
    /// colours; a changed text loses its formatting (it would no longer match).
    func update(_ id: UUID, name: String?, text: String? = nil, trigger: String? = nil, isTemplate: Bool? = nil) {
        guard let (b, i) = position(of: id) else { return }
        var item = boards[b].items[i]
        item.name = Self.clean(name)
        if [.text, .link, .color].contains(item.kind) {
            if let text, text != item.text {
                vault.delete(item) // its formatted versions are of the old text
                item.richTypes = []
                item.text = text
                item.kind = ClipItem.kind(ofText: text)
                item.key = "t:" + text
            }
            item.trigger = Self.clean(trigger)
            if let isTemplate { item.isTemplate = isTemplate }
        }
        boards[b].items[i] = item
        changed()
    }

    /// Turns a pinned picture a quarter turn. False if it can't be turned.
    @discardableResult
    func rotateImage(_ id: UUID, clockwise: Bool) -> Bool {
        guard let (b, i) = position(of: id), let turned = vault.rotateImage(of: boards[b].items[i], clockwise: clockwise) else { return false }
        let old = boards[b].items[i]
        boards[b].items[i].imageFile = turned.file
        boards[b].items[i].imageSize = turned.size
        boards[b].items[i].key = turned.key
        boards[b].items[i].pictureText = nil // read again, as it now sits differently
        flush() // the list is on disk before the old picture goes
        vault.delete(old)
        onChange()
        return true
    }

    /// The words found in a pinned picture, for search; with `file`, only if it still is that file. False if it is gone or changed.
    @discardableResult
    func setPictureText(_ text: String, for id: UUID, ifImageFile file: String? = nil) -> Bool {
        guard let (b, i) = position(of: id), boards[b].items[i].kind == .image, file == nil || boards[b].items[i].imageFile == file else { return false }
        guard boards[b].items[i].pictureText != text else { return true }
        boards[b].items[i].pictureText = text
        changed()
        return true
    }

    /// Forgets every pinned picture's words (reading pictures was turned off).
    func clearPictureText() {
        guard boards.contains(where: { $0.items.contains { $0.pictureText != nil } }) else { return }
        for b in boards.indices { for i in boards[b].items.indices { boards[b].items[i].pictureText = nil } }
        changed()
    }

    func remove(_ id: UUID) {
        guard let (b, i) = position(of: id) else { return }
        vault.delete(boards[b].items.remove(at: i))
        changed()
    }

    /// Moves an item to another pinboard, to `index` there. False if either is gone.
    @discardableResult
    func move(_ id: UUID, to boardID: UUID, at index: Int = 0) -> Bool {
        guard let (b, i) = position(of: id), let target = boards.firstIndex(where: { $0.id == boardID }), b != target else { return false }
        let item = boards[b].items.remove(at: i)
        boards[target].items.insert(item, at: min(max(index, 0), boards[target].items.count))
        changed()
        return true
    }

    /// Moves an item `offset` places along its pinboard (negative: toward the front), stopping at the ends.
    func reorder(_ id: UUID, by offset: Int) {
        guard let (b, i) = position(of: id) else { return }
        let to = max(0, min(boards[b].items.count - 1, i + offset))
        guard to != i else { return }
        boards[b].items.insert(boards[b].items.remove(at: i), at: to)
        changed()
    }

    /// The items of a pinboard whose text, name, abbreviation, file names or app contain every word of `query`.
    func search(_ query: String, in boardID: UUID) -> [ClipItem] {
        guard let board = board(boardID) else { return [] }
        let words = SearchText.words(query)
        guard !words.isEmpty else { return board.items }
        return board.items.filter { item in
            let text = item.searchable
            return words.allSatisfy { text.range(of: $0, options: .literal) != nil }
        }
    }

    // MARK: Snippets

    /// Everything pinned with an abbreviation: what typing expands.
    var snippets: [ClipItem] {
        boards.flatMap(\.items).filter { ($0.trigger ?? "").isEmpty == false && [.text, .link, .color].contains($0.kind) }
    }

    /// Why `trigger` can't be the abbreviation of item `id` (nil for a new snippet) next to the others; nil if it can.
    func triggerProblem(_ trigger: String, for id: UUID?) -> String? {
        SnippetRules.problem(with: trigger, others: snippets.filter { $0.id != id }.compactMap(\.trigger))
    }

    // MARK: Housekeeping

    private func position(of id: UUID) -> (board: Int, item: Int)? {
        for (b, board) in boards.enumerated() {
            if let i = board.items.firstIndex(where: { $0.id == id }) { return (b, i) }
        }
        return nil
    }

    private static func clean(_ text: String?) -> String? {
        guard let text = text?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else { return nil }
        return text
    }

    private func changed() {
        file.schedule { [unowned self] in boards }
        onChange()
    }

    /// Writes the pinboards now and waits for it (when Pasteit quits, and in tests).
    func flush() { file.flush(boards) }
}
