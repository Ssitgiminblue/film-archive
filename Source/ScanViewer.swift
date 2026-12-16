import AppKit
import CoreImage
import SwiftUI

struct ScanViewer: View {
  let url: URL
  @State private var scale = 1.0
  @State private var inverted = false
  @State private var quarterTurns = 0
  @State private var image: CGImage?
  @State private var failed = false
  private var aspect: CGFloat {
    guard let image else { return 1.5 }
    return quarterTurns % 2 == 0
      ? CGFloat(image.width) / CGFloat(image.height) : CGFloat(image.height) / CGFloat(image.width)
  }
  var body: some View {
    VStack(spacing: 10) {
      GeometryReader { geometry in
        let size = PhotoLayout.fit(aspect: aspect, inside: geometry.size)
        ZStack {
          if let image {
            NativePhotoViewport(image: image, turns: quarterTurns, inverted: inverted, zoom: $scale)
              .frame(width: size.width, height: size.height)
              .clipped().clipShape(RoundedRectangle(cornerRadius: 6))
          } else if failed {
            Label("이미지를 읽을 수 없습니다.", systemImage: "photo.badge.exclamationmark")
          } else {
            ProgressView()
          }
        }.frame(width: geometry.size.width, height: geometry.size.height)
      }
      HStack(spacing: 12) {
        Image(systemName: "minus.magnifyingglass").foregroundStyle(.secondary)
        Slider(value: $scale, in: 1...8).accessibilityLabel("이미지 확대")
        Text("\(Int(scale*100))%").font(.caption.monospacedDigit()).frame(width: 44)
        Button { rotate(-1) } label: {
          Image(systemName: "rotate.left")
        }.help("왼쪽으로 90° 회전").accessibilityLabel("왼쪽으로 90도 회전").disabled(image == nil)
        Button { rotate(1) } label: {
          Image(systemName: "rotate.right")
        }.help("오른쪽으로 90° 회전").accessibilityLabel("오른쪽으로 90도 회전").disabled(image == nil)
        Button("맞춤") { scale = 1 }
        Menu {
          Toggle("네거티브 반전 보기", isOn: $inverted)
          Divider()
          Button("아카이브 파일을 Finder에서 보기") {
            NSWorkspace.shared.activateFileViewerSelecting([url])
          }
          Button("미리보기 앱에서 열기") { NSWorkspace.shared.open(url) }
        } label: {
          Image(systemName: "ellipsis.circle")
        }.menuStyle(.borderlessButton).fixedSize()
      }

    }
    .task(id: url) {
      image = nil
      failed = false
      scale = 1
      quarterTurns = 0
      inverted = false
      let result = await PreviewCache.shared.image(url, pixels: 4096)
      guard !Task.isCancelled else { return }
      image = result
      failed = result == nil
    }
  }
  private func rotate(_ direction: Int) {
    quarterTurns = (quarterTurns + direction + 4) % 4
    scale = 1
  }
}

/// NSScrollView handles trackpad scroll momentum and focal-point pinch magnification natively.
struct NativePhotoViewport: NSViewRepresentable {
  let image: CGImage
  let turns: Int
  let inverted: Bool
  @Binding var zoom: Double
  func makeCoordinator() -> Coordinator { Coordinator(self) }
  func makeNSView(context: Context) -> PhotoScrollView {
    let view = PhotoScrollView()
    view.drawsBackground = false
    view.borderType = .noBorder
    view.hasHorizontalScroller = false
    view.hasVerticalScroller = false
    view.horizontalScrollElasticity = .none
    view.verticalScrollElasticity = .none
    view.allowsMagnification = true
    view.minMagnification = 1
    view.maxMagnification = 8
    let photo = NSImageView()
    photo.imageScaling = .scaleAxesIndependently
    view.documentView = photo
    context.coordinator.observation = view.observe(\.magnification, options: [.new]) {
      [weak coordinator = context.coordinator] view, _ in
      DispatchQueue.main.async {
        guard let coordinator, abs(coordinator.parent.zoom - view.magnification) > 0.001 else {
          return
        }
        coordinator.parent.zoom = view.magnification
      }
    }
    return view
  }
  func updateNSView(_ view: PhotoScrollView, context: Context) {
    let c = context.coordinator
    c.parent = self
    if c.image !== image || c.turns != turns || c.inverted != inverted {
      c.image = image
      c.turns = turns
      c.inverted = inverted
      let ci = CIImage(cgImage: image)
      let displayed = (inverted ? ci.applyingFilter("CIColorInvert") : ci).oriented(
        forExifOrientation: [1, 6, 3, 8][turns % 4])
      if let result = c.context.createCGImage(displayed, from: displayed.extent) {
        (view.documentView as? NSImageView)?.image = NSImage(cgImage: result, size: .zero)
      }
    }
    if abs(view.magnification - zoom) > 0.001 {
      view.setMagnification(
        zoom,
        centeredAt: NSPoint(x: view.documentView!.bounds.midX, y: view.documentView!.bounds.midY))
    }
  }
  final class Coordinator {
    var parent: NativePhotoViewport
    var observation: NSKeyValueObservation?
    var image: CGImage?
    var turns = -1
    var inverted = false
    let context = CIContext()
    init(_ parent: NativePhotoViewport) { self.parent = parent }
  }
}
final class PhotoScrollView: NSScrollView {
  override func layout() {
    super.layout()
    // The document fits the unzoomed viewport. Magnification alone determines its scroll extent.
    let base = CGSize(width: bounds.width, height: bounds.height)
    if documentView?.frame.size != base { documentView?.setFrameSize(base) }
  }
}
