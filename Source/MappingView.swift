import AppKit
import SwiftUI

struct MappingView: View {
  @ObservedObject var model: AppModel
  let roll: Roll
  let urls: [URL]
  var recordOriginalPaths: Bool = true
  @State var numbers: [Int] = []
  @State var error = ""
  @Environment(\.dismiss) var dismiss
  var body: some View {
    VStack(alignment: .leading, spacing: 16) {
      Text("스캔 → 프레임 연결").font(.title.bold())
      Text("파일명 자연순으로 정렬했습니다. 번호를 수정해 촬영 기록과 연결하세요. 이미 연결된 번호는 이미지가 교체되며 이전 보관 사본은 남습니다.")
        .foregroundStyle(.secondary)
      ScrollView {
        LazyVStack {
          ForEach(Array(urls.enumerated()), id: \.offset) { i, url in
            HStack {
              ImagePreview(url: url, pixels: 180).frame(width: 75, height: 50)
              Text(url.lastPathComponent).lineLimit(1)
              Spacer()
              Text("프레임")
              if numbers.indices.contains(i) {
                TextField("번호", value: $numbers[i], format: .number).frame(width: 65)
              }
            }
          }
        }
      }
      Text(error).foregroundStyle(.red)
      HStack {
        Button("취소") { dismiss() }
        Spacer()
        Button("연결 저장") {
          do {
            try model.map(
              urls, numbers: numbers, roll: roll, recordOriginalPaths: recordOriginalPaths)
            dismiss()
          } catch { self.error = error.localizedDescription }
        }.buttonStyle(.borderedProminent)
      }
    }.padding(24).frame(width: 650, height: 560)
      .onAppear {
        let fs = model.frames(in: roll.id)
        let empty = fs.filter { $0.image.isEmpty }.map(\.number).sorted()
        var next = (fs.map(\.number).max() ?? 0) + 1
        numbers = urls.indices.map { i in
          if i < empty.count { return empty[i] }
          defer { next += 1 }
          return next
        }
      }
  }
}
