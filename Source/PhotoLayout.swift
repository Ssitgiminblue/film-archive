import Foundation

struct PhotoLayout {
  static func fit(aspect: CGFloat, inside bounds: CGSize) -> CGSize {
    guard aspect.isFinite, aspect > 0, bounds.width.isFinite, bounds.height.isFinite,
      bounds.width > 0, bounds.height > 0
    else { return .zero }
    let width = min(bounds.width, bounds.height * aspect)
    return CGSize(width: width, height: width / aspect)
  }
}
