import AppKit
import SwiftUI

struct FrameView: View {
  @ObservedObject var model: AppModel
  let roll: Roll
  let savedFrame: Frame
  @State private var frame: Frame
  @State private var lat: String
  @State private var lon: String
  @State private var showLocation = false
  @State private var showFile = false
  @State private var originalConfirm = false
  @State private var conflict = false
  @State private var showInspector = false
  @State private var showMetadataEditor = false
  @State private var ownLocationUpdate: Frame?
  init(model: AppModel, roll: Roll, frame: Frame) {
    self.model = model
    self.roll = roll
    self.savedFrame = frame
    _frame = State(initialValue: frame)
    _lat = State(initialValue: Self.coordinate(frame.latitude))
    _lon = State(initialValue: Self.coordinate(frame.longitude))
    _showLocation = State(initialValue: frame.latitude != nil)
  }
  private static func coordinate(_ value: Double?) -> String { value.map { String($0) } ?? "" }
  private var dirty: Bool {
    frame != savedFrame || lat != Self.coordinate(savedFrame.latitude)
      || lon != Self.coordinate(savedFrame.longitude)
  }
  private var canWriteOriginal: Bool {
    guard let path = frame.originalPath else { return false }
    return ["jpg", "jpeg", "tif", "tiff"].contains(
      URL(fileURLWithPath: path).pathExtension.lowercased())
  }
  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      HStack {
        Text(String(format: "프레임 %02d", frame.number)).font(.headline)
        Spacer()
        if dirty { Text("저장 전").font(.caption).foregroundStyle(.orange) }
        Button {
          showInspector = true
        } label: {
          Label("촬영 위치", systemImage: "mappin.and.ellipse")
        }
      }
      if let url = model.store.imageURL(frame) {
        ScanViewer(url: url).frame(maxWidth: .infinity, maxHeight: .infinity)
      } else {
        Label("스캔을 가져오면 사진이 여기에 표시됩니다.", systemImage: "photo")
          .foregroundStyle(.secondary).frame(maxWidth: .infinity, maxHeight: .infinity)
      }
      HStack(spacing: 10) {
        ScrollView(.horizontal, showsIndicators: false) {
          Text(FrameSummary.text(frame: savedFrame, roll: roll)).font(.caption).foregroundStyle(
            .secondary
          )
          .lineLimit(1).fixedSize(horizontal: true, vertical: false).textSelection(.enabled)
        }
        Button {
          showMetadataEditor = true
        } label: {
          Image(systemName: "square.and.pencil")
        }.buttonStyle(.plain).help("메타데이터 편집 및 파일에 기록")
      }.frame(height: 26)
    }.padding(.horizontal, 16).padding(.bottom, 8)
      .sheet(isPresented: $showInspector) {
        VStack(spacing: 0) {
          HStack {
            Text("프레임 \(frame.number) · 촬영 위치").font(.title2.bold())
            Spacer()
            Button("완료") { showInspector = false }
          }.padding(20)
          Divider()
          ScrollView {
            VStack(alignment: .leading, spacing: 16) {
              LocationPicker(model: model, latitude: $lat, longitude: $lon)
              Button("위치 저장") { saveLocation() }.buttonStyle(.borderedProminent)
            }.padding(20)
          }.disabled(model.working)
        }.frame(width: 560, height: 680)
      }
      .sheet(isPresented: $showMetadataEditor) {
        VStack(spacing: 0) {
          HStack {
            Text("프레임 \(frame.number) · 메타데이터").font(.title2.bold())
            Spacer()
            Button("완료") { showMetadataEditor = false }
          }.padding(20)
          Divider()
          ScrollView { inspectorContent.padding(20) }.disabled(model.working)
        }.frame(width: 560, height: 680)
      }
      .onChange(of: savedFrame) { old, new in
        if new == ownLocationUpdate {
          ownLocationUpdate = nil
          frame.latitude = new.latitude
          frame.longitude = new.longitude
          return
        }
        if frame == new
          || (frame == old && lat == Self.coordinate(old.latitude)
            && lon == Self.coordinate(old.longitude))
        {
          accept(new)
        } else {
          conflict = true
        }
      }
      .alert("원본에 메타데이터를 작성할까요?", isPresented: $originalConfirm) {
        Button("취소", role: .cancel) {}
        Button("백업 후 작성") {
          model.perform {
            try collect()
            let submitted = frame
            Task { await model.writeOriginal(submitted, roll: roll) }
          }
        }
      } message: {
        Text("같은 폴더에 변경 전 백업을 만듭니다. GPS가 기록된 사진을 공유하면 촬영 위치도 공개됩니다.\n\(frame.originalPath ?? "")")
      }
  }
  private var inspectorContent: some View {
    VStack(alignment: .leading, spacing: 18) {
      if conflict {
        VStack(alignment: .leading, spacing: 8) {
          Text("가져온 기록이 변경되었습니다. 편집 중인 내용을 확인하세요.").font(.caption).foregroundStyle(.orange)
          Button("가져온 기록으로 다시 불러오기") { accept(savedFrame) }
        }
      }
      Divider()
      VStack(alignment: .leading, spacing: 12) {
        Text("촬영 기록").font(.headline)
        LabeledContent("촬영 시각") {
          TextField("2026-10-27T14:30:00+09:00", text: $frame.capturedAt).frame(minWidth: 200)
        }
        LabeledContent("렌즈") { TextField("50mm f/1.8", text: $frame.lens) }
        HStack {
          VStack(alignment: .leading, spacing: 5) {
            Text("조리개").font(.caption).foregroundStyle(.secondary)
            TextField("2.8", text: $frame.aperture)
          }
          VStack(alignment: .leading, spacing: 5) {
            Text("셔터 속도").font(.caption).foregroundStyle(.secondary)
            TextField("1/250", text: $frame.shutter)
          }
        }
        TextField("촬영 메모", text: $frame.notes, axis: .vertical).lineLimit(2...4)

      }
      HStack {
        Button("촬영 기록 저장") { saveRecord() }.disabled(!dirty || model.working)
        Spacer()
        if dirty { Text("다른 프레임을 선택하기 전에 저장하세요.").font(.caption2).foregroundStyle(.secondary) }
      }
      Divider()
      VStack(alignment: .leading, spacing: 10) {
        Text("사진에 메타데이터 적용").font(.headline)
        Button("원본에 작성…") { originalConfirm = true }.buttonStyle(.borderedProminent).disabled(
          !canWriteOriginal || model.working || conflict)
        Text(
          canWriteOriginal
            ? "변경 전 원본을 자동 백업하고 재압축 없이 기록합니다." : "원본 작성은 연결된 JPEG/TIFF에서 사용할 수 있습니다."
        ).font(.caption).foregroundStyle(.secondary)
        Menu("다른 형식으로 저장") {
          Button("XMP 파일 저장…") { exportXMP() }
          Button("메타데이터 포함 JPEG 사본…") { exportJPEG() }.disabled(frame.image.isEmpty)
        }.disabled(model.working || conflict)
        DisclosureGroup("연결된 파일", isExpanded: $showFile) {
          Text(frame.originalPath ?? "외부 원본이 연결되지 않았습니다.").font(.caption.monospaced())
            .textSelection(.enabled).padding(.top, 6)
        }
      }
    }.textFieldStyle(.roundedBorder)
  }
  private func accept(_ value: Frame) {
    frame = value
    lat = Self.coordinate(value.latitude)
    lon = Self.coordinate(value.longitude)
    conflict = false
  }
  private func collect() throws {
    if !lat.isEmpty, Double(lat) == nil { throw ArchiveError("위도는 숫자로 입력하세요.") }
    if !lon.isEmpty, Double(lon) == nil { throw ArchiveError("경도는 숫자로 입력하세요.") }
    frame.latitude = Double(lat)
    frame.longitude = Double(lon)
    try model.validate(frame)
  }
  private func saveLocation() {
    model.perform {
      if !lat.isEmpty, Double(lat) == nil { throw ArchiveError("위도는 숫자로 입력하세요.") }
      if !lon.isEmpty, Double(lon) == nil { throw ArchiveError("경도는 숫자로 입력하세요.") }
      var updated = savedFrame
      updated.latitude = Double(lat)
      updated.longitude = Double(lon)
      try model.validate(updated)
      ownLocationUpdate = updated
      do { try model.save(updated) } catch {
        ownLocationUpdate = nil
        throw error
      }
      lat = Self.coordinate(updated.latitude)
      lon = Self.coordinate(updated.longitude)
    }
  }
  private func saveRecord() {
    model.perform {
      try collect()
      try model.save(frame)
      lat = Self.coordinate(frame.latitude)
      lon = Self.coordinate(frame.longitude)
      conflict = false
    }
  }
  private func exportXMP() {
    model.perform {
      try collect()
      guard let out = saveFile(name: "\(roll.title)-\(frame.number).xmp", type: "xmp") else {
        return
      }
      try model.save(frame)
      try Imaging.xmp(frame, roll).write(to: out, options: .atomic)
      model.status = "XMP 파일 저장 완료"
    }
  }
  private func exportJPEG() {
    model.perform {
      try collect()
      guard let source = model.store.imageURL(frame) else {
        throw ArchiveError("스캔 이미지를 먼저 연결하세요.")
      }
      guard let out = saveFile(name: "\(roll.title)-\(frame.number)-metadata.jpg", type: "jpg")
      else { return }
      try model.save(frame)
      try Imaging.exportJPEG(source: source, to: out, frame: frame, roll: roll)
      try Imaging.xmp(frame, roll).write(to: out.appendingPathExtension("xmp"), options: .atomic)
      model.status = "EXIF JPEG 사본과 XMP 저장 완료"
    }
  }
}
