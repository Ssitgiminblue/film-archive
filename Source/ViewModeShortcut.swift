import AppKit
import SwiftUI

/// Bare V is a viewer shortcut only; typing in fields and editing sheets is unaffected.
struct ViewModeShortcut: NSViewRepresentable {
  let toggle: () -> Void
  func makeCoordinator() -> Coordinator { Coordinator() }
  func makeNSView(context: Context) -> NSView {
    let view = ViewerShortcutHost()
    context.coordinator.action = toggle
    context.coordinator.monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) {
      [weak view, weak coordinator = context.coordinator] event in
      guard let window = view?.window,
        event.window === window || (event.window == nil && window.isKeyWindow),
        window.attachedSheet == nil,
        event.keyCode == 9 || event.charactersIgnoringModifiers?.lowercased() == "v",
        event.modifierFlags.intersection([.command, .control, .option]).isEmpty,
        !(window.firstResponder is NSTextView)
      else { return event }
      if event.isARepeat { return nil }
      coordinator?.action?()
      return nil
    }
    return view
  }
  func updateNSView(_ nsView: NSView, context: Context) { context.coordinator.action = toggle }
  static func dismantleNSView(_ nsView: NSView, coordinator: Coordinator) {
    if let monitor = coordinator.monitor { NSEvent.removeMonitor(monitor) }
  }
  final class Coordinator {
    var monitor: Any?
    var action: (() -> Void)?
  }
}

private final class ViewerShortcutHost: NSView {
  override var acceptsFirstResponder: Bool { true }
  override func viewDidMoveToWindow() {
    super.viewDidMoveToWindow()
    DispatchQueue.main.async { [weak self] in
      guard let self, let window = self.window, window.isKeyWindow, window.attachedSheet == nil
      else { return }
      window.makeFirstResponder(self)
    }
  }
}
