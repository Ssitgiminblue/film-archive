import AppKit
import ImageIO
import SwiftUI

/// Rows follow frame order and share a height; photos retain their uncropped proportions.
struct GalleryRow: Identifiable {
  var id: String { frames[0].id }
  var frames: [Frame]
  var height: CGFloat
  static func arrange(_ frames: [Frame], aspects: [String: CGFloat], width: CGFloat) -> [GalleryRow] {
    guard width > 0 else { return [] }
    let target: CGFloat = 220
    let gap: CGFloat = 14
    var result: [GalleryRow] = [], pending: [Frame] = []
    var sum: CGFloat = 0
    for frame in frames {
      pending.append(frame)
      sum += aspects[frame.id] ?? 1.5
      if sum * target + CGFloat(pending.count - 1) * gap >= width {
        result.append(GalleryRow(frames: pending, height: max(1, (width - CGFloat(pending.count - 1) * gap) / sum)))
        pending = []; sum = 0
      }
    }
    if !pending.isEmpty {
      result.append(GalleryRow(frames: pending, height: min(target, max(1, (width - CGFloat(pending.count - 1) * gap) / sum))))
    }
    return result
  }
}

struct FilmGallery: View {
  let frames: [Frame]
  let store: ArchiveStore
  let selected: String?
  let open: (Frame) -> Void
  @State private var aspects: [String: CGFloat] = [:]
  @State private var hovered: String?
  @State private var ready = false
  var body: some View {
    GeometryReader { geometry in
      ScrollView {
        if frames.isEmpty {
          ContentUnavailableView("아직 스캔이 없습니다", systemImage: "photo.on.rectangle.angled",
            description: Text("스캔을 가져와 한 롤의 사진을 모아보세요."))
            .frame(maxWidth: .infinity).padding(.top, 70)
        } else if ready {
          LazyVStack(alignment: .leading, spacing: 26) {
            HStack(spacing: 8) {
              Circle().fill(FilmTheme.accent).frame(width: 6, height: 6)
              Text("CONTACT SHEET").font(.system(size: 10, weight: .bold, design: .monospaced)).tracking(2)
              Spacer()
              Text("\(frames.count) FRAMES · V 집중 보기")
                .font(.system(size: 11, design: .monospaced))
            }.foregroundStyle(.secondary).padding(.bottom, 2)
            ForEach(GalleryRow.arrange(frames, aspects: aspects, width: max(1, geometry.size.width - 12))) { row in
              HStack(alignment: .top, spacing: 14) {
                ForEach(row.frames) { frame in
                  tile(frame, width: row.height * (aspects[frame.id] ?? 1.5), height: row.height)
                }
              }
            }
          }.padding(.horizontal, 6).padding(.top, 8).padding(.bottom, 24)
        } else {
          ProgressView().frame(maxWidth: .infinity).padding(60)
        }
      }
    }
    .task(id: frames.map { $0.id + $0.image }) {
      let sources = frames.compactMap { frame in store.imageURL(frame).map { (frame.id, $0) } }
      let loaded = await Task.detached(priority: .userInitiated) {
        var values: [String: CGFloat] = [:]
        for (id, url) in sources {
          guard !Task.isCancelled else { break }
          guard let source = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary),
            let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
            let w = props[kCGImagePropertyPixelWidth] as? NSNumber,
            let h = props[kCGImagePropertyPixelHeight] as? NSNumber, w.doubleValue > 0, h.doubleValue > 0 else { continue }
          let orientation = (props[kCGImagePropertyOrientation] as? NSNumber)?.intValue ?? 1
          let aspect = CGFloat(w.doubleValue / h.doubleValue)
          values[id] = (5...8).contains(orientation) ? 1 / aspect : aspect
        }
        return values
      }.value
      guard !Task.isCancelled else { return }
      aspects = loaded
      ready = true
    }
  }
  private func tile(_ frame: Frame, width: CGFloat, height: CGFloat) -> some View {
    let active = hovered == frame.id || selected == frame.id
    let exposure = [frame.aperture.isEmpty ? nil : "f/\(frame.aperture)", frame.shutter.isEmpty ? nil : frame.shutter]
      .compactMap { $0 }.joined(separator: " ")
    return Button { open(frame) } label: {
      VStack(alignment: .leading, spacing: 8) {
        Group {
          if let url = store.imageURL(frame) {
            ImagePreview(url: url, pixels: 600)
          } else {
            Image(systemName: "photo").foregroundStyle(.secondary)
              .frame(maxWidth: .infinity, maxHeight: .infinity)
          }
        }
        .frame(width: width, height: height)
        .background(FilmTheme.darkroomCanvas)
        .clipShape(RoundedRectangle(cornerRadius: FilmTheme.thumbRadius))
        .overlay {
          RoundedRectangle(cornerRadius: FilmTheme.thumbRadius)
            .strokeBorder(active ? FilmTheme.accent : FilmTheme.hairline, lineWidth: active ? 1.75 : 0.75)
        }
        .shadow(color: .black.opacity(active ? 0.22 : 0.08), radius: active ? 8 : 3, y: active ? 3 : 1)
        HStack(spacing: 6) {
          Text(String(format: "%02d", frame.number))
            .font(.system(size: 11, weight: .semibold, design: .monospaced))
          Rectangle().fill(active ? FilmTheme.accent : FilmTheme.hairline).frame(height: 1)
          if !exposure.isEmpty {
            Text(exposure)
              .font(.system(size: 10, design: .monospaced))
              .lineLimit(1)
          }
          if !frame.notes.isEmpty { Image(systemName: "text.alignleft").font(.system(size: 9)) }
          if frame.latitude != nil {
            Image(systemName: "location.fill").font(.system(size: 9))
              .foregroundStyle(active ? FilmTheme.accent : .secondary)
          }
        }.foregroundStyle(active ? Color.primary : Color.secondary)
      }.frame(width: width)
        .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .animation(.easeOut(duration: 0.14), value: active)
    .onHover { hovered = $0 ? frame.id : (hovered == frame.id ? nil : hovered) }
    .accessibilityLabel("프레임 \(frame.number)")
    .help("프레임 \(frame.number) · 클릭하여 집중 보기")
  }
}
