import AppKit
import UniformTypeIdentifiers

@MainActor func chooseFile(types: [String], multiple: Bool = false) -> [URL]? {
  let panel = NSOpenPanel()
  panel.canChooseDirectories = false
  panel.allowsMultipleSelection = multiple
  panel.allowedContentTypes = types.compactMap { UTType(filenameExtension: $0) }
  return panel.runModal() == .OK ? panel.urls : nil
}

@MainActor func saveFile(name: String, type: String) -> URL? {
  let panel = NSSavePanel()
  panel.nameFieldStringValue = name
  panel.allowedContentTypes = [UTType(filenameExtension: type) ?? .data]
  return panel.runModal() == .OK ? panel.url : nil
}
