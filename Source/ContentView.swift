import AppKit
import SwiftUI

struct ContentView: View {
  @ObservedObject var model: AppModel
  @State var search = ""
  @AppStorage("simpleRollList") private var simpleRollList = false
  @AppStorage("rollSort") private var rollSort = "name"
  @AppStorage("rollSortDescending") private var descending = false
  @AppStorage("rollGroupCompany") private var groupCompany = false
  private var visibleRolls: [Roll] {
    let formatter = ISO8601DateFormatter()
    let dates = rollSort == "added" ? Dictionary(uniqueKeysWithValues: model.rolls.map { ($0.id, formatter.date(from: $0.created) ?? .distantPast) }) : [:]
    return model.rolls.filter {
      search.isEmpty || "\($0.title) \($0.filmDescription) \($0.camera) \($0.storage)".localizedCaseInsensitiveContains(search)
    }.sorted {
      let order: ComparisonResult
      if rollSort == "added" {
        let a = dates[$0.id] ?? .distantPast
        let b = dates[$1.id] ?? .distantPast
        order = a == b ? $0.title.localizedStandardCompare($1.title) : (a < b ? .orderedAscending : .orderedDescending)
      } else { order = $0.title.localizedStandardCompare($1.title) }
      if order == .orderedSame { return $0.id < $1.id }
      return descending ? order == .orderedDescending : order == .orderedAscending
    }
  }
  private var companies: [String] { Set(visibleRolls.map(\.company)).sorted { $0.localizedStandardCompare($1) == .orderedAscending } }
  let timer = Timer.publish(every: 60, on: .main, in: .common).autoconnect()
  var body: some View {
    NavigationSplitView {
      VStack(alignment: .leading, spacing: 14) {
        HStack {
          Text("FILM ARCHIVE").font(.caption.weight(.bold)).foregroundStyle(.secondary)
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
        }.padding(.horizontal)
        TextField("롤 이름 · 필름 · 보관 위치 검색", text: $search).textFieldStyle(.roundedBorder).padding(
          .horizontal)
        List(selection: $model.selectedRollID) {
          if groupCompany {
            ForEach(companies, id: \.self) { company in
              Section(company) {
                ForEach(visibleRolls.filter { $0.company == company }) { r in rollRow(r) }
              }
            }
          } else {
            ForEach(visibleRolls) { r in rollRow(r) }
          }
        }
      }.padding(.top).navigationSplitViewColumnWidth(min: 230, ideal: 270)
    } detail: {
      if let r = model.rolls.first(where: { $0.id == model.selectedRollID }) {
        RollView(model: model, roll: r).id(r.id)
      } else {
        VStack(spacing: 24) {
          Image(systemName: "film.stack")
            .font(.system(size: 64, weight: .light)).foregroundStyle(.orange)
            .accessibilityHidden(true)
          VStack(spacing: 10) {
            Text("필름 아카이브").font(.largeTitle.bold())
            Text("한 롤의 기억을 차곡차곡 모아보세요.")
              .font(.title3).foregroundStyle(.secondary)
          }
          Button(action: model.addRoll) {
            Label("필름 등록", systemImage: "plus").padding(.horizontal, 16)
          }.buttonStyle(.borderedProminent).controlSize(.large)
          if !model.rolls.isEmpty {
            VStack(spacing: 6) {
              Text("\(model.rolls.count)롤 · \(model.frames.count)프레임 보관 중")
              Text("왼쪽에서 필름을 선택해 사진을 둘러보세요.")
            }.font(.callout).foregroundStyle(.secondary)
          }
        }.padding(40).frame(maxWidth: .infinity, maxHeight: .infinity)
      }
    }
    .safeAreaInset(edge: .bottom) {
      HStack {
        Circle().fill(model.working ? .orange : .green).frame(width: 7, height: 7)
        Text(model.status).font(.caption).lineLimit(2)
        Spacer()
        Text("\(model.rolls.count)롤 · \(model.frames.count)프레임").font(.caption).foregroundStyle(
          .secondary)
      }.padding(10).background(.bar)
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
  private func rollRow(_ r: Roll) -> some View {
            VStack(alignment: .leading, spacing: 5) {
              Text(r.title).font(.headline)
              if !simpleRollList {
                Text(r.camera.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "카메라 미입력" : r.camera)
                  .font(.caption).foregroundStyle(.secondary)
                Text(
                  "\(model.frameCounts[r.id, default: 0]) 프레임 · \(r.storage.isEmpty ? "보관 위치 미입력":r.storage)"
                ).font(.caption2).foregroundStyle(.secondary)
              }
            }.padding(.vertical, 6).tag(r.id)
  }

}
