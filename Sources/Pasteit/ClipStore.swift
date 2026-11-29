import AppKit
import CryptoKit

/// One thing that was copied: what it is, what it holds, which app it came from and when.
struct ClipItem: Codable, Identifiable, Equatable {
    enum Kind: String, Codable { case text, link, color, image, files }

    var id = UUID()
    var date = Date()
    var kind: Kind
    var text: String? // text, link and colour: the text itself
    var imageFile: String? // image: the picture's file name in the store's images folder
    var imageSize: CGSize? // image: its size in pixels
    var files: [String] = [] // files: their paths
    var richTypes: [String] = [] // text: the formatted versions kept next to it (public.rtf, public.html)
    var appID: String? // the app that was in front when it was copied
    var appName: String?
    var key: String // what makes two copies the same one: the text, the picture's hash, the file paths
    // Only on pinned items (see PinboardStore):
    var name: String? // a name the user gave it, shown instead of the app's
    var trigger: String? // typing this anywhere puts the text there (a snippet's abbreviation)
    var isTemplate = false // {date}, {time}, {clipboard} and {cursor} in the text are filled in when it is used
    var pictureText: String? // image: the words found in it, read in the background so search can find them ("" if none)

    /// What kind of text this is: a web link, a colour (#RRGGBB, #RGB, rgb(…) or hsl(…)), or plain text.
    static func kind(ofText text: String) -> Kind {
        let word = text.trimmingCharacters(in: .whitespacesAndNewlines)
        // #RGB, #RRGGBB, rgb(…) or hsl(…). Not "#" and three digits: that is far more often an issue or pull request (#123).
        let issueNumber = word.count == 4 && word.hasPrefix("#") && word.dropFirst().allSatisfy(\.isASCIIDigit)
        if !issueNumber, ColorValue(word) != nil { return .color }
        if !word.contains(where: \.isWhitespace), let url = URL(string: word), let scheme = url.scheme?.lowercased(),
           ["http", "https", "ftp", "mailto"].contains(scheme), url.host != nil || scheme == "mailto" { return .link }
        return .text
    }

    static func text(_ text: String, appID: String? = nil, appName: String? = nil) -> ClipItem {
        ClipItem(kind: kind(ofText: text), text: text, appID: appID, appName: appName, key: "t:" + text)
    }

    static func files(_ paths: [String], appID: String? = nil, appName: String? = nil) -> ClipItem {
        ClipItem(kind: .files, files: paths, appID: appID, appName: appName, key: "f:" + paths.joined(separator: "\n"))
    }

    /// A picture; its bytes go to the store, which names the file after the item.
    static func image(_ data: Data, appID: String? = nil, appName: String? = nil) -> ClipItem {
        ClipItem(kind: .image, appID: appID, appName: appName, key: imageKey(data))
    }

