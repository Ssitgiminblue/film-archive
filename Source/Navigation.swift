import Foundation

enum SettingsPage: String, CaseIterable, Identifiable {
  case backup = "백업"
  case library = "보관함"
  case maps = "지도"
  case advanced = "고급"
  var id: Self { self }
}
