import Foundation

@MainActor enum HelperTests {
  static func run() throws {
    // MetadataFormatting tests
    try SelfTest.check(
      MetadataFormatting.exifUTCDate(from: "2026-10-27T14:30:00+09:00") == "2026:10:27 05:30:00",
      "EXIF UTC date conversion")
    try SelfTest.check(
      MetadataFormatting.exifUTCDate(from: "not-a-date") == nil,
      "invalid EXIF date returns nil")
    try SelfTest.check(
      abs((MetadataFormatting.parseExposureTime("1/250") ?? 0) - 0.004) < 0.00001,
      "shutter fraction parsing")
    try SelfTest.check(
      MetadataFormatting.parseExposureTime("2") == 2.0,
      "shutter seconds parsing")
    try SelfTest.check(
      MetadataFormatting.parseExposureTime("1/0") == nil
        && MetadataFormatting.parseExposureTime("-1") == nil
        && MetadataFormatting.parseExposureTime("") == nil,
      "invalid shutter rejected")
    try SelfTest.check(
      MetadataFormatting.parseAperture("2.8") == 2.8
        && MetadataFormatting.parseAperture("0") == nil
        && MetadataFormatting.parseAperture("f/2.8") == nil,
      "aperture parsing")
    try SelfTest.check(
      MetadataFormatting.gpsLatitudeRef(37.5) == "N"
        && MetadataFormatting.gpsLatitudeRef(-33.9) == "S"
        && MetadataFormatting.gpsLongitudeRef(127.0) == "E"
        && MetadataFormatting.gpsLongitudeRef(-74.0) == "W",
      "GPS hemisphere refs")
    try SelfTest.check(
      MetadataFormatting.isOriginalWritable(path: "/tmp/scan.JPG")
        && MetadataFormatting.isOriginalWritable(path: "/tmp/scan.tiff")
        && !MetadataFormatting.isOriginalWritable(path: "/tmp/scan.png")
        && !MetadataFormatting.isOriginalWritable(path: nil),
      "original writable extension check")

    // FrameValidation tests
    try FrameValidation.validate(
      capturedAt: "2026-10-27T14:30:00+09:00", latitude: 37.5, longitude: 127.0)
    let coords = try FrameValidation.parseCoordinates(latitudeText: "37.5", longitudeText: "127.0")
    try SelfTest.check(coords.0 == 37.5 && coords.1 == 127.0, "coordinate text parsing")
    let emptyCoords = try FrameValidation.parseCoordinates(latitudeText: "", longitudeText: "")
    try SelfTest.check(emptyCoords.0 == nil && emptyCoords.1 == nil, "empty coordinate text")
    var rejectedBadCoord = false
    do {
      _ = try FrameValidation.parseCoordinates(latitudeText: "abc", longitudeText: "127")
    } catch { rejectedBadCoord = true }
    try SelfTest.check(rejectedBadCoord, "non-numeric latitude rejected")
    var rejectedHalfCoord = false
    do {
      try FrameValidation.validate(capturedAt: "", latitude: 37.5, longitude: nil)
    } catch { rejectedHalfCoord = true }
    try SelfTest.check(rejectedHalfCoord, "unpaired coordinate rejected")

    // RollListQuery tests
    var rollA = Roll()
    rollA.title = "Kodak Gold 200 - 1"
    rollA.film = "Kodak Gold"
    rollA.filmSpeed = "200"
    rollA.camera = "Nikon FM2"
    rollA.created = "2026-01-02T00:00:00Z"
    var rollB = Roll()
    rollB.title = "Fujifilm C200 - 1"
    rollB.film = "Fujifilm C200"
    rollB.camera = "Olympus OM-1"
    rollB.created = "2026-01-01T00:00:00Z"
    let sortedByName = RollListQuery.filterAndSort(
      [rollA, rollB], search: "", sortBy: "name", descending: false)
    try SelfTest.check(sortedByName.map(\.id) == [rollB.id, rollA.id], "roll name ascending sort")
    let sortedByAddedDesc = RollListQuery.filterAndSort(
      [rollA, rollB], search: "", sortBy: "added", descending: true)
    try SelfTest.check(
      sortedByAddedDesc.map(\.id) == [rollA.id, rollB.id], "roll added descending sort")
    let filtered = RollListQuery.filterAndSort(
      [rollA, rollB], search: "fm2", sortBy: "name", descending: false)
    try SelfTest.check(filtered.map(\.id) == [rollA.id], "roll search matches camera")
    let groups = RollListQuery.groupedByCompany([rollA, rollB])
    try SelfTest.check(groups.map(\.company) == ["FUJIFILM", "Kodak"], "roll company grouping")

    // OAuthTokenClient encoding test
    let encoded = String(
      data: OAuthTokenClient.formEncoded(["b": "hello world", "a": "x+y/z="]), encoding: .utf8)
    try SelfTest.check(encoded == "a=x%2By%2Fz%3D&b=hello%20world", "OAuth form encoding")

    // ScanImportHelper ZIP extraction, filtering, and natural sort test
    let zipScratch = FileManager.default.temporaryDirectory.appendingPathComponent(
      "FilmArchive-zip-test-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: zipScratch) }
    let srcDir = zipScratch.appendingPathComponent("lab_scans")
    let macosxDir = srcDir.appendingPathComponent("__MACOSX")
    try FileManager.default.createDirectory(at: macosxDir, withIntermediateDirectories: true)
    try Data([0xFF, 0xD8, 0xFF]).write(to: srcDir.appendingPathComponent("scan_10.jpg"))
    try Data([0xFF, 0xD8, 0xFF]).write(to: srcDir.appendingPathComponent("scan_2.jpg"))
    try Data([0x00]).write(to: srcDir.appendingPathComponent("notes.txt"))
    try Data([0x00]).write(to: macosxDir.appendingPathComponent("._scan_2.jpg"))
    let zipURL = zipScratch.appendingPathComponent("lab_scans.zip")
    let zipRes = try Subprocess.run(
      executable: "/usr/bin/ditto",
      arguments: ["-c", "-k", srcDir.path, zipURL.path],
      combineOutput: true)
    try SelfTest.check(zipRes.status == 0, "create lab scan zip")
    let prepared = try ScanImportHelper.prepare(from: [zipURL])
    try SelfTest.check(
      prepared.urls.map(\.lastPathComponent) == ["scan_2.jpg", "scan_10.jpg"],
      "zip scan extraction skips hidden/__MACOSX and sorts naturally")
    try SelfTest.check(!prepared.recordOriginalPaths, "zip scan does not record temp originalPath")
    let extractedTemp = prepared.temporaryDirectory
    prepared.cleanup()
    if let extractedTemp {
      try SelfTest.check(
        !FileManager.default.fileExists(atPath: extractedTemp.path),
        "zip scan cleanup removes temp directory")
    }

    // LibraryBackupState isolation per library root
    let libA = zipScratch.appendingPathComponent("libA")
    let libB = zipScratch.appendingPathComponent("libB")
    try FileManager.default.createDirectory(at: libA, withIntermediateDirectories: true)
    try FileManager.default.createDirectory(at: libB, withIntermediateDirectories: true)
    var stateA = LibraryBackupState()
    stateA.lastBackup = "2026-12-17 18:00"
    stateA.revision = 42
    stateA.backedRevision = 42
    stateA.driveBackupFolder = "folder-A"
    try stateA.save(root: libA)
    let loadedA = LibraryBackupState.load(root: libA, migrateDefaults: false)
    let loadedB = LibraryBackupState.load(root: libB, migrateDefaults: false)
    try SelfTest.check(loadedA == stateA, "library A backup state persisted")
    try SelfTest.check(loadedB == LibraryBackupState(), "library B backup state stays isolated")

    // DriveRestorePlan staging + atomic library replacement + digest mismatch rejection
    let dbPayload = Data("sqlite-test-bytes".utf8)
    let imgPayload = Data([0xFF, 0xD8, 0xFF, 0xE0])
    let sourceFilesDir = zipScratch.appendingPathComponent("remote-src")
    try FileManager.default.createDirectory(at: sourceFilesDir, withIntermediateDirectories: true)
    let remoteDB = sourceFilesDir.appendingPathComponent("archive.sqlite")
    let remoteImg = sourceFilesDir.appendingPathComponent("frame01.jpg")
    try dbPayload.write(to: remoteDB)
    try imgPayload.write(to: remoteImg)
    let dbDigest = try BackupDigest.read(remoteDB)
    let imgDigest = try BackupDigest.read(remoteImg)

    struct MockRestoreRemote: BackupRestoreRemote {
      let files: [String: Data]
      func downloadFile(fileID: String, to destination: URL, expected: BackupDigest) async throws {
        guard let data = files[fileID] else { throw ArchiveError("missing \(fileID)") }
        try FileManager.default.createDirectory(
          at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: destination, options: .atomic)
        let actual = try BackupDigest.read(destination)
        guard actual == expected else {
          try? FileManager.default.removeItem(at: destination)
          throw ArchiveError("복원 파일 무결성 검증 실패")
        }
      }
    }

    let manifest = DriveManifest(
      libraryID: "lib-uuid",
      createdAt: "2026-12-17T09:00:00Z",
      database: DriveManifestEntry(path: "archive.sqlite", fileID: "db-id", digest: dbDigest),
      files: [DriveManifestEntry(path: "images/roll/frame01.jpg", fileID: "img-id", digest: imgDigest)]
    )
    let mockRemote = MockRestoreRemote(files: ["db-id": dbPayload, "img-id": imgPayload])
    let stageDir = zipScratch.appendingPathComponent("stage-restore")
    try FileManager.default.createDirectory(at: stageDir, withIntermediateDirectories: true)
    let sem = DispatchSemaphore(value: 0)
    var restoreError: Error?
    Task.detached {
      do {
        try await DriveRestorePlan.stageRestore(
          manifest: manifest, remote: mockRemote, stagingRoot: stageDir, progress: { _ in })
      } catch {
        restoreError = error
      }
      sem.signal()
    }
    sem.wait()
    if let restoreError { throw restoreError }
    try SelfTest.check(
      FileManager.default.fileExists(atPath: stageDir.appendingPathComponent("images/roll/frame01.jpg").path),
      "staged restore writes relative image path")

    // Apply onto existing library with safety backup
    let liveLib = zipScratch.appendingPathComponent("live-lib")
    try FileManager.default.createDirectory(at: liveLib, withIntermediateDirectories: true)
    try Data("old-db".utf8).write(to: liveLib.appendingPathComponent("archive.sqlite"))
    let safetyBackup = try DriveRestorePlan.applyStagedLibrary(stagingRoot: stageDir, to: liveLib)
    try SelfTest.check(safetyBackup != nil, "applyStagedLibrary keeps safety copy of previous DB")
    try SelfTest.check(
      try Data(contentsOf: liveLib.appendingPathComponent("archive.sqlite")) == dbPayload,
      "applyStagedLibrary replaces live DB atomically")

    // Verify digest mismatch rejection
    let badManifest = DriveManifest(
      libraryID: "lib-uuid",
      createdAt: "2026-12-17T09:00:00Z",
      database: DriveManifestEntry(path: "archive.sqlite", fileID: "db-id", digest: imgDigest),
      files: []
    )
    let badStage = zipScratch.appendingPathComponent("bad-stage")
    try FileManager.default.createDirectory(at: badStage, withIntermediateDirectories: true)
    let semBad = DispatchSemaphore(value: 0)
    var rejected = false
    Task.detached {
      do {
        try await DriveRestorePlan.stageRestore(
          manifest: badManifest, remote: mockRemote, stagingRoot: badStage, progress: { _ in })
      } catch {
        rejected = true
      }
      semBad.signal()
    }
    semBad.wait()
    try SelfTest.check(rejected, "stageRestore rejects digest mismatch")

    print("Shared metadata, validation, roll list query, OAuth, ZIP import, backup state, and restore helpers: PASS")
  }
}
