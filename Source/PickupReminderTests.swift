import Foundation

@MainActor enum PickupReminderTests {
  static func run() throws {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "Asia/Seoul")!
    for (year, month, day) in [(2026, 1, 31), (2028, 1, 31), (2026, 10, 30)] {
      let start = calendar.date(from: DateComponents(year: year, month: month, day: day, hour: 9))!
      let deadline = calendar.date(byAdding: .month, value: 1, to: start)!
      let dates = PickupReminder.dates(start: start, now: start, calendar: calendar)
      try SelfTest.check(dates.count == 10 && Set(dates).count == dates.count, "weekly and last-week dates unique")
      for offset in [7, 14, 21] {
        try SelfTest.check(dates.contains(calendar.date(byAdding: .day, value: offset, to: start)!), "weekly reminder")
      }
      for offset in 0...6 {
        try SelfTest.check(dates.contains(calendar.date(byAdding: .day, value: -offset, to: deadline)!), "daily final week")
      }
      try SelfTest.check(PickupReminder.dates(start: start, now: deadline, calendar: calendar).isEmpty, "no reminders after deadline")
    }
    var roll = Roll(); roll.film = "Kodak"; roll.filmSpeed = "400"; roll.storage = PickupReminder.storage
    let first = try RollDraft(roll).resolved(among: [])
    try SelfTest.check(first.labStoredAt != nil, "registration starts clock")
    let edited = try RollDraft(first).resolved(among: [])
    try SelfTest.check(edited.labStoredAt == first.labStoredAt, "editing does not reset clock")
    var picked = RollDraft(first); picked.value.storage = "바인더 01"
    try SelfTest.check(try picked.resolved(among: []).labStoredAt == nil, "pickup clears reminder registration")
    print("PICKUP REMINDER TEST PASS")
  }
}
