import AppKit
import SwiftUI

struct SettingsView: View {
  @ObservedObject var model: AppModel
  @ObservedObject var drive: Drive
  @AppStorage("autoBackup") private var auto = false
  @State private var section: SettingsPage
  @State private var confirmDisconnect = false
  @Environment(\.dismiss) private var dismiss

  init(model: AppModel, drive: Drive, initialPage: SettingsPage = .backup) {
    self.model = model
    self.drive = drive
    _section = State(initialValue: initialPage)
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 18) {
      HStack {
        Text("설정").font(.title2.bold())
        Spacer()
        Button("완료") { dismiss() }.keyboardShortcut(.cancelAction)
      }
      Picker("설정 항목", selection: $section) {
        ForEach(SettingsPage.allCases) { Text($0.rawValue).tag($0) }
      }.pickerStyle(.segmented)
      ScrollView {
        VStack(alignment: .leading, spacing: 20) {
          switch section {
          case .backup:
            BackupSettingsSection(
              model: model, drive: drive, auto: $auto, confirmDisconnect: $confirmDisconnect)
          case .library:
            LibrarySettingsSection(model: model)
          case .maps:
            MapSettingsSection(model: model)
          case .advanced:
            AdvancedSettingsSection()
          }
        }.frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 4)
      }
    }.padding(24).frame(width: 660, height: 620)
      .alert("Google Drive 연결을 해제할까요?", isPresented: $confirmDisconnect) {
        Button("취소", role: .cancel) {}
        Button("연결 해제", role: .destructive) {
          auto = false
          drive.disconnect()
        }
      } message: {
        Text("자동 백업이 꺼집니다. 이미 Drive에 저장한 백업은 유지됩니다.")
      }
  }
}
