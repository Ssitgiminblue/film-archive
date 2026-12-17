import AppKit
import SwiftUI

@main struct FilmArchiveApp: App {
  @StateObject private var model: AppModel
  init() {
    if CommandLine.arguments.contains("--equipment-import-test") {
      do { try EquipmentImportTests.run(); exit(0) }
      catch { fputs("EQUIPMENT IMPORT FAIL: \(error)\n", stderr); exit(1) }
    }
    if CommandLine.arguments.contains("--pickup-reminder-test") {
      do { try PickupReminderTests.run(); exit(0) }
      catch { fputs("PICKUP REMINDER FAIL: \(error)\n", stderr); exit(1) }
    }
    if CommandLine.arguments.contains("--library-layout-test") {
      do { try LibraryLayoutTests.run(); print("LIBRARY LAYOUT PASS"); exit(0) }
      catch { fputs("LIBRARY LAYOUT FAIL: \(error)\n", stderr); exit(1) }
    }
    if CommandLine.arguments.contains("--file-backup-test") {
      Task { @MainActor in
        do { try await FileBackupTests.run(); exit(0) }
        catch { fputs("FILE BACKUP TEST FAIL: \(error)\n", stderr); exit(1) }
      }
      RunLoop.current.run()
      exit(1)
    }
    if CommandLine.arguments.contains("--map-test") {
      Task { @MainActor in
        do {
          try await MapSmokeTest.run()
          print("MAP TEST PASS")
          exit(0)
        } catch {
          fputs("MAP TEST FAIL: \(error)\n", stderr)
          exit(1)
        }
      }
      RunLoop.current.run()
      exit(1)
    }
    if CommandLine.arguments.contains("--self-test") {
      do {
        try SelfTest.run()
        print("SELF-TEST PASS")
        exit(0)
      } catch {
        fputs("SELF-TEST FAIL: \(error)\n", stderr)
        exit(1)
      }
    }
    do {
      let override = ProcessInfo.processInfo.environment["FILMARCHIVE_LIBRARY"]
      let root =
        override.map { URL(fileURLWithPath: $0) }
        ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("FilmArchive/Library")
      let appModel = try AppModel(root: root)
      _model = StateObject(wrappedValue: appModel)
    } catch {
      let a = NSAlert()
      a.messageText = "아카이브를 열지 못했습니다."
      a.informativeText = error.localizedDescription
      a.runModal()
      exit(1)
    }
  }
  var body: some Scene {
    WindowGroup("필름 아카이브") {
      ContentView(model: model).tint(FilmTheme.accent).onOpenURL { url in
        if url.scheme == "filmarchive", url.host == "roll" {
          let id = url.lastPathComponent
          if model.rolls.contains(where: { $0.id == id }) {
            model.selectedRollID = id
          } else {
            model.error = "이 라이브러리에서 해당 롤을 찾지 못했습니다. QR의 롤 ID를 확인하세요."
          }
        }
      }
    }
    .commands {
      CommandGroup(replacing: .newItem) { Button("새 롤") { model.addRoll() }.keyboardShortcut("n") }
    }
  }
}
