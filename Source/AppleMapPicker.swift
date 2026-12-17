import MapKit
import SwiftUI

struct AppleMapPicker: View {
  let point: MapPoint?
  let onSelect: (MapPoint) -> Void
  let onError: (String) -> Void

  @State private var searchQuery = ""
  @State private var searching = false
  @State private var position: MapCameraPosition
  private static let defaultCoordinate = CLLocationCoordinate2D(latitude: 37.5665, longitude: 126.9780)

  init(
    point: MapPoint?,
    onSelect: @escaping (MapPoint) -> Void,
    onError: @escaping (String) -> Void
  ) {
    self.point = point
    self.onSelect = onSelect
    self.onError = onError
    let center = point.map {
      CLLocationCoordinate2D(latitude: $0.latitude, longitude: $0.longitude)
    } ?? Self.defaultCoordinate
    _position = State(
      initialValue: .region(
        MKCoordinateRegion(
          center: center,
          span: MKCoordinateSpan(
            latitudeDelta: point == nil ? 0.08 : 0.015,
            longitudeDelta: point == nil ? 0.08 : 0.015
          )
        )
      )
    )
  }

  var body: some View {
    VStack(spacing: 8) {
      HStack(spacing: 6) {
        Image(systemName: "magnifyingglass")
          .font(.system(size: 12))
          .foregroundStyle(.secondary)
        TextField("장소 또는 주소 검색", text: $searchQuery)
          .textFieldStyle(.plain)
          .onSubmit { runSearch() }
        if searching {
          ProgressView().controlSize(.mini)
        } else if !searchQuery.isEmpty {
          Button("검색") { runSearch() }
            .buttonStyle(.bordered)
            .controlSize(.small)
        }
      }
      .padding(.horizontal, 10)
      .padding(.vertical, 6)
      .background(FilmTheme.surface, in: RoundedRectangle(cornerRadius: 8))
      .overlay {
        RoundedRectangle(cornerRadius: 8).strokeBorder(FilmTheme.hairline, lineWidth: 0.75)
      }

      MapReader { proxy in
        Map(position: $position) {
          if let point {
            Marker(
              "촬영 위치",
              coordinate: CLLocationCoordinate2D(
                latitude: point.latitude, longitude: point.longitude)
            )
            .tint(FilmTheme.accent)
          }
        }
        .mapStyle(.standard(elevation: .realistic))
        .mapControls {
          MapZoomStepper()
          MapCompass()
          MapScaleView()
        }
        .onTapGesture { screenPoint in
          if let coordinate = proxy.convert(screenPoint, from: .local),
            let selected = MapPoint(coordinate.latitude, coordinate.longitude)
          {
            onSelect(selected)
          }
        }
      }
      .frame(height: 250)
      .clipShape(RoundedRectangle(cornerRadius: 8))
      .overlay {
        RoundedRectangle(cornerRadius: 8).strokeBorder(FilmTheme.hairline, lineWidth: 0.75)
      }
    }
    .onChange(of: point) { _, newPoint in
      guard let newPoint else { return }
      withAnimation(.easeInOut(duration: 0.25)) {
        position = .region(
          MKCoordinateRegion(
            center: CLLocationCoordinate2D(
              latitude: newPoint.latitude, longitude: newPoint.longitude),
            span: MKCoordinateSpan(latitudeDelta: 0.015, longitudeDelta: 0.015)
          )
        )
      }
    }
  }

  private func runSearch() {
    let query = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !query.isEmpty, !searching else { return }
    searching = true
    Task {
      defer { searching = false }
      do {
        let request = MKLocalSearch.Request()
        request.naturalLanguageQuery = query
        let response = try await MKLocalSearch(request: request).start()
        guard let item = response.mapItems.first else {
          onError("'\(query)' 검색 결과를 찾지 못했습니다.")
          return
        }
        let coord = item.placemark.coordinate
        guard let selected = MapPoint(coord.latitude, coord.longitude) else {
          onError("유효하지 않은 좌표입니다.")
          return
        }
        withAnimation(.easeInOut(duration: 0.25)) {
          position = .region(
            MKCoordinateRegion(
              center: coord,
              span: MKCoordinateSpan(latitudeDelta: 0.012, longitudeDelta: 0.012)
            )
          )
        }
        onSelect(selected)
      } catch {
        onError("장소 검색 실패: \(error.localizedDescription)")
      }
    }
  }
}
