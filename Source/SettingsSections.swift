import AppKit
import SwiftUI

struct BackupSettingsSection: View {
  @ObservedObject var model: AppModel
  @ObservedObject var drive: Drive
  @Binding var auto: Bool
  @Binding var confirmDisconnect: Bool
  @State private var showSetup = false
  @State private var snapshots: [DriveRemoteSnapshot] = []
  @State private var loadingSnapshots = false
  @State private var restoreTarget: DriveRemoteSnapshot?

  var body: some View {
    VStack(alignment: .leading, spacing: 18) {
      GroupBox {
        VStack(alignment: .leading, spacing: 14) {
          HStack {
            Label("Google Drive", systemImage: "externaldrive.badge.icloud").font(.headline)
            Spacer()
            Label(
              drive.connected ? "연결됨" : "연결 전",
              systemImage: drive.connected ? "checkmark.circle.fill" : "circle"
            )
            .font(.caption).foregroundStyle(drive.connected ? Color.green : Color.secondary)
          }
          if drive.connected {
            Text("롤별 폴더에 원래 파일명으로 저장합니다.").font(.callout).foregroundStyle(.secondary)
            Toggle("자동 백업", isOn: $auto)
            Text("앱 실행 중 변경 사항을 15분 간격으로 확인합니다.").font(.caption).foregroundStyle(.secondary)
            HStack {
              Button("지금 백업") { model.startBackup(local: false) }
                .buttonStyle(.borderedProminent).disabled(drive.busy || model.working)
              if drive.busy || model.working { ProgressView().controlSize(.small) }
              if model.backingUpToDrive {
                Button("중지", action: model.cancelBackup)
              }
              Spacer()
              Text("최근 성공: \(model.lastBackup)").font(.caption).foregroundStyle(.secondary)
            }
          } else {
            Text("사진을 개별 파일로 보관하고 추가·변경된 파일만 백업합니다.")
            Button("Google Drive 연결") { showSetup = true }.buttonStyle(.borderedProminent).disabled(
              drive.busy)
          }
          if drive.connected, !model.driveBackupFolder.isEmpty {
            Link(
              "Drive 백업 폴더 열기",
              destination: URL(
                string: "https://drive.google.com/drive/folders/" + model.driveBackupFolder)!)
          }
          if drive.message != "Google Drive 연결 전" {
            Text(drive.message).font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
          }
          DisclosureGroup("연결 설정", isExpanded: $showSetup) {
            DriveSetupSection(
              model: model, drive: drive, auto: $auto, confirmDisconnect: $confirmDisconnect
            ).padding(.top, 10)
          }
          DisclosureGroup("백업 범위와 보관 방식") {
            Text(
              "내 드라이브의 Film Archive 폴더 안에 롤별 폴더를 만들고 사진을 원래 파일명으로 저장합니다. 처음에는 전체 사진을 올리고 이후에는 추가·변경된 사진만 올립니다. 백업마다 DB와 복구용 파일 목록을 저장하며, 이전 백업과 사진은 자동 삭제하지 않습니다. 앱 종료·잠자기 중에는 실행하지 않고 실패 후에는 완료된 파일을 재사용합니다. 외부 원본 폴더는 포함하지 않습니다."
            )
            .font(.caption).foregroundStyle(.secondary).padding(.top, 8)
          }
          if drive.connected {
            DisclosureGroup("Google Drive에서 복원") {
              VStack(alignment: .leading, spacing: 10) {
                HStack {
                  Text("Drive에 저장된 백업 시점을 선택해 현재 보관함으로 복원합니다.")
                    .font(.caption).foregroundStyle(.secondary)
                  Spacer()
                  Button(loadingSnapshots ? "불러오는 중…" : "백업 목록 조회") {
                    loadSnapshots()
                  }.disabled(loadingSnapshots || drive.busy || model.working)
                }
                if !snapshots.isEmpty {
                  ForEach(snapshots) { snap in
                    HStack {
                      VStack(alignment: .leading, spacing: 2) {
                        Text("\(snap.displayDate) · \(snap.libraryFolderName)")
                          .font(.callout.weight(.medium))
                        Text("사진 \(snap.manifest.files.count)개 · ID \(snap.manifest.libraryID.prefix(8))")
                          .font(.caption2).foregroundStyle(.secondary)
                      }
                      Spacer()
                      Button("이 시점으로 복원") {
                        restoreTarget = snap
                      }.disabled(drive.busy || model.working)
                    }
                    .padding(8)
                    .background(FilmTheme.surface, in: RoundedRectangle(cornerRadius: 8))
                  }
                }
              }.padding(.top, 8)
            }
          }
        }.padding(12).frame(maxWidth: .infinity, alignment: .leading)
      }
      .alert(
        "Google Drive 백업으로 복원할까요?",
        isPresented: Binding(
          get: { restoreTarget != nil }, set: { if !$0 { restoreTarget = nil } }),
        presenting: restoreTarget
      ) { snap in
        Button("취소", role: .cancel) {}
        Button("복원 실행", role: .destructive) {
          Task { await model.restoreFromDrive(snap) }
        }
      } message: { snap in
        Text(
          "\(snap.displayDate) 백업(사진 \(snap.manifest.files.count)개)으로 복원합니다. 현재 보관함은 안전을 위해 별도 폴더로 보존된 뒤 교체됩니다.")
      }
      GroupBox {
        HStack(alignment: .top, spacing: 14) {
          Image(systemName: "externaldrive").font(.title2).foregroundStyle(.secondary)
          VStack(alignment: .leading, spacing: 6) {
            Text("이 Mac에 백업").font(.headline)
            Text("인터넷 연결 없이 전체 보관함을 ZIP으로 저장합니다.").font(.caption).foregroundStyle(.secondary)
          }
          Spacer()
          Button("ZIP 저장") { model.startBackup(local: true) }.disabled(
            model.working || drive.busy)
        }.padding(12)
      }
      if model.working {
        Label(model.status, systemImage: "arrow.triangle.2.circlepath").font(.caption)
      }
    }
  }

