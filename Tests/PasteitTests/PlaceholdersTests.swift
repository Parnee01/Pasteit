import Foundation
import Testing
@testable import Pasteit

private let utc: Calendar = {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "UTC")!
    return calendar
}()
private let english = Locale(identifier: "en_US_POSIX")
// Friday 20 November 2026, 16:45 UTC
private let moment = ISO8601DateFormatter().date(from: "2026-11-20T16:45:00Z")!

private func fill(_ template: String, clipboard: String? = nil) -> Placeholders.Filled {
    Placeholders.fill(template, now: moment, calendar: utc, locale: english, clipboard: { clipboard })
}

@Test func datesAndTimesAreFilledInWithAFormatOrWithout() {
    #expect(fill("Today is {date:yyyy-MM-dd}.").text == "Today is 2026-11-20.")
    #expect(fill("{time:HH:mm}").text == "16:45")
    #expect(fill("{date:EEEE d MMMM}").text == "Friday 20 November")
    // Without a format: the locale's medium date and short time.
    let date = fill("{date}").text, time = fill("{time}").text, both = fill("{datetime}").text
    #expect(date.contains("2026"))
    #expect(time.contains("4:45") || time.contains("16:45"))
    #expect(both.contains("2026") && (both.contains("4:45") || both.contains("16:45")))
}

@Test func theClipboardIsFilledInOrLeftEmpty() {
    #expect(fill("Re: {clipboard}", clipboard: "pricing").text == "Re: pricing")
    #expect(fill("Re: {clipboard}", clipboard: nil).text == "Re: ")
}

@Test func theCursorMarkerIsRemovedAndRemembersHowFarFromTheEnd() {
    let filled = fill("Dear {cursor},\nBest regards")
    #expect(filled.text == "Dear ,\nBest regards")
    #expect(filled.caretFromEnd == ",\nBest regards".count)
    #expect(fill("no marker").caretFromEnd == nil)
    #expect(fill("a{cursor}b{cursor}c").text == "abc") // the first marks the caret, the rest just go
    #expect(fill("a{cursor}b{cursor}c").caretFromEnd == 2)
    #expect(fill("{cursor}").caretFromEnd == 0)
}

@Test func theCaretCountsWhatIsFilledInBeforeTheMarkerAndWhatComesAfter() {
    let filled = fill("{date:yyyy}-{cursor}-{clipboard}", clipboard: "👍🏽ab")
    #expect(filled.text == "2026--👍🏽ab")
    #expect(filled.caretFromEnd == "-👍🏽ab".count) // an emoji with a skin tone is one character, as the caret sees it
}

@Test func otherBracesAreLeftAloneSoCodeIsSafe() {
    let code = "func x() { return {date} + {unknown} + {} + { date } }"
    let filled = fill(code)
    #expect(filled.text == "func x() { return " + fill("{date}").text + " + {unknown} + {} + { date } }")
    #expect(fill("plain text").text == "plain text")
    #expect(fill("").text == "")
}
