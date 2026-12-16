import SwiftUI

struct LocationPicker: View {
  @ObservedObject private var maps = MapSettings.shared
  @ObservedObject var model: AppModel
  @Binding var latitude: String
  @Binding var longitude: String
  @State private var error = ""
  private var point: MapPoint? { MapPoint(Double(latitude), Double(longitude)) }
  var body: some View {
    VStack(alignment: .leading, spacing: 10) {
      if maps.key.isEmpty {
        VStack(spacing: 10) {
          Image(systemName: "map").font(.title2).foregroundStyle(.secondary)
          Text("Google 지도에서 촬영 위치를 지정하세요.").font(.caption)
          Button("지도 연결 설정") { model.settingsPage = .maps }
        }.frame(maxWidth: .infinity).padding(20).background(.quaternary.opacity(0.4)).clipShape(
          RoundedRectangle(cornerRadius: 8))
      } else {
        GoogleMap(
          apiKey: maps.key, point: point,
          onSelect: { p in
            latitude = String(p.latitude)
            longitude = String(p.longitude)
            error = ""
          }, onError: { error = $0 }
        )
        .frame(height: 260).clipShape(RoundedRectangle(cornerRadius: 8))
        Text("지도 클릭·핀 이동·장소 검색으로 지정한 뒤 촬영 기록을 저장하세요.").font(.caption).foregroundStyle(.secondary)
        if !error.isEmpty { Text(error).font(.caption).foregroundStyle(.orange) }
      }
      DisclosureGroup("좌표 직접 입력") {
        HStack {
          TextField("위도", text: $latitude)
          TextField("경도", text: $longitude)
        }.padding(.top, 6)
      }
    }
  }
}