  private func loadSnapshots() {
    loadingSnapshots = true
    Task {
      defer { loadingSnapshots = false }
      do {
        snapshots = try await drive.listRemoteSnapshots()
        if snapshots.isEmpty {
          drive.message = "Drive에서 복원할 수 있는 백업을 찾지 못했습니다."
        }
      } catch {
        model.error = error.localizedDescription
      }
    }
  }
}

struct DriveSetupSection: View {
  @ObservedObject var model: AppModel
  @ObservedObject var drive: Drive
  @Binding var auto: Bool
  @Binding var confirmDisconnect: Bool

  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      Text("처음 한 번 Google Cloud의 데스크톱 앱 OAuth 파일이 필요합니다.").font(.callout)
      Text(
        "1. 프로젝트에서 Google Drive API를 사용 설정합니다.\n2. OAuth 동의 화면과 테스트 사용자를 설정합니다.\n3. ‘데스크톱 앱’ OAuth 클라이언트를 만들고 JSON을 내려받습니다."
      ).font(.caption).foregroundStyle(.secondary)
      HStack {
        Button("1. OAuth 파일 선택") {
          if let url = chooseFile(types: ["json"])?.first {
            model.perform {
              try drive.loadClient(url)
              auto = false
            }
          }
        }
        Button("2. 브라우저에서 로그인") { Task { await drive.connect() } }
      }.disabled(drive.busy || model.working)
      HStack {
        Link(
          "Google Cloud 열기",
          destination: URL(string: "https://console.cloud.google.com/apis/credentials")!)
        Spacer()
        if drive.connected {
          Button("연결 해제…", role: .destructive) { confirmDisconnect = true }.disabled(
            drive.busy || model.working)
        }
      }
      Text("토큰은 Mac 키체인에 저장합니다. 테스트 모드에서 인증이 만료되면 다시 연결하세요.").font(.caption).foregroundStyle(
        .secondary)
    }
  }
}

struct LibrarySettingsSection: View {
  @ObservedObject var model: AppModel

  var body: some View {
    VStack(alignment: .leading, spacing: 18) {
      Label("이 Mac의 보관함", systemImage: "folder").font(.headline)
      Text("가져온 스캔은 보관함에 복사됩니다. 외부 원본을 이동해도 앱에 보관한 사진은 볼 수 있습니다.").foregroundStyle(.secondary)
      LabeledContent("보관된 롤", value: "\(model.rolls.count)개")
      LabeledContent("프레임", value: "\(model.frames.count)개")
      Button("Finder에서 보관함 열기") { NSWorkspace.shared.open(model.store.root) }
      DisclosureGroup("보관함 경로") {
        Text(model.store.root.path).font(.caption.monospaced()).textSelection(.enabled).padding(
          .top, 8)
      }
      Divider()
      Text("복구 안내").font(.headline)
      Text(
        "복구할 때는 앱을 종료하고 ZIP 안의 DB와 images 폴더를 함께 교체하세요. 먼저 현재 보관함을 복사해 보존하세요. 자세한 절차는 사용 안내에 있습니다."
      ).font(.callout).foregroundStyle(.secondary)
    }.padding(12)
  }
}

struct MapSettingsSection: View {
  @ObservedObject var model: AppModel
  @ObservedObject private var maps = MapSettings.shared
  @State private var mapKeyDraft = ""

