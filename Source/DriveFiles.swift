import CryptoKit
import Darwin
import Foundation
import UniformTypeIdentifiers

struct BackupDigest: Codable, Equatable, Sendable {
  var bytes: Int64
  var sha256: String
  var md5: String
  static func read(_ url: URL) throws -> BackupDigest {
    let file = try FileHandle(forReadingFrom: url)
    defer { try? file.close() }
    var sha = SHA256(), md5 = Insecure.MD5(), size: Int64 = 0
    while let chunk = try file.read(upToCount: 1024 * 1024), !chunk.isEmpty {
      try Task.checkCancellation()
      sha.update(data: chunk); md5.update(data: chunk); size += Int64(chunk.count)
    }
    return BackupDigest(bytes: size, sha256: hex(sha.finalize()), md5: hex(md5.finalize()))
  }
  static func hex<T: Sequence>(_ bytes: T) -> String where T.Element == UInt8 {
    bytes.map { String(format: "%02x", $0) }.joined()
  }
  static func pathKey(_ path: String) -> String { hex(SHA256.hash(data: Data(path.utf8))) }
}
struct DriveObject: Decodable, Sendable {
  var id: String
  var name: String?
  var size: String?
  var md5Checksum: String?
  var appProperties: [String: String]?
  var parents: [String]? = nil
  var mimeType: String? = nil
  func matches(_ digest: BackupDigest) -> Bool {
    size == String(digest.bytes) && md5Checksum == digest.md5
      && appProperties?["faSHA256"] == digest.sha256
  }
}
struct DriveManifestEntry: Codable, Sendable {
  var path: String
  var fileID: String
  var digest: BackupDigest
}
struct DriveManifest: Codable, Sendable {
  var format = "FilmArchiveFiles"
  var schemaVersion = 1
  var libraryID: String
  var createdAt: String
  var database: DriveManifestEntry
  var files: [DriveManifestEntry]
}
struct DriveBackupResult: Sendable {
  var folderID: String
  var uploaded: Int
  var reused: Int
}

