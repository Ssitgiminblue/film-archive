import Foundation
import UserNotifications

enum PickupReminder {
  static let storage = "현상소 보관 중 · 미수령"
  static func dates(start: Date, now: Date, calendar: Calendar = .current) -> [Date] {
    guard let deadline = calendar.date(byAdding: .month, value: 1, to: start) else { return [] }
    var result: Set<Date> = []
    for day in [7, 14, 21] {
      if let date = calendar.date(byAdding: .day, value: day, to: start), date < deadline { result.insert(date) }
    }
    for day in 0...6 {
      if let date = calendar.date(byAdding: .day, value: -day, to: deadline) { result.insert(date) }
    }
    return result.filter { $0 > now }.sorted()
  }
  static func sync(_ rolls: [Roll], requestPermission: Bool) async throws {
    let center = UNUserNotificationCenter.current()
    let prefix = "filmarchive.pickup."
    let calendar = Calendar.current
    var byDate: [Date: [String]] = [:]
    for roll in rolls where roll.storage == storage {
      guard let raw = roll.labStoredAt, let start = ISO8601DateFormatter().date(from: raw),
        let deadline = calendar.date(byAdding: .month, value: 1, to: start) else { continue }
      let formatter = DateFormatter(); formatter.dateFormat = "M월 d일"
      for date in dates(start: start, now: calendar.startOfDay(for: Date())) {
        guard let morning = calendar.date(bySettingHour: 9, minute: 0, second: 0, of: date), morning > Date() else { continue }
        byDate[morning, default: []].append("\(roll.title) · \(formatter.string(from: deadline))까지 수령")
      }
    }
    let pending = await center.pendingNotificationRequests()
    center.removePendingNotificationRequests(withIdentifiers: pending.filter { $0.identifier.hasPrefix(prefix) }.map(\.identifier))
    guard !byDate.isEmpty else { return }
    var settings = await center.notificationSettings()
    if requestPermission && settings.authorizationStatus == .notDetermined {
      _ = try await center.requestAuthorization(options: [.alert, .sound])
      settings = await center.notificationSettings()
    }
    guard settings.authorizationStatus == .authorized || settings.authorizationStatus == .provisional else {
      if requestPermission { throw ArchiveError("롤은 저장했습니다. 수령 알림을 받으려면 시스템 설정 → 알림 → 필름 아카이브에서 알림을 허용해 주세요.") }
      return
    }
    // Group rolls due on the same day so the OS pending-notification limit is not exceeded.
    for date in byDate.keys.sorted() {
      let content = UNMutableNotificationContent()
      content.title = "현상한 필름을 찾아가세요"
      content.body = byDate[date]!.sorted().joined(separator: "\n")
      content.sound = .default
      content.threadIdentifier = prefix
      let parts = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: date)
      let request = UNNotificationRequest(identifier: prefix + String(Int(date.timeIntervalSince1970)), content: content,
        trigger: UNCalendarNotificationTrigger(dateMatching: parts, repeats: false))
      try await center.add(request)
    }
  }
}