  var body: some View {
    VStack(alignment: .leading, spacing: 16) {
      Label("지도 공급자", systemImage: "map").font(.headline)
      Picker("기본 지도", selection: $maps.provider) {
        ForEach(MapProvider.allCases) { item in
          Text(item.label).tag(item)
        }
      }.pickerStyle(.radioGroup)
      Text("Apple 지도는 별도 API 키 없이 바로 사용할 수 있습니다. Google 지도를 선택하고 키가 비어 있으면 Apple 지도로 동작합니다.")
        .font(.caption).foregroundStyle(.secondary)
      Divider()
      Label("Google 지도 (선택 사항)", systemImage: "key").font(.headline)
      Text("촬영 위치를 Google 지도에서 보고, 클릭하거나 장소를 검색해 지정합니다.")
      SecureField("Google Maps API 키", text: $mapKeyDraft).textFieldStyle(.roundedBorder)
      HStack {
        Button("키 저장") {
          model.perform {
            try maps.save(mapKeyDraft)
            model.status = "Google 지도 설정을 저장했습니다."
          }
        }.buttonStyle(.borderedProminent)
        Button("연결 해제") {
          model.perform {
            try maps.save("")
            mapKeyDraft = ""
          }
        }.disabled(maps.key.isEmpty)
        Spacer()
        Label(
          maps.key.isEmpty ? "설정 전" : "키 저장됨",
          systemImage: maps.key.isEmpty ? "circle" : "checkmark.circle"
        ).font(.caption).foregroundStyle(.secondary)
      }
      Text(
        "Drive OAuth 파일과 다른 키입니다. Google Cloud에서 Maps JavaScript API를 사용 설정하고 API 키를 만드세요. 장소 검색을 쓰려면 Geocoding API도 사용 설정하세요."
      ).font(.callout).foregroundStyle(.secondary)
      DisclosureGroup("처음 연결하는 방법") {
        VStack(alignment: .leading, spacing: 10) {
          Text(
            "1. Google Cloud 프로젝트에서 결제 계정을 연결합니다.\n2. Maps JavaScript API와 Geocoding API를 켭니다.\n3. API 키를 만들고 위에 저장합니다.\n4. 웹사이트 제한에 아래 주소를 등록하고, API 제한은 위 두 API로 설정합니다."
          ).font(.caption)
          Text("http://127.0.0.1:39871/*").font(.caption.monospaced()).textSelection(.enabled)
          Text(
            "API 사용량에 따라 Google 요금이 발생할 수 있습니다. Google Cloud에서 사용량·할당량을 관리하세요. 키는 Mac 키체인에 저장되며 ZIP 백업에 포함하지 않습니다."
          ).font(.caption).foregroundStyle(.secondary)
          Link(
            "Google Maps 설정 안내",
            destination: URL(
              string: "https://developers.google.com/maps/documentation/javascript/get-api-key")!)
          Link(
            "Google Cloud 콘솔",
            destination: URL(string: "https://console.cloud.google.com/apis/credentials")!)
        }.padding(.top, 8)
      }
      Text("지도를 사용하면 표시할 촬영 좌표와 검색어가 Google에 전달됩니다. 좌표만 직접 입력하는 기능은 지도 키 없이도 사용할 수 있습니다.").font(
        .caption
      ).foregroundStyle(.secondary)
    }.padding(12)
      .onAppear { mapKeyDraft = maps.key }
  }
}

struct AdvancedSettingsSection: View {
  @AppStorage("exiftool") private var exiftool = ""
  @State private var showTechnical = false

  var body: some View {
    VStack(alignment: .leading, spacing: 18) {
      Label("원본 메타데이터 기록", systemImage: "doc.badge.gearshape").font(.headline)
      Text("별도 설정 없이 사용할 수 있습니다.")
      Text("JPEG/TIFF 원본에 기록하기 전 변경 전 사본을 자동으로 백업합니다. 사진을 재압축하지 않습니다.").foregroundStyle(.secondary)
      Label(
        OriginalWriter.tool.isEmpty ? "기록 도구를 찾지 못했습니다." : "기록 도구 준비됨",
        systemImage: OriginalWriter.tool.isEmpty ? "exclamationmark.triangle" : "checkmark.circle")
      DisclosureGroup("다른 기록 도구 사용", isExpanded: $showTechnical) {
        VStack(alignment: .leading, spacing: 10) {
          Text("앱에 ExifTool이 포함되어 있습니다. 다른 버전이 필요한 경우에만 변경하세요.").font(.caption).foregroundStyle(
            .secondary)
          HStack {
            TextField("ExifTool 실행 파일 경로", text: $exiftool).textFieldStyle(.roundedBorder)
            Button("선택") { if let url = chooseFile(types: [])?.first { exiftool = url.path } }
          }
          Button("기본 도구 사용") { exiftool = "" }.disabled(exiftool.isEmpty)
          Text(OriginalWriter.tool).font(.caption.monospaced()).textSelection(.enabled)
          Link("ExifTool 공식 사이트", destination: URL(string: "https://exiftool.org/")!)
        }.padding(.top, 8)
      }
      Divider()
      Text("Google 접근 권한").font(.headline)
      Text("앱이 만든 Drive 파일에 접근하는 권한만 요청합니다. Google 계정에서 접근 권한을 철회할 수 있습니다.").font(.callout)
        .foregroundStyle(.secondary)
      Link("Google 연결 권한 관리", destination: URL(string: "https://myaccount.google.com/connections")!)
    }.padding(12)
  }
}