    /// What makes two pictures the same copy: a hash of their bytes.
    static func imageKey(_ data: Data) -> String {
        "i:" + SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    /// The words search looks in.
    var searchable: String {
        SearchText.fold(([text ?? "", pictureText ?? "", appName ?? "", name ?? "", trigger ?? ""] + files.map { ($0 as NSString).lastPathComponent }).joined(separator: " "))
    }

    /// What it is called: the name the user gave it, else `title`.
    var label: String {
        if let name, !name.trimmingCharacters(in: .whitespaces).isEmpty { return name }
        return title
    }

    /// A line for a menu: the text's first line, the file names, or what the picture is.
    var title: String {
        switch kind {
        case .text, .link, .color:
            let line = (text ?? "").split(whereSeparator: \.isNewline).first.map(String.init) ?? ""
            return line.trimmingCharacters(in: .whitespaces)
        case .files:
            return files.map { ($0 as NSString).lastPathComponent }.joined(separator: ", ")
        case .image:
            if let size = imageSize { return "Picture \(Int(size.width)) × \(Int(size.height))" }
            return "Picture"
        }
    }
}

extension ClipItem {
    /// Tolerant on purpose: a field added in a later version is simply missing from older saved history.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        date = try c.decodeIfPresent(Date.self, forKey: .date) ?? Date()
        kind = try c.decode(Kind.self, forKey: .kind)
        text = try c.decodeIfPresent(String.self, forKey: .text)
        imageFile = try c.decodeIfPresent(String.self, forKey: .imageFile)
        imageSize = try c.decodeIfPresent(CGSize.self, forKey: .imageSize)
        files = try c.decodeIfPresent([String].self, forKey: .files) ?? []
        richTypes = try c.decodeIfPresent([String].self, forKey: .richTypes) ?? []
        appID = try c.decodeIfPresent(String.self, forKey: .appID)
        appName = try c.decodeIfPresent(String.self, forKey: .appName)
        key = try c.decode(String.self, forKey: .key)
        name = try c.decodeIfPresent(String.self, forKey: .name)
        trigger = try c.decodeIfPresent(String.self, forKey: .trigger)
        isTemplate = try c.decodeIfPresent(Bool.self, forKey: .isTemplate) ?? false
        pictureText = try c.decodeIfPresent(String.self, forKey: .pictureText)
    }
}

/// The history, newest first, kept in a folder: history.json and the files of its items (see ItemVault). Copying the same
/// thing again moves it to the front instead of adding a second one. Past `limit` the oldest go. Used from the main thread
/// only.
final class ClipStore: ItemFiles {
    private(set) var items: [ClipItem] = []
    var limit: Int { didSet { if trim() { save(); onChange() } } } // a smaller limit deletes the oldest: an open tray shows that
    var onChange: () -> Void = {}
    /// How long a copy is kept (nil: for ever). Older ones go when this is set, and whenever `expire` runs.
    var retention: TimeInterval? { didSet { expire() } }
    let folder: URL
    let vault: ItemVault

    private let file: DebouncedFile<[ClipItem]>
    private var haystacks: [UUID: String] = [:] // each item's words, lower-cased once, for search

    static let unreadablePrefix = "history-unreadable-"
    /// How long an unreadable history is kept aside, with its pictures, for someone to rescue it. After that it goes, and leftover
    /// files are swept again. (A history is passing by nature; pinboards set aside are never deleted by themselves.)
    static let keepUnreadableFor: TimeInterval = 30 * 86_400

    init(folder: URL, limit: Int = 500) {
        self.folder = folder
        self.limit = limit
        vault = ItemVault(folder: folder)
        let url = folder.appendingPathComponent("history.json")
        file = DebouncedFile(url: url, label: "pasteit.history.writer")
        var readable = true
        if let data = try? Data(contentsOf: url) {
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            if let saved = try? decoder.decode([ClipItem].self, from: data) {
                items = saved
            } else { // unreadable: keep it aside rather than writing over it with an empty history (Clear History deletes it)
                readable = false
                let aside = folder.appendingPathComponent("\(Self.unreadablePrefix)\(Int(Date().timeIntervalSince1970)).json")
                try? FileManager.default.moveItem(at: url, to: aside)
            }
        }
        _ = trim()
        ItemVault.removeFiles(withPrefix: Self.unreadablePrefix, setAsideBefore: Date().addingTimeInterval(-Self.keepUnreadableFor), in: folder)
        // Pictures and formatted copies no item refers to: left by a crash. Not while an unreadable history is set aside: it
        // still refers to its files, and keeping them is what makes it worth keeping.
        if readable, !ItemVault.hasFile(withPrefix: Self.unreadablePrefix, in: folder) { vault.sweep(keeping: items) }
    }

    // MARK: Files

    func imageURL(for item: ClipItem) -> URL? { vault.imageURL(for: item) }
    func thumbnailURL(for item: ClipItem) -> URL? { vault.thumbnailURL(for: item) }
    func richData(for item: ClipItem) -> [String: Data] { vault.richData(for: item) }

