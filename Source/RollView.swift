import AppKit
import SwiftUI
import UniformTypeIdentifiers

private struct ScanImportRequest: Identifiable {
  let id = UUID()
  let prepared: PreparedScanImport
}

struct RollView: View {
  @ObservedObject var model: AppModel
  let roll: Roll
  @State var selected: String?
  @State private var scanImport: ScanImportRequest?
  @State private var activeTempDir: URL?
  @State var showStrip = false
  @AppStorage("frameLayout") private var layout = "grid"
  var frames: [Frame] { model.frames(in: roll.id) }
  var body: some View {
    VStack(alignment: .leading, spacing: 14) {
      VStack(alignment: .leading, spacing: 10) {
        HStack(alignment: .top, spacing: 12) {
          VStack(alignment: .leading, spacing: 8) {
            Text(roll.title).font(.largeTitle.bold()).lineLimit(2)
            HStack(spacing: 6) {
              MetadataChip("\(frames.count) 프레임", icon: "film")
              if !roll.filmDescription.isEmpty {
                MetadataChip(roll.filmDescription, icon: "camera.filters")
              }
              if !roll.camera.isEmpty {
                MetadataChip(roll.camera, icon: "camera")
              }
              if !roll.storage.isEmpty {
                let isAtLab = roll.storage == PickupReminder.storage
                MetadataChip(
                  isAtLab ? "현상소 보관 중" : roll.storage,
                  icon: isAtLab ? "clock.badge.exclamationmark" : "archivebox",
                  tint: isAtLab ? FilmTheme.accent : .secondary,
                  background: isAtLab ? FilmTheme.accent.opacity(0.12) : FilmTheme.surface
                )
              }
              Button("롤 정보 수정") { model.editingRoll = roll }
                .buttonStyle(.link)
                .font(.caption.weight(.medium))
                .padding(.leading, 4)
            }
          }
          Spacer()
          HStack(spacing: 8) {
            Button(action: toggleLayout) {
              Image(systemName: layout == "grid" ? "rectangle.split.1x2" : "square.grid.2x2")
            }
            .buttonStyle(.bordered)
            .help(layout == "grid" ? "1-shot 집중 보기로 전환 (V)" : "격자 보기로 전환 (V)")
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
        }
        Divider()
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
      .sheet(
        item: $scanImport,
        onDismiss: {
          if let dir = activeTempDir {
            try? FileManager.default.removeItem(at: dir)
            activeTempDir = nil
          }
        }
      ) { request in
        MappingView(
          model: model,
          roll: roll,
          urls: request.prepared.urls,
          recordOriginalPaths: request.prepared.recordOriginalPaths
        )
      }
      .onDrop(of: [.fileURL], isTargeted: nil) { providers in
        handleDrop(providers)
      }
      .sheet(isPresented: $showStrip) { StripView(model: model, roll: roll) }
  }
  private func toggleLayout() { layout = layout == "grid" ? "focus" : "grid" }
  private func card(_ frame: Frame) -> some View {
    let isSelected = selected == frame.id
    return Button {
      NSApp.keyWindow?.makeFirstResponder(nil)
      selected = frame.id
      if layout == "grid" { layout = "focus" }
    } label: {
      VStack(alignment: .leading, spacing: 6) {
        Group {
          if let url = model.store.imageURL(frame) {
            PhotoThumbnail(url: url)
          } else {
            Image(systemName: "photo")
              .foregroundStyle(.secondary)
              .frame(maxWidth: .infinity)
              .frame(height: 100)
              .background(FilmTheme.surface)
          }
        }
        .clipShape(RoundedRectangle(cornerRadius: FilmTheme.thumbRadius))
        HStack(spacing: 5) {
          Text(String(format: "%02d", frame.number))
            .font(.system(size: 12, weight: isSelected ? .bold : .medium, design: .monospaced))
            .foregroundStyle(isSelected ? FilmTheme.accent : .primary)
          Spacer()
          if !frame.notes.isEmpty {
            Image(systemName: "text.alignleft")
              .font(.system(size: 9))
              .foregroundStyle(.secondary)
          }
          if frame.latitude != nil {
            Image(systemName: "location.fill")
              .font(.system(size: 9))
              .foregroundStyle(FilmTheme.accent)
          }
        }
        .padding(.horizontal, 2)
      }
      .padding(6)
      .background(
        isSelected ? FilmTheme.accent.opacity(0.08) : FilmTheme.surface,
        in: RoundedRectangle(cornerRadius: FilmTheme.cardRadius)
      )
      .overlay {
        RoundedRectangle(cornerRadius: FilmTheme.cardRadius)
          .strokeBorder(isSelected ? FilmTheme.accent : FilmTheme.hairline, lineWidth: isSelected ? 1.75 : 0.75)
      }
    }.buttonStyle(.plain)
  }
  private func selectScans() {
    if let urls = chooseFile(types: ScanImportHelper.pickerTypes, multiple: true) {
      startScanImport(from: urls)
    }
  }

  private func startScanImport(from urls: [URL]) {
    model.perform {
      let prepared = try ScanImportHelper.prepare(from: urls)
      activeTempDir = prepared.temporaryDirectory
      scanImport = ScanImportRequest(prepared: prepared)
    }
  }

  private func handleDrop(_ providers: [NSItemProvider]) -> Bool {
    guard !model.working else { return false }
    let fileProviders = providers.filter {
      $0.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier)
    }
    guard !fileProviders.isEmpty else { return false }
    Task {
      var urls: [URL] = []
      for provider in fileProviders {
        if let url = await loadDroppedFileURL(provider) {
          urls.append(url)
        }
      }
      guard !urls.isEmpty else { return }
      startScanImport(from: urls)
    }
    return true
  }

  private func loadDroppedFileURL(_ provider: NSItemProvider) async -> URL? {
    await withCheckedContinuation { continuation in
      provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
        if let data = item as? Data,
          let url = URL(dataRepresentation: data, relativeTo: nil)
        {
          continuation.resume(returning: url)
        } else if let url = item as? URL {
          continuation.resume(returning: url)
        } else {
          continuation.resume(returning: nil)
        }
      }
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