// A backup is published only by uploading manifest.json after all referenced files verify.
// Image objects are immutable: a changed image creates a new object, preserving old snapshots.
protocol BackupFileRemote: Sendable {
  func upload(_ file: URL, name: String, parent: String, digest: BackupDigest, path: String) async throws -> DriveObject
  func place(_ object: DriveObject, name: String, parent: String, mimeType: String?) async throws -> DriveObject
}
actor DriveFileService: BackupFileRemote {
  private let credentials: OAuthCredentials
  private let session: URLSession
  private var accessToken = ""
  private var expires = Date.distantPast
  static let fields = "id,name,size,md5Checksum,appProperties,parents,mimeType"
  init(credentials: OAuthCredentials, session: URLSession = .shared) {
    self.credentials = credentials; self.session = session
  }
  private func token() async throws -> String {
    if !accessToken.isEmpty && expires > Date() { return accessToken }
    let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-._~"))
    let fields = ["client_id": credentials.clientID, "client_secret": credentials.clientSecret,
                  "refresh_token": credentials.refreshToken, "grant_type": "refresh_token"]
    var request = URLRequest(url: URL(string: "https://oauth2.googleapis.com/token")!)
    request.httpMethod = "POST"
    request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
    request.httpBody = Data(fields.sorted(by: { $0.key < $1.key }).map {
      "\($0.key)=\($0.value.addingPercentEncoding(withAllowedCharacters: allowed)!)"
    }.joined(separator: "&").utf8)
    let (body, response) = try await session.data(for: request)
    guard let response = response as? HTTPURLResponse, response.statusCode == 200,
      let object = try JSONSerialization.jsonObject(with: body) as? [String: Any],
      let value = object["access_token"] as? String
    else { throw ArchiveError("Google 로그인이 만료됐습니다. 설정에서 다시 연결하세요.") }
    accessToken = value
    expires = Date().addingTimeInterval(max(30, (object["expires_in"] as? Double ?? 3600) - 120))
    return value
  }
  private func url(_ path: String, _ query: [String: String] = [:]) -> URL {
    var parts = URLComponents(string: "https://www.googleapis.com/drive/v3/" + path)!
    parts.queryItems = query.sorted(by: { $0.key < $1.key }).map { URLQueryItem(name: $0.key, value: $0.value) }
    return parts.url!
  }
  private func checked(_ body: Data, _ response: URLResponse) throws -> HTTPURLResponse {
    guard let http = response as? HTTPURLResponse else { throw ArchiveError("Drive 응답을 읽지 못했습니다.") }
    guard (200...299).contains(http.statusCode) else {
      let text = String(data: body, encoding: .utf8) ?? ""
      if text.contains("SERVICE_DISABLED") || text.contains("accessNotConfigured") {
        throw ArchiveError("Google Drive API가 꺼져 있습니다. Google Cloud의 Film Archive 프로젝트에서 Google Drive API를 사용 설정하세요.")
      }
      if text.contains("storageQuotaExceeded") { throw ArchiveError("Google Drive 저장공간이 부족합니다.") }
      throw ArchiveError("Drive 요청 실패 (HTTP \(http.statusCode)). 연결과 API 설정을 확인하세요. 완료된 파일은 다음 백업에서 재사용합니다.")
    }
    return http
  }
  private func request(_ request: URLRequest) async throws -> Data {
    var last: Error = ArchiveError("Drive 요청 실패")
    for attempt in 0..<3 {
      try Task.checkCancellation()
      do {
        var r = request
        r.setValue("Bearer \(try await token())", forHTTPHeaderField: "Authorization")
        let (body, response) = try await session.data(for: r)
        if let h = response as? HTTPURLResponse {
          if h.statusCode == 401 { accessToken = ""; expires = .distantPast; continue }
          if h.statusCode == 429 || h.statusCode >= 500 {
            last = ArchiveError("Drive가 일시적으로 응답하지 않습니다. 완료된 파일은 다음 백업에서 재사용합니다.")
          } else {
            _ = try checked(body, response); return body
          }
        }
      } catch let e as URLError { last = e }
      if attempt < 2 { try await Task.sleep(nanoseconds: UInt64(attempt + 1) * 1_000_000_000) }
    }
    throw last
  }
  private func jsonRequest(_ path: String, method: String = "GET", query: [String: String] = [:], object: [String: Any]? = nil) async throws -> Data {
    var r = URLRequest(url: url(path, query)); r.httpMethod = method
    if let object {
      r.setValue("application/json; charset=UTF-8", forHTTPHeaderField: "Content-Type")
      r.httpBody = try JSONSerialization.data(withJSONObject: object)
    }
    return try await request(r)
  }
  func list(_ query: String) async throws -> [DriveObject] {
    struct Page: Decodable { var files: [DriveObject]; var nextPageToken: String?; var incompleteSearch: Bool? }
    var all: [DriveObject] = [], page: String? = nil
    repeat {
      var parameters = ["q": "trashed = false and (\(query))", "pageSize": "1000",
                        "fields": "nextPageToken,incompleteSearch,files(\(Self.fields))"]
      if let page { parameters["pageToken"] = page }
      let result = try JSONDecoder().decode(Page.self, from: await jsonRequest("files", query: parameters))
      guard result.incompleteSearch != true else { throw ArchiveError("Drive 파일 목록이 완전하지 않아 백업을 중단했습니다. 다시 시도하세요.") }
      all += result.files; page = result.nextPageToken
    } while page != nil
    return all
  }
  private func newID() async throws -> String {
    struct IDs: Decodable { var ids: [String] }
    let result = try JSONDecoder().decode(IDs.self, from: await jsonRequest("files/generateIds", query: ["count": "1", "space": "drive", "type": "files"]))
    guard let id = result.ids.first else { throw ArchiveError("Drive 파일 ID를 받지 못했습니다.") }
    return id
  }
  private func get(_ id: String) async throws -> DriveObject {
    try JSONDecoder().decode(DriveObject.self, from: await jsonRequest("files/\(id)", query: ["fields": Self.fields]))
  }
  func folder(_ name: String, parent: String?, role: String, libraryID: String? = nil) async throws -> String {
    var query = "mimeType = 'application/vnd.google-apps.folder' and appProperties has { key='faRole' and value='\(role)' }"
    if let parent { query += " and '\(parent)' in parents" }
    if let libraryID { query += " and appProperties has { key='faLibrary' and value='\(libraryID)' }" }
    if let found = try await list(query).sorted(by: { $0.id < $1.id }).first {
      if found.name != name {
        _ = try await jsonRequest("files/\(found.id)", method: "PATCH", query: ["fields": Self.fields], object: ["name": name])
      }
      return found.id
    }
    let id = try await newID()
    var props = ["faRole": role]
    if let libraryID { props["faLibrary"] = libraryID }
    var metadata: [String: Any] = ["id": id, "name": name, "mimeType": "application/vnd.google-apps.folder", "appProperties": props]
    if let parent { metadata["parents"] = [parent] }
    do {
      let data = try await jsonRequest("files", method: "POST", query: ["fields": Self.fields], object: metadata)
      return try JSONDecoder().decode(DriveObject.self, from: data).id
    } catch {
      // Reusing a pre-generated ID makes a lost create response safe to recover.
      if let object = try? await get(id) { return object.id }
      throw error
    }
  }
  func trashEmptyFolder(_ id: String) async throws {
    guard try await list("'\(id)' in parents").isEmpty else { return }
    _ = try await jsonRequest("files/\(id)", method: "PATCH", query: ["fields": "id"], object: ["trashed": true])
  }
  func place(_ object: DriveObject, name: String, parent: String, mimeType: String?) async throws -> DriveObject {
    let currentParents = object.parents ?? []
    var query = ["fields": Self.fields]
    var metadata: [String: Any] = [:]
    if object.name != name { metadata["name"] = name }
    if let mimeType, object.mimeType != mimeType { metadata["mimeType"] = mimeType }
    if !currentParents.contains(parent) { query["addParents"] = parent }
    let old = currentParents.filter { $0 != parent }
    if !old.isEmpty { query["removeParents"] = old.joined(separator: ",") }
    guard !metadata.isEmpty || query.count > 1 else { return object }
    return try JSONDecoder().decode(DriveObject.self, from: await jsonRequest("files/\(object.id)", method: "PATCH", query: query, object: metadata))
  }
  func upload(_ file: URL, name: String, parent: String, digest: BackupDigest, path: String) async throws -> DriveObject {
    let id = try await newID()
    let mime = UTType(filenameExtension: URL(fileURLWithPath: name).pathExtension)?.preferredMIMEType ?? "application/octet-stream"
    var parts = URLComponents(string: "https://www.googleapis.com/upload/drive/v3/files")!
    parts.queryItems = [URLQueryItem(name: "uploadType", value: "resumable"), URLQueryItem(name: "fields", value: Self.fields)]
    var start = URLRequest(url: parts.url!); start.httpMethod = "POST"
    start.setValue("Bearer \(try await token())", forHTTPHeaderField: "Authorization")
    start.setValue("application/json; charset=UTF-8", forHTTPHeaderField: "Content-Type")
    start.setValue(mime, forHTTPHeaderField: "X-Upload-Content-Type")
    start.setValue(String(digest.bytes), forHTTPHeaderField: "X-Upload-Content-Length")
    start.httpBody = try JSONSerialization.data(withJSONObject: [
      "id": id, "name": name, "parents": [parent], "mimeType": mime,
      "appProperties": ["faSHA256": digest.sha256, "faPath": BackupDigest.pathKey(path)],
    ])
    do {
      let (body, response) = try await session.data(for: start)
      let http = try checked(body, response)
      guard let location = http.value(forHTTPHeaderField: "Location"), let target = URL(string: location),
        target.scheme == "https", ["www.googleapis.com", "content.googleapis.com"].contains(target.host ?? "")
      else { throw ArchiveError("올바른 Drive 업로드 주소를 받지 못했습니다.") }
      var put = URLRequest(url: target); put.httpMethod = "PUT"; put.timeoutInterval = 600
      put.setValue("Bearer \(try await token())", forHTTPHeaderField: "Authorization")
      put.setValue(mime, forHTTPHeaderField: "Content-Type")
      let (data, result) = try await session.upload(for: put, fromFile: file)
      _ = try checked(data, result)
      let object = try JSONDecoder().decode(DriveObject.self, from: data)
      guard object.matches(digest) else { throw ArchiveError("Drive 파일 크기·체크섬 검증 실패: \(name)") }
      return object
    } catch {
      // A response can disappear after a successful upload. Verify before reporting failure.
      if let object = try? await get(id), object.matches(digest) { return object }
      throw error
    }
  }
}

