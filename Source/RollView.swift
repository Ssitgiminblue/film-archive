import AppKit
import SwiftUI

private struct ScanImportRequest: Identifiable {
  let id = UUID()
  let urls: [URL]
}

struct RollView: View {
  @ObservedObject var model: AppModel
  let roll: Roll
  @State var selected: String?
  @State private var scanImport: ScanImportRequest?
  @State var showStrip = false
  @AppStorage("frameLayout") private var layout = "grid"
  var frames: [Frame] { model.frames(in: roll.id) }
  var body: some View {
    VStack(alignment: .leading, spacing: 16) {
      HStack(alignment: .top) {
        VStack(alignment: .leading, spacing: 5) {
          Text(roll.title).font(.largeTitle.bold()).lineLimit(2)
          Text(
            (["\(frames.count) 프레임", roll.filmDescription, roll.camera].filter { !$0.isEmpty })
              .joined(
                separator: " · ")
          ).foregroundStyle(.secondary)
          Button("롤 정보 수정") { model.editingRoll = roll }.buttonStyle(.link)
        }
        Spacer()
        Button {
          selectScans()
        } label: {
          Label("스캔 가져오기", systemImage: "photo.badge.plus")
        }.buttonStyle(.borderedProminent).disabled(model.working)
        Menu("더 보기") {
          Button("격자 / 집중 보기 전환 (V)") { toggleLayout() }
          Divider()
          Button("모바일 촬영 기록 가져오기…") { model.importMobile(roll) }
          Button("스트립 검출 · 분할…") { showStrip = true }
          Divider()
          Button("빈 프레임 추가") { model.addFrame(roll) }
          Divider()
          Button("QR 라벨 저장…") { exportLabel() }
          Button("모바일 JSON 양식 저장…") { exportTemplate() }
        }.menuStyle(.borderedButton).disabled(model.working)

      }
      if layout == "grid" {
        FilmGallery(frames: frames, store: model.store, selected: selected) { frame in
          NSApp.keyWindow?.makeFirstResponder(nil)
          selected = frame.id
          layout = "focus"
        }
      } else {
        HSplitView {
          ScrollViewReader { reader in
            ScrollView {
              LazyVStack(spacing: 14) { ForEach(frames) { frame in card(frame).id(frame.id) } }
                .padding(8)
            }
            .onChange(of: selected, initial: true) { _, id in
              if let id { withAnimation { reader.scrollTo(id, anchor: .center) } }
            }
          }.frame(minWidth: 150, idealWidth: 190, maxWidth: 240)
          if let frame = frames.first(where: { $0.id == selected }) {
            FrameView(model: model, roll: roll, frame: frame).id(frame.id).frame(
              minWidth: 400, maxWidth: .infinity)
          } else {
            Text("프레임을 선택하세요.").foregroundStyle(.secondary).frame(
              maxWidth: .infinity, maxHeight: .infinity)
          }
        }
      }
    }.padding(24)
      .background(ViewModeShortcut(toggle: toggleLayout).frame(width: 0, height: 0))
      .onAppear { if selected == nil { selected = frames.first?.id } }
      .onChange(of: layout) { _, value in
        if value == "focus", selected == nil { selected = frames.first?.id }
      }
      .onChange(of: frames.map(\.id)) { _, ids in
        if !ids.contains(selected ?? "") { selected = ids.first }
      }
      .sheet(item: $scanImport) { request in
        MappingView(model: model, roll: roll, urls: request.urls)
      }
      .sheet(isPresented: $showStrip) { StripView(model: model, roll: roll) }
  }
  private func toggleLayout() { layout = layout == "grid" ? "focus" : "grid" }
  private func card(_ frame: Frame) -> some View {
    Button {
      NSApp.keyWindow?.makeFirstResponder(nil)
      selected = frame.id
      if layout == "grid" { layout = "focus" }
    } label: {
      VStack(alignment: .leading, spacing: 7) {
        if let url = model.store.imageURL(frame) {
          PhotoThumbnail(url: url)
        } else {
          Image(systemName: "photo").frame(maxWidth: .infinity).frame(height: 100).background(
            .quaternary)
        }
        HStack {
          Text(String(format: "%02d", frame.number)).font(.headline.monospacedDigit())
          Spacer()
          if frame.latitude != nil { Image(systemName: "location.fill").foregroundStyle(.orange) }
        }
      }.padding(5).background(
        RoundedRectangle(cornerRadius: 9).stroke(
          selected == frame.id ? Color.orange : Color.clear, lineWidth: 2))
    }.buttonStyle(.plain)
  }
  private func selectScans() {
    if let urls = chooseFile(types: ["jpg", "jpeg", "tif", "tiff", "png", "heic"], multiple: true) {
      scanImport = ScanImportRequest(
        urls: urls.sorted {
          $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending
        })
    }
  }
  private func exportLabel() {
    model.perform {
      if let out = saveFile(name: "roll-\(roll.id.prefix(8))-label.png", type: "png") {
        try Imaging.label(roll, to: out)
        model.status = "QR 라벨을 저장했습니다."
      }
    }
  }
  private func exportTemplate() {
    model.perform {
      guard let out = saveFile(name: "mobile-template.json", type: "json") else { return }
      let sample = MobileImport(
        schemaVersion: 1, rollID: roll.id,
        frames: [
          MobileFrame(
            number: 1, capturedAt: nil, latitude: nil, longitude: nil, lens: nil, aperture: nil,
            shutter: nil, notes: "실제 촬영 기록을 입력하세요")
        ])
      let encoder = JSONEncoder()
      encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
      try encoder.encode(sample).write(to: out, options: .atomic)
    }
  }
}
