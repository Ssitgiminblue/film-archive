import Foundation

struct PreparedScanImport {
  let urls: [URL]
  let temporaryDirectory: URL?
  let recordOriginalPaths: Bool

  func cleanup() {
    if let temporaryDirectory {
      try? FileManager.default.removeItem(at: temporaryDirectory)
    }
  }
}

enum ScanImportHelper {
  static let imageExtensions: Set<String> = ["jpg", "jpeg", "tif", "tiff", "png", "heic"]
  static let pickerTypes: [String] = ["jpg", "jpeg", "tif", "tiff", "png", "heic", "zip"]

  static func prepare(from selectedURLs: [URL]) throws -> PreparedScanImport {
    var collected: [URL] = []
    var tempRoot: URL?
    var usedArchive = false

    do {
      for url in selectedURLs {
        let ext = url.pathExtension.lowercased()
        if ext == "zip" {
          usedArchive = true
          let root = try ensureTempRoot(&tempRoot)
          let extractDir = root.appendingPathComponent(UUID().uuidString)
          try FileManager.default.createDirectory(at: extractDir, withIntermediateDirectories: true)
          let result = try Subprocess.run(
            executable: "/usr/bin/ditto",
            arguments: ["-x", "-k", url.path, extractDir.path],
            combineOutput: true)
          guard result.status == 0 else {
            throw ArchiveError("ZIP 압축을 풀지 못했습니다: \(url.lastPathComponent)")
          }
          collected += try collectImages(in: extractDir)
        } else if isDirectory(url) {
          collected += try collectImages(in: url)
        } else if imageExtensions.contains(ext) {
          collected.append(url)
        }
      }

      let sorted = collected.sorted {
        $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending
      }
      guard !sorted.isEmpty else {
        throw ArchiveError("가져올 수 있는 이미지(JPG, TIFF, PNG, HEIC)를 찾지 못했습니다.")
      }
      return PreparedScanImport(
        urls: sorted,
        temporaryDirectory: tempRoot,
        recordOriginalPaths: !usedArchive
      )
    } catch {
      if let tempRoot {
        try? FileManager.default.removeItem(at: tempRoot)
      }
      throw error
    }
  }

  private static func ensureTempRoot(_ root: inout URL?) throws -> URL {
    if let existing = root { return existing }
    let created = FileManager.default.temporaryDirectory.appendingPathComponent(
      "FilmArchive-scan-import-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: created, withIntermediateDirectories: true)
    root = created
    return created
  }

  private static func isDirectory(_ url: URL) -> Bool {
    (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true
  }

  static func collectImages(in directory: URL) throws -> [URL] {
    guard
      let enumerator = FileManager.default.enumerator(
        at: directory,
        includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey],
        options: [.skipsHiddenFiles]
      )
    else { return [] }

    var results: [URL] = []
    for case let fileURL as URL in enumerator {
      let name = fileURL.lastPathComponent
      if name == "__MACOSX" || name.hasPrefix("._") || name.hasPrefix(".") {
        enumerator.skipDescendants()
        continue
      }
      let values = try? fileURL.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
      if values?.isSymbolicLink == true || values?.isDirectory == true { continue }
      if imageExtensions.contains(fileURL.pathExtension.lowercased()) {
        results.append(fileURL)
      }
    }
    return results
  }
}
