import Foundation

/// Reads the words in the pictures of the history in the background, one at a time and at low priority, so a search finds a
/// screenshot by what it says. It all happens on this Mac; the words are kept in the history file next to the picture and go
/// when the picture goes.
final class PictureTextIndexer {
    private let store: ClipStore
    private let pinboards: PinboardStore?
    private var working = Set<UUID>()
    private let queue = DispatchQueue(label: "pasteit.picturetext", qos: .utility)

    /// Whether pictures are to be read (the setting).
    var isEnabled: () -> Bool = { true }
    /// Reads the text in a picture file.
    var read: (URL) -> String = TextRecognizer.recognize(fileAt:)
    /// Called on the main thread when a picture has been read.
    var didRead: (UUID) -> Void = { _ in }

    init(store: ClipStore, pinboards: PinboardStore? = nil) {
        self.store = store
        self.pinboards = pinboards
    }

    /// Starts on every picture not read yet (in the history and on the pinboards), the newest first. Cheap when there is nothing
    /// to do; call it whenever the history or the pinboards change.
    func scan() {
        guard isEnabled() else { return }
        var todo: [(item: ClipItem, url: URL, pinned: Bool)] = []
        for item in store.items where item.kind == .image && item.pictureText == nil && !working.contains(item.id) {
            if let url = store.imageURL(for: item) { todo.append((item, url, false)) }
        }
        for board in pinboards?.boards ?? [] {
            for item in board.items where item.kind == .image && item.pictureText == nil && !working.contains(item.id) {
                if let url = pinboards?.imageURL(for: item) { todo.append((item, url, true)) }
            }
        }
        for entry in todo {
            let id = entry.item.id, file = entry.item.imageFile, pinned = entry.pinned
            working.insert(id)
            queue.async { [read] in
                let text = read(entry.url)
                DispatchQueue.main.async { [self] in
                    working.remove(id)
                    // Only onto the picture that was read: if it was turned meanwhile, it is read again.
                    let applied = pinned ? pinboards?.setPictureText(text, for: id, ifImageFile: file) ?? false : store.setPictureText(text, for: id, ifImageFile: file)
                    if !applied { scan() }
                    didRead(id)
                }
            }
        }
    }
}
