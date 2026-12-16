import Foundation

private actor BackupTestRemote: BackupFileRemote {
  var objects: [DriveObject] = []
  var failNext = false
  var placements = 0
  func setFailure() { failNext = true }
  func place(_ object: DriveObject, name: String, parent: String, mimeType: String?) async throws -> DriveObject {
    placements += 1
    var moved = object; moved.name = name; moved.parents = [parent]; moved.mimeType = mimeType
    if let i = objects.firstIndex(where: { $0.id == object.id }) { objects[i] = moved }
    return moved
  }
  func upload(_ file: URL, name: String, parent: String, digest: BackupDigest, path: String) async throws -> DriveObject {
    if failNext { failNext = false; throw ArchiveError("simulated connection interruption") }
    guard try BackupDigest.read(file) == digest else { throw ArchiveError("uploaded bytes differ") }
    let object = DriveObject(id: UUID().uuidString, name: name, size: String(digest.bytes), md5Checksum: digest.md5,
      appProperties: ["faPath": BackupDigest.pathKey(path), "faSHA256": digest.sha256], parents: [parent], mimeType: "image/jpeg")
    objects.append(object); return object
  }
}
private final class BackupAPIStub: URLProtocol {
  static var disabled = false
  static var requestedSecondPage = false
  override class func canInit(with request: URLRequest) -> Bool { true }
  override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
  override func startLoading() {
    let url = request.url!
    var code = 200
    var json: [String: Any] = [:]
    if url.host == "oauth2.googleapis.com" { json = ["access_token": "test-token", "expires_in": 3600] }
    else if Self.disabled { code = 403; json = ["error": ["status": "PERMISSION_DENIED", "details": [["reason": "SERVICE_DISABLED"]]]] }
    else {
      let next = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.contains { $0.name == "pageToken" && $0.value == "second" } == true
      Self.requestedSecondPage = next
      json = ["files": [["id": next ? "second-file" : "first-file"]]]
      if !next { json["nextPageToken"] = "second" }
    }
    let body = try! JSONSerialization.data(withJSONObject: json)
    client?.urlProtocol(self, didReceive: HTTPURLResponse(url: url, statusCode: code, httpVersion: "HTTP/1.1", headerFields: ["Content-Type": "application/json"])!, cacheStoragePolicy: .notAllowed)
    client?.urlProtocol(self, didLoad: body); client?.urlProtocolDidFinishLoading(self)
  }
  override func stopLoading() {}
}
@MainActor enum FileBackupTests {
  static func run() async throws {
    let temp = FileManager.default.temporaryDirectory.appendingPathComponent("FilmArchive-file-tests-" + UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: temp) }
    let images = temp.appendingPathComponent("images")
    try FileManager.default.createDirectory(at: images.appendingPathComponent("support"), withIntermediateDirectories: true)
    try Data("original-a".utf8).write(to: images.appendingPathComponent("a.jpg"))
    try Data("original-b".utf8).write(to: images.appendingPathComponent("support/b.tif"))
    var sequence = 0
    func prepare() async throws -> [PreparedBackupFile] {
      sequence += 1
      return try await FileBackupPlan.prepare(images: images, staging: temp.appendingPathComponent("staging-\(sequence)"))
    }
    var lock: FileBackupLock? = try FileBackupLock(root: temp)
    var locked = false
    do { _ = try FileBackupLock(root: temp) } catch { locked = true }
    try SelfTest.check(locked, "concurrent backup of same library rejected")
    withExtendedLifetime(lock) {}
    lock = nil
    _ = try FileBackupLock(root: temp)
    let remote = BackupTestRemote()
    let firstFiles = try await prepare()
    let first = try await FileBackupPlan.send(firstFiles, remote: [], service: remote, parent: "images", progress: { _ in })
    try SelfTest.check(first.uploaded == 2 && first.reused == 0, "first backup uploads individual files including nested support")
    let originalRemote = await remote.objects
    let unchanged = try await FileBackupPlan.send(prepare(), remote: originalRemote, service: remote, parent: "images", progress: { _ in })
    try SelfTest.check(unchanged.uploaded == 0 && unchanged.reused == 2, "unchanged backup uploads no image bytes")
    try Data("changed-a".utf8).write(to: images.appendingPathComponent("a.jpg"))
    try Data("new-c".utf8).write(to: images.appendingPathComponent("c.jpg"))
    let changedFiles = try await prepare()
    let changed = try await FileBackupPlan.send(changedFiles, remote: originalRemote, service: remote, parent: "images", progress: { _ in })
    try SelfTest.check(changed.uploaded == 2 && changed.reused == 1, "one addition and one modification upload only two files")
    try SelfTest.check(first.entries.first { $0.path == "images/a.jpg" }?.fileID != changed.entries.first { $0.path == "images/a.jpg" }?.fileID, "changed image preserves old snapshot object")
    try SelfTest.check(try BackupDigest.read(firstFiles.first { $0.path == "images/a.jpg" }!.url) == first.entries.first { $0.path == "images/a.jpg" }!.digest, "staged snapshot stays immutable after local edit")
    var damaged = (await remote.objects).first { $0.appProperties?["faPath"] == BackupDigest.pathKey("images/c.jpg") }!
    damaged.md5Checksum = "incorrect"
    try SelfTest.check(FileBackupPlan.reuse(changedFiles.first { $0.path == "images/c.jpg" }!, remote: [damaged]) == nil, "remote checksum mismatch is never reused")
    try Data("new-d".utf8).write(to: images.appendingPathComponent("d.jpg"))
    let interruptedFiles = try await prepare()
    await remote.setFailure()
    var failed = false
    do { _ = try await FileBackupPlan.send(interruptedFiles, remote: remote.objects, service: remote, parent: "images", progress: { _ in }) }
    catch { failed = true }
    try SelfTest.check(failed, "partial upload never returns backup success")
    let retry = try await FileBackupPlan.send(interruptedFiles, remote: remote.objects, service: remote, parent: "images", progress: { _ in })
    try SelfTest.check(retry.uploaded == 1 && retry.reused == 3, "retry reuses verified completed files")
    let manifest = DriveManifest(libraryID: UUID().uuidString, createdAt: "test", database: DriveManifestEntry(path: "archive.sqlite", fileID: "db", digest: firstFiles[0].digest), files: retry.entries)
    let decoded = try JSONDecoder().decode(DriveManifest.self, from: JSONEncoder().encode(manifest))
    try SelfTest.check(decoded.files.count == 4 && Set(decoded.files.map(\.path)).count == 4, "manifest maps every relative restore path to verified object")
    var r1 = Roll(); r1.title = "Kodak Gold 200 - 1"
    var r2 = Roll(); r2.title = "Kodak Gold 200 - 2"
    let f1 = Frame(rollID: r1.id, number: 1, image: "uuid1.jpg", originalPath: "/source/roll1/000001.jpg")
    let f2 = Frame(rollID: r2.id, number: 1, image: "uuid2.jpg", originalPath: "/source/roll2/000001.jpg")
    let labels = BackupRollLayout.labels(rolls: [r1, r2], frames: [f1, f2])
    try SelfTest.check(labels["images/uuid1.jpg"]?.name == "000001.jpg" && labels["images/uuid2.jpg"]?.name == "000001.jpg", "same original filename preserved across different rolls")
    try SelfTest.check(labels["images/uuid1.jpg"]?.rollID != labels["images/uuid2.jpg"]?.rollID, "roll folders remain separate")
    let duplicate = Frame(rollID: r1.id, number: 2, image: "uuid3.jpg", originalPath: "/other/000001.jpg")
    let collision = BackupRollLayout.labels(rolls: [r1], frames: [f1, duplicate])
    try SelfTest.check(collision["images/uuid1.jpg"]?.name != collision["images/uuid3.jpg"]?.name, "same-roll filename collision never overwrites")
    var movedFiles = interruptedFiles
    for i in movedFiles.indices { movedFiles[i].parentID = "roll-folder"; movedFiles[i].remoteName = "original-" + String(i) + ".jpg" }
    let movedResult = try await FileBackupPlan.send(movedFiles, remote: remote.objects, service: remote, parent: "legacy-images", progress: { _ in })
    try SelfTest.check(movedResult.uploaded == 0 && movedResult.reused == movedFiles.count, "existing UUID backup migrates by rename/move without reupload")
    let placedObjects = await remote.objects
    for file in movedFiles {
      let o = placedObjects.first { $0.id == movedResult.entries.first(where: { $0.path == file.path })?.fileID }
      try SelfTest.check(o?.name == file.remoteName && o?.parents == ["roll-folder"], "reused file name and roll parent corrected")
    }
    let config = URLSessionConfiguration.ephemeral; config.protocolClasses = [BackupAPIStub.self]
    let service = DriveFileService(credentials: OAuthCredentials(clientID: "test", clientSecret: "test", refreshToken: "test"), session: URLSession(configuration: config))
    let all = try await service.list("'folder' in parents")
    try SelfTest.check(all.count == 2 && BackupAPIStub.requestedSecondPage, "Drive listing follows pagination")
    BackupAPIStub.disabled = true
    var usefulError = false
    do { _ = try await service.list("'folder' in parents") } catch { usefulError = error.localizedDescription.contains("API가 꺼져") }
    try SelfTest.check(usefulError, "disabled Drive API reports actionable error")
    let fastImages = temp.appendingPathComponent("fast-images")
    let fastStaging = temp.appendingPathComponent("fast-staging")
    let cacheURL = temp.appendingPathComponent("digests.json")
    try FileManager.default.createDirectory(at: fastImages, withIntermediateDirectories: true)
    let fastSource = fastImages.appendingPathComponent("original.jpg")
    try Data("fast-original".utf8).write(to: fastSource)
    let fastRemote = BackupTestRemote()
    var fast = try await FileBackupPlan.prepare(images: fastImages, staging: fastStaging, cacheURL: cacheURL)
    fast[0].parentID = "roll-fast"; fast[0].remoteName = "original.jpg"
    try SelfTest.check(fast[0].url.resolvingSymlinksInPath() == fastSource.resolvingSymlinksInPath() && fast[0].sourceStamp != nil, "fast plan stages no whole-library copies")
    let firstFast = try await FileBackupPlan.send(fast, remote: [], service: fastRemote, parent: "support", progress: { _ in })
    try SelfTest.check(firstFast.uploaded == 1, "on-demand copy uploads verified bytes")
    try SelfTest.check(try FileManager.default.contentsOfDirectory(atPath: fastStaging.path).isEmpty, "upload copies released promptly")
    let initialPlacements = await fastRemote.placements
    let sameFast = try await FileBackupPlan.send(fast, remote: fastRemote.objects, service: fastRemote, parent: "support", progress: { _ in })
    try SelfTest.check(sameFast.uploaded == 0 && sameFast.reused == 1, "unchanged fast backup reuses image")
    let finalPlacements = await fastRemote.placements
    try SelfTest.check(finalPlacements == initialPlacements, "unchanged remote needs no PATCH")
    var renamed = fast
    renamed[0].path = "images/new-roll/original.jpg"
    let renamedResult = try await FileBackupPlan.send(renamed, remote: fastRemote.objects, service: fastRemote, parent: "support", progress: { _ in })
    try SelfTest.check(renamedResult.uploaded == 0 && renamedResult.reused == 1, "local path change uses content index and existing roll file")
    var otherRoll = renamed; otherRoll[0].parentID = "another-roll"; otherRoll[0].path = "images/another-roll/original.jpg"
    let otherResult = try await FileBackupPlan.send(otherRoll, remote: fastRemote.objects, service: fastRemote, parent: "support", progress: { _ in })
    try SelfTest.check(otherResult.uploaded == 1, "same bytes in another roll remain independently placed")
    let superseded = FileBackupPlan.superseded(remote: await fastRemote.objects, files: renamed, currentIDs: [])
    try SelfTest.check(superseded.count == 1 && superseded[0].id == renamedResult.entries[0].fileID, "old versions remain identifiable after local path migration without touching another roll")
    let kept = FileBackupPlan.superseded(remote: await fastRemote.objects, files: renamed, currentIDs: Set(renamedResult.entries.map(\.fileID)))
    try SelfTest.check(kept.isEmpty, "current snapshot objects never moved into history")
    let oldDate = try fastSource.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate!
    try Data("fast-modified".utf8).write(to: fastSource)
    try FileManager.default.setAttributes([.modificationDate: oldDate], ofItemAtPath: fastSource.path)
    let changedFast = try await FileBackupPlan.prepare(images: fastImages, staging: fastStaging, cacheURL: cacheURL)
    try SelfTest.check(changedFast[0].digest != fast[0].digest, "same-size write with restored mtime invalidates cache through ctime/inode")
    var rejectedMutation = false
    do { _ = try await FileBackupPlan.send(fast, remote: fastRemote.objects, service: fastRemote, parent: "support", progress: { _ in }) }
    catch { rejectedMutation = true }
    try SelfTest.check(rejectedMutation, "source change after prepare aborts rather than mixing snapshots")
    try Data("invalid cache".utf8).write(to: cacheURL)
    let recoveredCache = try await FileBackupPlan.prepare(images: fastImages, staging: fastStaging, cacheURL: cacheURL)
    try SelfTest.check(recoveredCache[0].digest == changedFast[0].digest, "corrupt digest cache rebuilds safely")
    if CommandLine.arguments.contains("--benchmark") { try await benchmark(temp: temp) }
    print("FILE BACKUP TEST PASS: first upload, zero reupload, additions, changes, old snapshots, checksums, interruption/retry, manifest, pagination, disabled API, lazy copies, path migration, digest cache, mutation detection")
  }
  private static func benchmark(temp: URL) async throws {
    let images = temp.appendingPathComponent("benchmark-images")
    try FileManager.default.createDirectory(at: images, withIntermediateDirectories: true)
    let data = Data(repeating: 0x5a, count: 1024 * 1024)
    for i in 0..<64 { try data.write(to: images.appendingPathComponent("\(i).jpg")) }
    let start = Date()
    _ = try await FileBackupPlan.prepare(images: images, staging: temp.appendingPathComponent("benchmark-old"))
    let old = Date().timeIntervalSince(start)
    let cache = temp.appendingPathComponent("benchmark-cache.json")
    _ = try await FileBackupPlan.prepare(images: images, staging: temp.appendingPathComponent("benchmark-fast"), cacheURL: cache)
    let warmStart = Date()
    let warm = try await FileBackupPlan.prepare(images: images, staging: temp.appendingPathComponent("benchmark-warm"), cacheURL: cache)
    let duration = Date().timeIntervalSince(warmStart)
    try SelfTest.check(warm.count == 64 && FileManager.default.contentsOfDirectory(atPath: temp.appendingPathComponent("benchmark-warm").path).isEmpty, "warm benchmark has zero image staging")
    print(String(format: "BENCHMARK 64 files / 64 MiB: old %.4fs + 64 MiB staged; warm cache %.4fs + 0 image bytes staged", old, duration))
  }

}
