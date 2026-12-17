import AppKit
import Combine
import SwiftUI

struct ContentView: View {
  @ObservedObject var model: AppModel
  @State var search = ""
  @AppStorage("simpleRollList") private var simpleRollList = false
  @AppStorage("rollSort") private var rollSort = "name"
  @AppStorage("rollSortDescending") private var descending = false
  @AppStorage("rollGroupCompany") private var groupCompany = false

  private var visibleRolls: [Roll] {
    RollListQuery.filterAndSort(
      model.rolls, search: search, sortBy: rollSort, descending: descending)
  }

  let timer = Timer.publish(every: 60, on: .main, in: .common).autoconnect()

  var body: some View {
    let displayedRolls = visibleRolls
    NavigationSplitView {
      VStack(alignment: .leading, spacing: 12) {
        HStack(spacing: 8) {
          Text("FILM ARCHIVE")
            .font(.system(size: 11, weight: .bold, design: .monospaced))
            .tracking(1.4)
            .foregroundStyle(.secondary)
          Spacer()
          Menu {
            Picker("롤 목록 보기", selection: $simpleRollList) {
              Text("기존뷰").tag(false)
              Text("심플뷰").tag(true)
            }
            Divider()
            Picker("정렬 기준", selection: $rollSort) {
              Text("이름순").tag("name")
              Text("추가된 순서").tag("added")
            }
            Picker("정렬 방향", selection: $descending) {
              Text("오름차순").tag(false)
              Text("내림차순").tag(true)
            }
            Divider()
            Toggle("회사별로 모아보기", isOn: $groupCompany)
          } label: {
            Image(systemName: simpleRollList ? "list.bullet" : "list.bullet.rectangle")
          }.menuStyle(.borderlessButton).fixedSize().help("롤 목록 보기 · 기존뷰 / 심플뷰")
          Button(action: model.addRoll) { Label("새 롤", systemImage: "plus") }
            .labelStyle(.iconOnly).buttonStyle(.borderless).help("새 롤 만들기 (⌘N)")
        }.padding(.horizontal, 14)

        HStack(spacing: 6) {
          Image(systemName: "magnifyingglass")
            .font(.system(size: 12))
            .foregroundStyle(.secondary)
          TextField("롤 이름 · 필름 · 보관 위치", text: $search)
            .textFieldStyle(.plain)
            .font(.callout)
          if !search.isEmpty {
            Button {
              search = ""
            } label: {
              Image(systemName: "xmark.circle.fill")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .help("검색어 지우기")
          }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(FilmTheme.surface, in: RoundedRectangle(cornerRadius: 8))
        .overlay {
          RoundedRectangle(cornerRadius: 8).strokeBorder(FilmTheme.hairline, lineWidth: 0.75)
        }
        .padding(.horizontal, 12)

        List(selection: $model.selectedRollID) {
          if groupCompany {
            ForEach(RollListQuery.groupedByCompany(displayedRolls)) { group in
              Section(group.company) {
                ForEach(group.rolls) { r in rollRow(r) }
              }
            }
          } else {
            ForEach(displayedRolls) { r in rollRow(r) }
          }
        }
      }.padding(.top, 12).navigationSplitViewColumnWidth(min: 240, ideal: 280)
    } detail: {
      if let r = model.rolls.first(where: { $0.id == model.selectedRollID }) {
        RollView(model: model, roll: r).id(r.id)
      } else {
        emptyState
      }
    }
    .safeAreaInset(edge: .bottom) {
      VStack(spacing: 0) {
        Divider()
        HStack(spacing: 8) {
          if model.working {
            ProgressView().controlSize(.mini)
          } else {
            Circle().fill(.green).frame(width: 7, height: 7)
          }
          Text(model.status).font(.caption).lineLimit(1).truncationMode(.tail)
          Spacer()
          Text("\(model.rolls.count)롤 · \(model.frames.count)프레임")
            .font(.system(size: 11, weight: .medium, design: .monospaced))
            .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(.bar)
      }
    }
    .toolbar {
      ToolbarItem {
        Button {
          model.settingsPage = .backup
        } label: {
          Label("설정", systemImage: "gearshape")
        }
      }
    }
    .sheet(item: $model.editingRoll) { roll in RollEditor(model: model, roll: roll) }
    .sheet(item: $model.settingsPage) { page in
      SettingsView(model: model, drive: model.drive, initialPage: page)
    }
    .alert(
      "확인해 주세요",
      isPresented: Binding(get: { model.error != nil }, set: { if !$0 { model.error = nil } })
    ) {
      Button("확인") { model.error = nil }
    } message: {
      Text(model.error ?? "")
    }
    .onReceive(timer) { _ in model.autoBackup() }
    .frame(minWidth: 1040, minHeight: 680)
  }

  private var emptyState: some View {
    VStack(spacing: 24) {
      ZStack {
        Circle()
          .fill(FilmTheme.accent.opacity(0.10))
          .frame(width: 112, height: 112)
        Circle()
          .strokeBorder(FilmTheme.accent.opacity(0.22), lineWidth: 1)
          .frame(width: 112, height: 112)
        Image(systemName: "film.stack")
          .font(.system(size: 48, weight: .light))
          .foregroundStyle(FilmTheme.accent)
          .accessibilityHidden(true)
      }
      VStack(spacing: 8) {
        Text("필름 아카이브").font(.largeTitle.bold())
        Text("한 롤의 기억을 차곡차곡 모아보세요.")
          .font(.title3).foregroundStyle(.secondary)
      }
      Button(action: model.addRoll) {
        Label("필름 등록", systemImage: "plus").padding(.horizontal, 16)
      }.buttonStyle(.borderedProminent).controlSize(.large)
      if !model.rolls.isEmpty {
        MetadataChip(
          "\(model.rolls.count)롤 · \(model.frames.count)프레임 보관 중 — 왼쪽에서 롤을 선택하세요",
          icon: "tray.full"
        )
      }
      HStack(spacing: 14) {
        Label("⌘N 새 롤", systemImage: "command")
        Label("V 격자/집중 전환", systemImage: "rectangle.grid.2x2")
      }
      .font(.caption2)
      .foregroundStyle(.tertiary)
    }
    .padding(40)
    .frame(maxWidth: .infinity, maxHeight: .infinity)
  }

  private func rollRow(_ r: Roll) -> some View {
    let count = model.frameCounts[r.id, default: 0]
    let isAtLab = r.storage == PickupReminder.storage
    return VStack(alignment: .leading, spacing: 5) {
      HStack(alignment: .firstTextBaseline, spacing: 6) {
        Text(r.title)
          .font(.headline)
          .lineLimit(1)
        Spacer(minLength: 4)
        Text("\(count)")
          .font(.system(size: 11, weight: .semibold, design: .monospaced))
          .foregroundStyle(.secondary)
          .padding(.horizontal, 6)
          .padding(.vertical, 1.5)
          .background(FilmTheme.surface, in: Capsule())
      }
      if !simpleRollList {
        HStack(spacing: 6) {
          if !r.camera.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            Label(r.camera, systemImage: "camera")
              .font(.caption)
              .foregroundStyle(.secondary)
              .lineLimit(1)
          }
          if isAtLab {
            Text("현상소 보관")
              .font(.caption2.weight(.medium))
              .foregroundStyle(FilmTheme.accent)
              .padding(.horizontal, 5)
              .padding(.vertical, 1)
              .background(FilmTheme.accent.opacity(0.12), in: RoundedRectangle(cornerRadius: 4))
          } else if !r.storage.isEmpty {
            Label(r.storage, systemImage: "archivebox")
              .font(.caption2)
              .foregroundStyle(.secondary)
              .lineLimit(1)
          } else if r.camera.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            Text("촬영 · 보관 정보 미입력")
              .font(.caption2)
              .foregroundStyle(.tertiary)
          }
        }
      }
    }
    .padding(.vertical, 5)
    .tag(r.id)
  }
}