@MainActor extension Drive {
  func backupFiles(snapshot: URL, images: URL, libraryID: String, expectedPaths: [String], rolls: [Roll], frames: [Frame], progress: @escaping (String) -> Void) async throws -> DriveBackupResult {
    guard let credentials = Keychain.load(), !credentials.refreshToken.isEmpty else { throw ArchiveError("Google Drive를 먼저 연결하세요.") }
    let service = DriveFileService(credentials: credentials)
    // This first request detects a disabled API before hashing/copying any large files.
    let root = try await service.folder("Film Archive", parent: nil, role: "root-v2")
    let library = try await service.folder("보관함-\(libraryID.prefix(8))", parent: root, role: "library-v2", libraryID: libraryID)
    let legacyFolders = try await service.list("'\(library)' in parents and mimeType = 'application/vnd.google-apps.folder' and appProperties has { key='faRole' and value='images-v2' }")
    let backups = try await service.folder("backups", parent: library, role: "backups-v2")
    let versions = try await service.folder("_이전 버전", parent: library, role: "versions-v3")
    let support = try await service.folder("_보조 파일", parent: library, role: "support-v3")
    progress("롤별 Drive 폴더를 확인하는 중…")
    var remote: [DriveObject] = []
    let children = try await service.list("'\(library)' in parents and mimeType = 'application/vnd.google-apps.folder'")
    let labels = BackupRollLayout.labels(rolls: rolls, frames: frames)
    var folders: [String: String] = [:]
    for roll in rolls.sorted(by: { $0.title.localizedStandardCompare($1.title) == .orderedAscending }) {
      let name = BackupRollLayout.folderName(roll, among: rolls)
      let role = "roll-v3-" + roll.id
      let existing = children.filter { $0.appProperties?["faRole"] == role }.sorted { $0.id < $1.id }.first
      let folder: String
      if let existing, existing.name == name { folder = existing.id }
      else { folder = try await service.folder(name, parent: library, role: role) }
      folders[roll.id] = folder
    }
    let parents = Array(Set(Array(folders.values) + legacyFolders.map(\.id) + [versions, support])).sorted()
    for offset in stride(from: 0, to: parents.count, by: 20) {
      try Task.checkCancellation()
      let query = parents[offset..<min(offset + 20, parents.count)].map { "'\($0)' in parents" }.joined(separator: " or ")
      remote += try await service.list("(" + query + ")")
    }
    progress("사진 변경 사항을 확인하는 중…")
    var entries = try await FileBackupPlan.prepare(images: images, staging: snapshot.appendingPathComponent("files"), cacheURL: images.deletingLastPathComponent().appendingPathComponent(".backup-digests.json"))
    let missing = Set(expectedPaths).subtracting(Set(entries.map(\.path)))
    guard missing.isEmpty else { throw ArchiveError("보관함 사진 \(missing.count)개가 없어 백업을 완료할 수 없습니다.") }
    for index in entries.indices {
      if let label = labels[entries[index].path], let parent = folders[label.rollID] {
        entries[index].remoteName = label.name; entries[index].parentID = parent
      } else {
        entries[index].parentID = support
      }
    }
    let result = try await FileBackupPlan.send(entries, remote: remote, service: service, parent: support, progress: progress)
    let currentIDs = Set(result.entries.map(\.fileID))
    for old in FileBackupPlan.superseded(remote: remote, files: entries, currentIDs: currentIDs) {
      _ = try await service.place(old, name: old.name ?? old.id, parent: versions, mimeType: nil)
    }
    for folder in legacyFolders { try await service.trashEmptyFolder(folder.id) }
    let date = ISO8601DateFormatter().string(from: Date())
    let backup = try await service.folder(date.replacingOccurrences(of: ":", with: "-") + "-" + UUID().uuidString.prefix(8), parent: backups, role: UUID().uuidString)
    let databaseURL = snapshot.appendingPathComponent("archive.sqlite")
    let databaseDigest = try await Task.detached { try BackupDigest.read(databaseURL) }.value
    let database = try await service.upload(databaseURL, name: "archive.sqlite", parent: backup, digest: databaseDigest, path: "archive.sqlite")
    let manifest = DriveManifest(libraryID: libraryID, createdAt: date, database: DriveManifestEntry(path: "archive.sqlite", fileID: database.id, digest: databaseDigest), files: result.entries)
    let manifestURL = snapshot.appendingPathComponent("manifest.json")
    let encoder = JSONEncoder(); encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
    try encoder.encode(manifest).write(to: manifestURL, options: .atomic)
    let manifestDigest = try BackupDigest.read(manifestURL)
    _ = try await service.upload(manifestURL, name: "manifest.json", parent: backup, digest: manifestDigest, path: "manifest.json")
    return DriveBackupResult(folderID: library, uploaded: result.uploaded, reused: result.reused)
  }
}
struct PreparedBackupFile: Sendable {
  var path: String
  var url: URL
  var digest: BackupDigest
  var remoteName: String? = nil
  var parentID: String? = nil
  var sourceStamp: BackupFileStamp? = nil
  var stagingDirectory: URL? = nil
}
struct FileBackupPlan {
  static func prepare(images: URL, staging: URL, cacheURL: URL? = nil) async throws -> [PreparedBackupFile] {
    let task = Task.detached(priority: .utility) { try prepareSync(images: images, staging: staging, cacheURL: cacheURL) }
    return try await withTaskCancellationHandler(operation: { try await task.value }, onCancel: { task.cancel() })
  }
  private static func prepareSync(images: URL, staging: URL, cacheURL: URL?) throws -> [PreparedBackupFile] {
      let cached = cacheURL.flatMap { try? JSONDecoder().decode(BackupDigestCache.self, from: Data(contentsOf: $0)) } ?? BackupDigestCache()
      var updated = BackupDigestCache()
      try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: true)
      let base = images.standardizedFileURL.resolvingSymlinksInPath()
      var enumerationError: Error?
      guard let enumerator = FileManager.default.enumerator(at: base, includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey], options: [.skipsHiddenFiles], errorHandler: { _, error in enumerationError = error; return false }) else { throw ArchiveError("백업할 이미지 목록을 읽지 못했습니다.") }
      var files: [PreparedBackupFile] = []
      for case let file as URL in enumerator {
        try Task.checkCancellation()
        let values = try file.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
        if values.isSymbolicLink == true { throw ArchiveError("심볼릭 링크는 백업할 수 없습니다: \(file.lastPathComponent)") }
        guard values.isRegularFile == true else { continue }
        let relative = file.standardizedFileURL.pathComponents.dropFirst(base.pathComponents.count).joined(separator: "/")
        guard !relative.isEmpty, !relative.split(separator: "/").contains("..") else { throw ArchiveError("이미지 경로 오류") }
        if cacheURL != nil {
          let stamp = try BackupFileStamp.read(file)
          let digest = try cached.digest(for: stamp) ?? BackupDigest.read(file)
          guard try BackupFileStamp.read(file) == stamp else { throw ArchiveError("검사 중 사진이 변경됐습니다. 다시 백업해 주세요.") }
          updated.entries[stamp.identity] = BackupDigestCache.Entry(stamp: stamp, digest: digest)
          files.append(PreparedBackupFile(path: "images/" + relative, url: file, digest: digest, sourceStamp: stamp, stagingDirectory: staging))
        } else {
          let copy = staging.appendingPathComponent(relative)
          try FileManager.default.createDirectory(at: copy.deletingLastPathComponent(), withIntermediateDirectories: true)
          try FileManager.default.copyItem(at: file, to: copy)
          files.append(PreparedBackupFile(path: "images/" + relative, url: copy, digest: try BackupDigest.read(copy)))
        }
      }
      if let enumerationError { throw enumerationError }
      if let cacheURL { try JSONEncoder().encode(updated).write(to: cacheURL, options: .atomic) }
      return files.sorted { $0.path < $1.path }
  }
  static func reuse(_ file: PreparedBackupFile, remote: [DriveObject]) -> DriveObject? {
    remote.first { $0.appProperties?["faPath"] == BackupDigest.pathKey(file.path) && $0.matches(file.digest) }
      ?? remote.first { file.parentID != nil && $0.parents?.contains(file.parentID!) == true && $0.name == file.remoteName && $0.matches(file.digest) }
  }
  static func superseded(remote: [DriveObject], files: [PreparedBackupFile], currentIDs: Set<String>) -> [DriveObject] {
    let paths = Set(files.map { BackupDigest.pathKey($0.path) })
    let locations = Set(files.compactMap { file -> String? in
      guard let parent = file.parentID else { return nil }
      return parent + "\n" + (file.remoteName ?? file.url.lastPathComponent)
    })
    return remote.filter { object in
      guard !currentIDs.contains(object.id) else { return false }
      if paths.contains(object.appProperties?["faPath"] ?? "") { return true }
      return (object.parents ?? []).contains { locations.contains($0 + "\n" + (object.name ?? "")) }
    }
  }
  struct Result { var entries: [DriveManifestEntry]; var uploaded: Int; var reused: Int }
  @MainActor static func send(_ files: [PreparedBackupFile], remote: [DriveObject], service: any BackupFileRemote, parent: String, progress: @escaping (String) -> Void) async throws -> Result {
    var entries: [DriveManifestEntry] = [], pending: [PreparedBackupFile] = [], reused = 0, uploaded = 0
    let index = Dictionary(grouping: remote, by: { $0.appProperties?["faPath"] ?? "" })
    let contentIndex = Dictionary(grouping: remote, by: { $0.appProperties?["faSHA256"] ?? "" })
    for file in files {
      try Task.checkCancellation()
      if let stamp = file.sourceStamp, try BackupFileStamp.read(file.url) != stamp { throw ArchiveError("백업 준비 후 사진이 변경됐습니다. 다시 백업해 주세요.") }
      let candidates = (index[BackupDigest.pathKey(file.path)] ?? []) + (contentIndex[file.digest.sha256] ?? [])
      if let object = reuse(file, remote: candidates) {
        let name = file.remoteName ?? file.url.lastPathComponent
        let target = file.parentID ?? parent
        let mime = UTType(filenameExtension: URL(fileURLWithPath: name).pathExtension)?.preferredMIMEType
        if object.name != name || object.parents != [target] || (mime != nil && object.mimeType != mime) {
          _ = try await service.place(object, name: name, parent: target, mimeType: mime)
        }
        entries.append(DriveManifestEntry(path: file.path, fileID: object.id, digest: file.digest)); reused += 1
        progress("기존 파일을 롤별로 정리하는 중 · \(reused)개 확인")
      } else { pending.append(file) }
    }
    progress("사진 확인 완료 · \(reused)개 재사용 · \(pending.count)개 업로드 예정")
    try await withThrowingTaskGroup(of: DriveManifestEntry.self) { group in
      var iterator = pending.makeIterator()
      func enqueue(_ file: PreparedBackupFile) {
        group.addTask {
          let object = try await file.withUploadCopy { copy in
            try await service.upload(copy, name: file.remoteName ?? file.url.lastPathComponent, parent: file.parentID ?? parent, digest: file.digest, path: file.path)
          }
          return DriveManifestEntry(path: file.path, fileID: object.id, digest: file.digest)
        }
      }
      for _ in 0..<3 { if let file = iterator.next() { enqueue(file) } }
      for try await entry in group {
        entries.append(entry); uploaded += 1
        progress("Drive 사진 업로드 \(uploaded)/\(pending.count) · 기존 \(reused)개 재사용")
        if let file = iterator.next() { enqueue(file) }
      }
    }
    return Result(entries: entries.sorted { $0.path < $1.path }, uploaded: uploaded, reused: reused)
  }
}