    // MARK: Changes

    /// Adds a copy; a repeat moves to the front, keeping what it first held, with the newest app and time. A picture needs
    /// its `imageData` (and is left out if that isn't a picture); formatted versions of text go in `rich`, by type.
    /// False if nothing was added or moved.
    @discardableResult
    func add(_ item: ClipItem, imageData: Data? = nil, rich: [String: Data] = [:]) -> Bool {
        var item = item
        if let i = items.firstIndex(where: { $0.key == item.key }) {
            var old = items.remove(at: i)
            old.date = item.date
            old.appID = item.appID ?? old.appID
            old.appName = item.appName ?? old.appName
            haystacks[old.id] = nil // its words include the app's name
            items.insert(old, at: 0)
        } else {
            if item.kind == .image {
                guard let imageData, let stored = vault.storeImage(imageData, for: item.id) else { return false }
                item.imageFile = stored.file
                item.imageSize = stored.size
            }
            item.richTypes += vault.storeRich(rich, for: item.id)
            items.insert(item, at: 0)
            _ = trim()
        }
        save()
        onChange()
        return true
    }

    /// Changes what a copy is called, and for text, links and colours what it says: formatting kept next to the old text no longer
    /// fits, so it goes. It keeps its place in the history. Nothing if the copy is gone.
    func update(_ id: UUID, name: String?, text: String? = nil) {
        guard let i = items.firstIndex(where: { $0.id == id }) else { return }
        var item = items[i]
        let trimmed = name?.trimmingCharacters(in: .whitespacesAndNewlines)
        item.name = trimmed?.isEmpty == false ? trimmed : nil
        if let text, [.text, .link, .color].contains(item.kind), text != item.text {
            vault.delete(item) // its formatted versions are of the old text
            item.richTypes = []
            item.text = text
            item.kind = ClipItem.kind(ofText: text)
            item.key = "t:" + text
            let same = items.filter { $0.id != id && $0.key == item.key } // the same words twice would be one copy: the other goes
            same.forEach(deleteFiles)
            items.removeAll { $0.id != id && $0.key == item.key }
        }
        guard let at = items.firstIndex(where: { $0.id == id }) else { return }
        items[at] = item
        haystacks[id] = nil
        save()
        onChange()
    }

    /// Turns a picture a quarter turn. Its words are read again, as they now sit differently. False if it can't be turned.
    @discardableResult
    func rotateImage(_ id: UUID, clockwise: Bool) -> Bool {
        guard let i = items.firstIndex(where: { $0.id == id }), let turned = vault.rotateImage(of: items[i], clockwise: clockwise) else { return false }
        let old = items[i]
        items[i].imageFile = turned.file
        items[i].imageSize = turned.size
        items[i].key = turned.key
        items[i].pictureText = nil
        haystacks[id] = nil
        flush() // the list is on disk before the old picture goes: a crash in between must not leave it pointing at a deleted file
        vault.delete(old)
        onChange()
        return true
    }

    /// Remembers the words found in a picture, so search finds the picture by them. With `file`, only if the picture still is
    /// that file (it may have been turned while it was being read). False if the picture is gone or is not that file.
    @discardableResult
    func setPictureText(_ text: String, for id: UUID, ifImageFile file: String? = nil) -> Bool {
        guard let i = items.firstIndex(where: { $0.id == id }), items[i].kind == .image, file == nil || items[i].imageFile == file else { return false }
        guard items[i].pictureText != text else { return true }
        items[i].pictureText = text
        haystacks[id] = nil
        save()
        onChange()
        return true
    }

    /// Forgets every picture's words (reading pictures was turned off): search no longer finds a picture by what it says.
    func clearPictureText() {
        guard items.contains(where: { $0.pictureText != nil }) else { return }
        for i in items.indices { items[i].pictureText = nil }
        haystacks = [:]
        save()
        onChange()
    }

