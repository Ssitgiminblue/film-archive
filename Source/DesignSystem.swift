import SwiftUI

enum FilmTheme {
  static let accent = Color(nsColor: NSColor(name: nil) { appearance in
    let isDark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
    return isDark
      ? NSColor(calibratedRed: 0.455, green: 0.671, blue: 0.608, alpha: 1.0) // #74AB9B
      : NSColor(calibratedRed: 0.306, green: 0.529, blue: 0.467, alpha: 1.0) // #4E8777
  })
  static let warning = Color(nsColor: NSColor(calibratedRed: 0.851, green: 0.467, blue: 0.212, alpha: 1.0))
  static let surface = Color.primary.opacity(0.04)
  static let elevatedSurface = Color.primary.opacity(0.06)
  static let hairline = Color.primary.opacity(0.10)
  static let darkroomCanvas = Color(nsColor: NSColor(calibratedWhite: 0.09, alpha: 1.0))

  static let cardRadius: CGFloat = 10
  static let thumbRadius: CGFloat = 4
  static let pillRadius: CGFloat = 6
}

struct MetadataChip: View {
  let icon: String?
  let text: String
  var tint: Color = .secondary
  var background: Color = FilmTheme.surface

  init(_ text: String, icon: String? = nil, tint: Color = .secondary, background: Color = FilmTheme.surface) {
    self.text = text
    self.icon = icon
    self.tint = tint
    self.background = background
  }

  var body: some View {
    HStack(spacing: 4) {
      if let icon {
        Image(systemName: icon)
          .font(.system(size: 10, weight: .medium))
      }
      Text(text)
        .font(.caption.weight(.medium))
        .lineLimit(1)
    }
    .foregroundStyle(tint)
    .padding(.horizontal, 8)
    .padding(.vertical, 3.5)
    .background(background, in: RoundedRectangle(cornerRadius: FilmTheme.pillRadius))
    .overlay {
      RoundedRectangle(cornerRadius: FilmTheme.pillRadius)
        .strokeBorder(FilmTheme.hairline, lineWidth: 0.5)
    }
  }
}

struct SectionHeaderLabel: View {
  let title: String
  let icon: String

  var body: some View {
    Label(title, systemImage: icon)
      .font(.subheadline.weight(.semibold))
      .foregroundStyle(.primary)
  }
}
