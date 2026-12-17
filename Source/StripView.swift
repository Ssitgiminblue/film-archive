import AppKit
import SwiftUI

struct CropBox: Identifiable {
  let id = UUID()
  var rect: CGRect
  var enabled = true
}
struct StripView: View {
  @ObservedObject var model: AppModel
  let roll: Roll
  @State var image: CGImage?
  @State var boxes: [CropBox] = []
  @State var count = 6
  @State var vertical = false
  @State var start = 1
  @State var error = ""
  @State var loading = false
  @Environment(\.dismiss) var dismiss
  var body: some View {
    VStack(alignment: .leading, spacing: 14) {
      Text("필름 스트립 · 프레임 검출").font(.title.bold())
      Text("사각형 후보를 검출하고 위→아래, 왼쪽→오른쪽으로 정렬합니다. 결과를 확인하고 영역·순서를 수정한 후 저장하세요.").foregroundStyle(
        .secondary)
      HStack {
        Button("스트립 이미지 선택") {
          if let url = chooseFile(types: ["jpg", "jpeg", "tif", "tiff", "png"])?.first {
            do {
              image = try Imaging.cg(url)
              boxes = []
              error = "자동 검출 또는 균등 분할을 실행하세요."
            } catch { self.error = error.localizedDescription }
          }
        }
        Button("자동 검출") { detect() }.disabled(image == nil || loading)
        if loading { ProgressView().controlSize(.small) }
        Spacer()
        TextField("분할 수", value: $count, format: .number).frame(width: 50)
        Toggle("세로", isOn: $vertical).toggleStyle(.checkbox)
        Button("균등 분할") {
          if let image, count > 0, count <= 100 {
            boxes = Imaging.split(image, count: count, vertical: vertical).map { CropBox(rect: $0) }
            error = "균등 분할입니다. 경계 좌표를 확인하세요."
          }
        }.disabled(image == nil)
      }
      if let image {
        Image(decorative: image, scale: 1).resizable().scaledToFit().frame(maxWidth: .infinity)
          .frame(height: 150).background(.black.opacity(0.1))
      }
      HStack {
        Text("검출 후보 \(boxes.count)개 · 선택 \(boxes.filter(\.enabled).count)개")
        Spacer()
        Button("순서 뒤집기") { boxes.reverse() }
        Text("시작 번호")
        TextField("시작 번호", value: $start, format: .number).frame(width: 65)
      }
      ScrollView {
        LazyVStack(spacing: 10) {
          ForEach($boxes) { $box in
            HStack {
              Toggle("", isOn: $box.enabled).labelsHidden()
              Text("\((boxes.firstIndex(where:{$0.id == box.id}) ?? 0)+1)").frame(width: 25)
              if let crop = image?.cropping(to: box.rect), box.rect.width > 0, box.rect.height > 0 {
                Image(decorative: crop, scale: 1).resizable().scaledToFit().frame(
                  width: 110, height: 75)
              }
              pixelField("X", value: $box.rect.origin.x)
              pixelField("Y", value: $box.rect.origin.y)
              pixelField("W", value: $box.rect.size.width)
              pixelField("H", value: $box.rect.size.height)
            }
          }
        }
      }
      Text(error).foregroundStyle(FilmTheme.warning).font(.caption)
      HStack {
        Button("닫기") { dismiss() }
        Spacer()
        Button("선택한 프레임 저장") {
          do {
            guard let image else { return }
            try model.importCrops(
              image, boxes: boxes.filter(\.enabled).map(\.rect), start: start, roll: roll)
            dismiss()
          } catch { self.error = error.localizedDescription }
        }.buttonStyle(.borderedProminent).disabled(boxes.filter(\.enabled).isEmpty)
      }
    }.padding(24).frame(width: 850, height: 700)
      .onAppear { start = (model.frames(in: roll.id).map(\.number).max() ?? 0) + 1 }
  }
  func pixelField(_ label: String, value: Binding<CGFloat>) -> some View {
    VStack(alignment: .leading) {
      Text(label).font(.caption)
      TextField(
        label,
        value: Binding<Double>(
          get: { Double(value.wrappedValue) }, set: { value.wrappedValue = CGFloat($0) }),
        format: .number.precision(.fractionLength(0))
      ).frame(width: 95)
    }
  }
  func detect() {
    guard let image else { return }
    loading = true
    Task {
      do {
        let rects = try await Task.detached { try Imaging.detect(image) }.value
        boxes = rects.map { CropBox(rect: $0) }
        error =
          rects.isEmpty
          ? "후보가 없습니다. 균등 분할로 시작한 뒤 좌표를 수정하세요." : "후보를 확인하세요. 테두리나 사진 속 사각형이 오검출될 수 있습니다."
      } catch { self.error = error.localizedDescription }
      loading = false
    }
  }
}