    /// Pasting an item brings it to the front.
    func promote(_ id: UUID) {
        guard let i = items.firstIndex(where: { $0.id == id }) else { return }
        var item = items.remove(at: i)
        item.date = Date()
        items.insert(item, at: 0)
        save()
        onChange()
    }

    func remove(_ id: UUID) {
        guard let i = items.firstIndex(where: { $0.id == id }) else { return }
        deleteFiles(items.remove(at: i))
        save()
        onChange()
    }

    /// Deletes everything: the history, every picture and formatted copy, and any history set aside as unreadable.
    func clear() {
        items = []
        haystacks = [:]
        vault.sweep(keeping: []) // nothing is referred to now, so every file goes
        for name in (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? [] where name.hasPrefix(Self.unreadablePrefix) {
            try? FileManager.default.removeItem(at: folder.appendingPathComponent(name))
        }
        flush() // not a change to wait on: someone asked for it to be gone
        onChange()
    }

    /// Items whose text, file names or app name contain every word of `query` (all of them when it's empty).
    func search(_ query: String) -> [ClipItem] {
        let words = SearchText.words(query)
        guard !words.isEmpty else { return items }
        return items.filter { item in
            let text = haystack(of: item)
            return words.allSatisfy { text.range(of: $0, options: .literal) != nil } // literal: several times faster than contains
        }
    }

    private func haystack(of item: ClipItem) -> String {
        if let known = haystacks[item.id] { return known }
        let made = item.searchable
        haystacks[item.id] = made
        return made
    }

    // MARK: Housekeeping

    /// How many copies a limit of `limit` would delete now.
    func count(beyond limit: Int) -> Int { max(0, items.count - limit) }

    /// How many copies are older than `seconds` (what a shorter retention would delete).
    func count(olderThan seconds: TimeInterval, now: Date = Date()) -> Int {
        let cutoff = now.addingTimeInterval(-seconds)
        return items.filter { $0.date < cutoff }.count
    }

    /// Deletes the copies older than `retention`, files included; true if any went. A copy that is copied or pasted again counts
    /// from then.
    @discardableResult
    func expire(now: Date = Date()) -> Bool {
        guard let retention else { return false }
        let cutoff = now.addingTimeInterval(-retention)
        let expired = items.filter { $0.date < cutoff }
        guard !expired.isEmpty else { return false }
        expired.forEach(deleteFiles)
        items.removeAll { $0.date < cutoff }
        save()
        onChange()
        return true
    }

    /// Drops the oldest items past the limit; true if any went.
    private func trim() -> Bool {
        let keep = max(limit, 1)
        guard items.count > keep else { return false }
        items[keep...].forEach(deleteFiles)
        items.removeLast(items.count - keep)
        return true
    }

    private func deleteFiles(_ item: ClipItem) {
        haystacks[item.id] = nil
        vault.delete(item)
    }

    // MARK: Saving

    private func save() { file.schedule { [unowned self] in items } }

    /// Writes the history now and waits for it (when Pasteit quits, and in tests).
    func flush() { file.flush(items) }
}

/// Which copies are never stored: those their app marks as secret (password managers do), and those from apps the user
/// listed.
struct IgnoreRules {
    var apps: Set<String> = [] // bundle IDs

    /// The pasteboard types apps use to say "don't keep this" (nspasteboard.org), and a few password managers' own.
    static let secretTypes: Set<String> = ["org.nspasteboard.ConcealedType", "org.nspasteboard.TransientType",
                                           "org.nspasteboard.AutoGeneratedType", "com.agilebits.onepassword",
                                           "com.typeit4me.clipping", "de.petermaurer.TransientPasteboardType"]

    func allows(types: [String], appID: String?) -> Bool {
        if !Self.secretTypes.isDisjoint(with: types) { return false }
        if let appID, apps.contains(appID) { return false }
        return true
    }
}

private extension Character {
    var isASCIIDigit: Bool { ("0"..."9").contains(self) }
}
