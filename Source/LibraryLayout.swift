import Foundation

extension ArchiveStore {
  private func safeComponent(_ value: String) -> String {
    let cleaned = value.replacingOccurrences(of: "/", with: "_")
      .replacingOccurrences(of: ":", with: "_")
      .components(separatedBy: .controlCharacters).joined()
      .trimmingCharacters(in: .whitespacesAndNewlines)
    return cleaned.isEmpty || cleaned == "." || cleaned == ".." ? "이름 없음" : String(cleaned.prefix(160))
  }
  func imageFolder(_ roll: Roll) throws -> String {
    let title = safeComponent(roll.title)
    let collisions = try rolls().filter { safeComponent($0.title).lowercased() == title.lowercased() }
    return collisions.count > 1 ? title + " [" + roll.id.prefix(8) + "]" : title
  }
  func availableImagePath(filename: String, roll: Roll?) throws -> String {
    let folder = try roll.map { try imageFolder($0) } ?? "미분류"
    let directory = root.appendingPathComponent("images").appendingPathComponent(folder)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    let clean = safeComponent(filename)
    let url = URL(fileURLWithPath: clean)
    var name = clean
    var n = 2
    while FileManager.default.fileExists(atPath: directory.appendingPathComponent(name).path) {
      name = url.deletingPathExtension().lastPathComponent + " (\(n))" + (url.pathExtension.isEmpty ? "" : "." + url.pathExtension)
      n += 1
    }
    return folder + "/" + name
  }
  /// Copy first, commit all DB references together, then remove only superseded copies.
  /// A journal makes interruption before or after COMMIT recoverable on next launch.
  @discardableResult func organizeImages() throws -> Int {
    let fm = FileManager.default
    let images = root.appendingPathComponent("images")
    let journal = root.appendingPathComponent(".image-layout-journal.json")
    func recover() throws {
      guard fm.fileExists(atPath: journal.path) else { return }
      let paths = try JSONDecoder().decode([String].self, from: Data(contentsOf: journal))
      let referenced = Set(try rows("SELECT payload FROM frames", Frame.self).map(\.image))
      for path in paths where !referenced.contains(path) {
        guard !path.hasPrefix("/"), !path.split(separator: "/").contains("..") else { throw ArchiveError("보관함 정리 경로 오류") }
        let url = images.appendingPathComponent(path)
        if fm.fileExists(atPath: url.path) { try fm.removeItem(at: url) }
      }
      try fm.removeItem(at: journal)
    }
    try recover()
    let allRolls = try rolls()
    var changes: [(Frame, String)] = []
    var journalPaths: [String] = []
    do {
      for roll in allRolls {
        let folder = try imageFolder(roll)
        for var frame in try frames(roll.id) where !frame.image.isEmpty {
          if (frame.image as NSString).deletingLastPathComponent == folder { continue }
          let old = frame.image
          let source = images.appendingPathComponent(old)
          guard fm.fileExists(atPath: source.path) else { throw ArchiveError("누락된 사진: \(old)") }
          let filename = frame.originalPath.map { URL(fileURLWithPath: $0).lastPathComponent }
            ?? String(format: "frame-%02d.", frame.number) + source.pathExtension
          let destination = try availableImagePath(filename: filename, roll: roll)
          journalPaths += [old, destination]
          try JSONEncoder().encode(journalPaths).write(to: journal, options: .atomic)
          try fm.copyItem(at: source, to: images.appendingPathComponent(destination))
          frame.image = destination
          changes.append((frame, old))
        }
      }
      guard !changes.isEmpty else { return 0 }
      try exec("BEGIN IMMEDIATE")
      do {
        for (frame, _) in changes { try save(frame) }
        try exec("COMMIT")
      } catch { try? exec("ROLLBACK"); throw error }
      try recover()
      // Remove empty former roll directories, never unrelated files.
      for (_, old) in changes {
        let parent = images.appendingPathComponent(old).deletingLastPathComponent()
        if parent != images, (try? fm.contentsOfDirectory(atPath: parent.path).isEmpty) == true {
          try? fm.removeItem(at: parent)
        }
      }
    } catch { try? recover(); throw error }
    return changes.count
  }
}
