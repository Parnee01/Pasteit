import Foundation

/// What narrows a search besides its words: the kind of item, the app it came from, how recent it is, and where to look.
struct SearchFilter: Equatable {
    enum Age: CaseIterable {
        case today, week, month

        var title: String {
            switch self {
            case .today: "Today"
            case .week: "Last 7 days"
            case .month: "Last 30 days"
            }
        }

        /// Copies from this moment on are in.
        func cutoff(now: Date, calendar: Calendar = .current) -> Date {
            switch self {
            case .today: calendar.startOfDay(for: now)
            case .week: now.addingTimeInterval(-7 * 86_400)
            case .month: now.addingTimeInterval(-30 * 86_400)
            }
        }
    }

    /// The kinds shown, in the order the menu lists them.
    static let kindOrder: [ClipItem.Kind] = [.text, .link, .image, .files, .color]

    var kinds: Set<ClipItem.Kind> = [] // none chosen: all kinds
    var appID: String? // the bundle ID of the app it was copied from
    var age: Age?
    /// The lists searched together: History and pinboards. Empty: only the tab that is open.
    var places: Set<TrayTab> = []

    /// Whether anything narrows what the words find.
    var narrowsItems: Bool { !kinds.isEmpty || appID != nil || age != nil }
    var isActive: Bool { narrowsItems || !places.isEmpty }

    /// How many of the items are of each kind, for the counts beside the kinds in the filter menu.
    static func kindCounts(_ items: [ClipItem]) -> [ClipItem.Kind: Int] {
        Dictionary(grouping: items, by: \.kind).mapValues(\.count)
    }

    func allows(_ item: ClipItem, now: Date = Date(), calendar: Calendar = .current) -> Bool {
        if !kinds.isEmpty, !kinds.contains(item.kind) { return false }
        if let appID, item.appID != appID { return false }
        if let age, item.date < age.cutoff(now: now, calendar: calendar) { return false }
        return true
    }
}

extension ClipItem.Kind {
    /// As the filter menu names it.
    var title: String {
        switch self {
        case .text: "Text"
        case .link: "Links"
        case .image: "Pictures"
        case .files: "Files"
        case .color: "Colours"
        }
    }

    var symbol: String {
        switch self {
        case .text: "text.alignleft"
        case .link: "link"
        case .image: "photo"
        case .files: "doc"
        case .color: "paintpalette"
        }
    }
}

/// Where an item's files are, whichever list it is shown from: with the pinboards if it is pinned, else with the history.
final class RoutedFiles: ItemFiles {
    let store: ClipStore
    let pinboards: PinboardStore

    init(store: ClipStore, pinboards: PinboardStore) {
        self.store = store
        self.pinboards = pinboards
    }

    private func owner(of item: ClipItem) -> any ItemFiles { pinboards.owns(item.id) ? pinboards : store }
    func imageURL(for item: ClipItem) -> URL? { owner(of: item).imageURL(for: item) }
    func thumbnailURL(for item: ClipItem) -> URL? { owner(of: item).thumbnailURL(for: item) }
    func richData(for item: ClipItem) -> [String: Data] { owner(of: item).richData(for: item) }
}
