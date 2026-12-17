import SwiftUI

struct RollEditor: View {
  @ObservedObject var model: AppModel
  let isNew: Bool
  let original: Roll
  let initial: RollDraft
  @State private var draft: RollDraft
  @State private var error: String?
  @State private var discard = false
  @Environment(\.dismiss) private var dismiss
  init(model: AppModel, roll: Roll) {
    self.model = model
    isNew = !model.rolls.contains { $0.id == roll.id }
    original = roll
    let initial = RollDraft(roll)
    self.initial = initial
    _draft = State(initialValue: initial)
  }
  private var preview: String {
    (try? draft.resolved(among: model.rolls).title)
      ?? (draft.value.usesAutomaticName ? "필름 이름과 감도를 입력하세요" : "롤 이름을 입력하세요")
  }
  private var suggestedNumber: Int { Roll.nextNumber(for: draft.value, among: model.rolls) }
  var body: some View {
    VStack(spacing: 0) {
      HStack {
        VStack(alignment: .leading, spacing: 4) {
          Text(isNew ? "새 롤" : "롤 정보").font(.title2.bold())
          Text("입력한 내용은 저장할 때 적용됩니다.").font(.caption).foregroundStyle(.secondary)
        }
        Spacer()
      }.padding(24)
      Divider()
      ScrollView {
        VStack(alignment: .leading, spacing: 22) {
          VStack(alignment: .leading, spacing: 12) {
            HStack {
              Text("저장할 롤 이름").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
              Spacer()
              Picker(
                "이름 방식",
                selection: Binding(
                  get: { draft.value.usesAutomaticName }, set: { draft.value.automaticName = $0 })
              ) {
                Text("자동 생성").tag(true)
                Text("직접 입력").tag(false)
              }.labelsHidden().pickerStyle(.segmented).frame(width: 200)
            }
            if draft.value.usesAutomaticName {
              Text(preview).font(.title3.bold()).textSelection(.enabled).fixedSize(
                horizontal: false, vertical: true)
            } else {
              TextField("롤 이름", text: $draft.value.title)
            }
            Text("필름 감도 (판형) (현상 방법) - 번째 번호 · 35mm는 생략").font(.caption2).foregroundStyle(
              .secondary)
          }.padding(16).frame(maxWidth: .infinity, alignment: .leading).background(
            FilmTheme.accent.opacity(0.08)
          ).clipShape(RoundedRectangle(cornerRadius: 12)).overlay {
            RoundedRectangle(cornerRadius: 12)
              .strokeBorder(FilmTheme.accent.opacity(0.24), lineWidth: 0.75)
          }
          VStack(alignment: .leading, spacing: 14) {
            SectionHeaderLabel(title: "필름", icon: "film")
            HStack(alignment: .top, spacing: 16) {
              field("필름 이름", hint: "Kodak UltraMax", text: $draft.value.film)
              field("감도", hint: "400 / 250D / 800T", text: optional(\.filmSpeed)).frame(width: 175)
            }
            HStack(alignment: .top, spacing: 16) {
              VStack(alignment: .leading, spacing: 6) {
                Text("판형").font(.caption).foregroundStyle(.secondary)
                HStack {
                  TextField("35mm", text: optional(\.filmFormat))
                  Menu {
                    ForEach(["35mm", "120", "220", "4×5", "8×10"], id: \.self) { value in
                      Button(value) { draft.value.filmFormat = value }
                    }
                  } label: {
                    Image(systemName: "chevron.down")
                  }.menuStyle(.borderlessButton).fixedSize()
                }
              }.frame(width: 175)
              field("현상 방법 · 선택", hint: "비워 두거나 C-41 / ECN-2", text: optional(\.development))
            }
            HStack {
              Text("롤 번호").font(.caption).foregroundStyle(.secondary)
              if draft.automaticNumber {
                Text("\(suggestedNumber)번째").fontWeight(.medium)
              } else {
                TextField("1", text: $draft.numberText).frame(width: 80)
                Text("번째").foregroundStyle(.secondary)
              }
              Spacer()
              Toggle("다음 번호 자동 지정", isOn: $draft.automaticNumber).toggleStyle(.checkbox)
            }
            field("추가 표기 · 선택", hint: "1 stop pushed / Expired", text: optional(\.nameSuffix))
          }
          Divider()
          VStack(alignment: .leading, spacing: 14) {
            SectionHeaderLabel(title: "촬영 · 보관", icon: "camera.aperture")
            if !isNew, let date = ISO8601DateFormatter().date(from: original.created) {
              LabeledContent("추가된 시간", value: date.formatted(date: .numeric, time: .shortened))
                .font(.caption).foregroundStyle(.secondary)
            }
            field("카메라 · 선택", hint: "Nikon F3", text: $draft.value.camera)
            VStack(alignment: .leading, spacing: 6) {
              Text("롤에 사용한 렌즈 · 선택").font(.caption).foregroundStyle(.secondary)
              TextField("렌즈를 한 줄에 하나씩 입력", text: optional(\.lenses), axis: .vertical).lineLimit(1...4)
            }
            VStack(alignment: .leading, spacing: 6) {
              Text("실물 보관 위치 · 상태").font(.caption).foregroundStyle(.secondary)
              HStack {
                TextField("서랍 A / 바인더 02 / 슬리브 07", text: $draft.value.storage)
                Menu("상태 선택") {
                  Button("현상소 보관 중 · 미수령") {
                    draft.value.storage = PickupReminder.storage
                  }
                  Button("미입력") { draft.value.storage = "" }
                }.fixedSize()
              }
              if draft.value.storage == PickupReminder.storage {
                Text("등록일부터 한 달 이내 수령 · 오전 9시 주간 알림, 마지막 7일은 매일 알림. 수령 후 보관 위치를 바꾸면 알림이 취소됩니다.")
                  .font(.caption).foregroundStyle(.secondary)
              }
            }
            VStack(alignment: .leading, spacing: 6) {
              Text("메모 · 선택").font(.caption).foregroundStyle(.secondary)
              TextField("롤에 남길 메모", text: $draft.value.notes, axis: .vertical).lineLimit(2...4)
            }
          }
        }.textFieldStyle(.roundedBorder).padding(24)
      }
      Divider()
      HStack {
        if let error {
          Text(error).font(.caption).foregroundStyle(.red).fixedSize(
            horizontal: false, vertical: true)
        }
        Spacer()
        Button("취소") { cancel() }.keyboardShortcut(.cancelAction)
        Button("저장") { save() }.buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
      }.padding(20)
    }.frame(width: 700, height: 730)
      .interactiveDismissDisabled(draft != initial)
      .alert("수정한 내용을 버릴까요?", isPresented: $discard) {
        Button("계속 편집", role: .cancel) {}
        Button("변경 버리기", role: .destructive) { dismiss() }
      } message: {
        Text("아직 저장하지 않은 변경 사항이 있습니다.")
      }
  }
  private func optional(_ key: WritableKeyPath<Roll, String?>) -> Binding<String> {
    Binding(
      get: { draft.value[keyPath: key] ?? (key == \.filmFormat ? "35mm" : "") },
      set: { draft.value[keyPath: key] = $0 })
  }
  private func field(_ label: String, hint: String, text: Binding<String>) -> some View {
    VStack(alignment: .leading, spacing: 6) {
      Text(label).font(.caption).foregroundStyle(.secondary)
      TextField(hint, text: text)
    }.frame(maxWidth: .infinity, alignment: .leading)
  }
  private func cancel() { if draft != initial { discard = true } else { dismiss() } }
  private func save() {
    do {
      let roll = try draft.resolved(among: model.rolls)
      // Detect other windows changing this roll during editing.
      let current = model.rolls.first(where: { $0.id == original.id })
      guard isNew ? current == nil : current == original else {
        throw ArchiveError("다른 창에서 이 롤을 수정했습니다. 편집 창을 닫고 다시 열어 주세요.")
      }
      try model.store.save(roll)
      try model.changed("롤 정보를 저장했습니다.")
      model.selectedRollID = roll.id
      Task {
        do { try await PickupReminder.sync(model.rolls, requestPermission: roll.storage == PickupReminder.storage) }
        catch { model.error = error.localizedDescription }
      }
      dismiss()
    } catch { self.error = error.localizedDescription }
  }
}
