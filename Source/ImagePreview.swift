import ImageIO
import SwiftUI

/// Limits simultaneous full-image decoders while scrolling through many scans.
private actor PreviewDecodeGate {
  static let shared = PreviewDecodeGate()
  private var active = 0
  private var waiters: [CheckedContinuation<Void, Never>] = []
  func acquire() async {
    if active < 3 { active += 1 } else { await withCheckedContinuation { waiters.append($0) } }
  }
  func release() {
    if waiters.isEmpty { active -= 1 } else { waiters.removeFirst().resume() }
  }
}

/// Shared, bounded cache. Image decoding never runs on the UI thread.
actor PreviewCache {
  static let shared = PreviewCache()
  private final class Entry: NSObject {
    let image: CGImage
    init(_ image: CGImage) { self.image = image }
  }
  private let cache = NSCache<NSString, Entry>()
  private var pending: [String: Task<CGImage?, Never>] = [:]
  init() {
    cache.totalCostLimit = 96 * 1024 * 1024
    cache.countLimit = 240
  }
  static func decode(_ url: URL, pixels: Int) -> CGImage? {
    guard
      let source = CGImageSourceCreateWithURL(
        url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary)
    else { return nil }
    return CGImageSourceCreateThumbnailAtIndex(
      source, 0,
      [
        kCGImageSourceCreateThumbnailFromImageAlways: true,
        kCGImageSourceCreateThumbnailWithTransform: true,
        kCGImageSourceThumbnailMaxPixelSize: pixels,
        kCGImageSourceShouldCacheImmediately: true,
      ] as CFDictionary)
  }
  func image(_ url: URL, pixels: Int) async -> CGImage? {
    // Modification data invalidates previews when library files change.
    let values = try? url.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey])
    let key =
      "\(url.path)|\(pixels)|\(values?.contentModificationDate?.timeIntervalSince1970 ?? 0)|\(values?.fileSize ?? 0)"
    if let hit = cache.object(forKey: key as NSString) { return hit.image }
    if let task = pending[key] { return await task.value }
    let task = Task.detached(priority: .utility) {
      await PreviewDecodeGate.shared.acquire()
      let image = Self.decode(url, pixels: pixels)
      await PreviewDecodeGate.shared.release()
      return image
    }
    pending[key] = task
    let result = await task.value
    pending[key] = nil
    if let result {
      cache.setObject(
        Entry(result), forKey: key as NSString, cost: result.bytesPerRow * result.height)
    }
    return result
  }
}

struct ImagePreview: View {
  let url: URL
  var pixels = 400
  var inverted = false
  @State private var image: CGImage?
  @State private var failed = false
  @State private var loadedURL: URL?
  private var requestID: String { "\(url.path)|\(pixels)" }
  var body: some View {
    ZStack {
      if let image {
        Group {
          if inverted {
            Image(decorative: image, scale: 1).resizable().scaledToFit().colorInvert()
          } else {
            Image(decorative: image, scale: 1).resizable().scaledToFit()
          }
        }
      } else if failed {
        Image(systemName: "photo.badge.exclamationmark").foregroundStyle(.secondary).help(
          "이미지를 읽을 수 없습니다.")
      } else {
        ProgressView().controlSize(.small)
      }
    }
    .task(id: requestID) {
      if loadedURL != url {
        image = nil
        failed = false
      }
      let loaded = await PreviewCache.shared.image(url, pixels: pixels)
      guard !Task.isCancelled else { return }
      if let loaded {
        image = loaded
        loadedURL = url
      }
      failed = loaded == nil && image == nil
    }
  }
}

struct PhotoThumbnail: View {
  let url: URL
  @State private var image: CGImage?
  @State private var failed = false
  var body: some View {
    Color.clear.aspectRatio(
      image.map { CGFloat($0.width) / CGFloat($0.height) } ?? 1.5, contentMode: .fit
    )
    .overlay {
      if let image {
        Image(decorative: image, scale: 1).resizable().scaledToFit()
      } else if failed {
        Image(systemName: "photo.badge.exclamationmark").foregroundStyle(.secondary)
      } else {
        ProgressView().controlSize(.small)
      }
    }
    .clipShape(RoundedRectangle(cornerRadius: 6))
    .task(id: url) {
      let loaded = await PreviewCache.shared.image(url, pixels: 600)
      if !Task.isCancelled {
        image = loaded
        failed = loaded == nil
      }
    }
  }
}
