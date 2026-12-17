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
      if maps.usesGoogleMaps {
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
      } else {
        AppleMapPicker(
          point: point,
          onSelect: { p in
            latitude = String(p.latitude)
            longitude = String(p.longitude)
            error = ""
          },
          onError: { error = $0 }
        )
        Text("지도를 클릭하거나 장소를 검색해 위치를 지정한 뒤 위치 저장을 누르세요.").font(.caption).foregroundStyle(.secondary)
      }
      if !error.isEmpty { Text(error).font(.caption).foregroundStyle(FilmTheme.warning) }
      DisclosureGroup("좌표 직접 입력") {
        HStack {
          TextField("위도", text: $latitude)
          TextField("경도", text: $longitude)
        }.padding(.top, 6)
      }
    }
  }
}