// Multiple app windows/processes must not publish competing backups of one library.
final class FileBackupLock {
  private let descriptor: Int32
  init(root: URL) throws {
    descriptor = Darwin.open(root.appendingPathComponent(".drive-backup.lock").path, O_CREAT | O_RDWR, S_IRUSR | S_IWUSR)
    guard descriptor >= 0 else { throw ArchiveError("백업 잠금 파일을 만들지 못했습니다.") }
    guard flock(descriptor, LOCK_EX | LOCK_NB) == 0 else {
      Darwin.close(descriptor)
      throw ArchiveError("다른 필름 아카이브 창에서 이미 백업 중입니다.")
    }
  }
  deinit { flock(descriptor, LOCK_UN); Darwin.close(descriptor) }
}

struct BackupRollLayout {
  struct Label { var rollID: String; var name: String }
  static func safeName(_ input: String) -> String {
    let value = input.components(separatedBy: CharacterSet.controlCharacters.union(CharacterSet(charactersIn: "/:"))).joined(separator: "-").trimmingCharacters(in: .whitespacesAndNewlines)
    return value.isEmpty || value == "." || value == ".." ? "이름 없음" : value
  }
  static func folderName(_ roll: Roll, among rolls: [Roll]) -> String {
    let raw = safeName(roll.title)
    let name = ["images", "backups", "_이전 버전", "_보조 파일"].contains(raw.lowercased()) ? raw + " (필름)" : raw
    if rolls.filter({ safeName($0.title).localizedCaseInsensitiveCompare(name) == .orderedSame }).count > 1 {
      return name + " (" + roll.id.prefix(8) + ")"
    }
    return name
  }
  static func labels(rolls: [Roll], frames: [Frame]) -> [String: Label] {
    let mapped = frames.filter { !$0.image.isEmpty }.sorted { $0.number < $1.number }
    var result: [String: Label] = [:], used: [String: Set<String>] = [:]
    for frame in mapped {
      let original = frame.originalPath.map { URL(fileURLWithPath: $0).lastPathComponent } ?? URL(fileURLWithPath: frame.image).lastPathComponent
      var name = safeName(original)
      if used[frame.rollID, default: []].contains(name.lowercased()) {
        let file = URL(fileURLWithPath: name)
        let ext = file.pathExtension.isEmpty ? "" : "." + file.pathExtension
        name = file.deletingPathExtension().lastPathComponent + " (프레임 \(frame.number)-\(frame.id.prefix(8)))" + ext
      }
      used[frame.rollID, default: []].insert(name.lowercased())
      result["images/" + frame.image] = Label(rollID: frame.rollID, name: name)
    }
    return result
  }
}
