import Testing
@testable import Pasteit

// The Settings sidebar's search: which pages a typed word leaves in the list.

@Test func anEmptySearchListsEveryPage() {
    let shown = SettingsPage.allCases.filter { $0.matches("") }
    #expect(shown == SettingsPage.allCases)
    let blank = SettingsPage.allCases.filter { $0.matches("   ") }
    #expect(blank == SettingsPage.allCases)
}

@Test func aSearchFindsThePageThatHasTheSetting() {
    let layout = SettingsPage.allCases.filter { $0.matches("Grid") }
    #expect(layout == [.general])
    let coffee = SettingsPage.allCases.filter { $0.matches("coffee") }
    #expect(coffee == [.help])
    let accessibility = SettingsPage.allCases.filter { $0.matches("accessibility") }
    #expect(accessibility == [.permissions])
    let stack = SettingsPage.allCases.filter { $0.matches("paste stack") }
    #expect(stack == [.shortcuts]) // found by a shortcut's own name
}

@Test func everyWordMustBeFoundAndNothingMatchesNonsense() {
    let both = SettingsPage.allCases.filter { $0.matches("clear history") }
    #expect(both == [.privacy])
    let none = SettingsPage.allCases.filter { $0.matches("xylophone") }
    #expect(none.isEmpty)
}
