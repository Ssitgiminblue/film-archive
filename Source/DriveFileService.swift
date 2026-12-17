import Foundation
import UniformTypeIdentifiers

actor DriveFileService: BackupFileRemote {
  private let credentials: OAuthCredentials
  private let session: URLSession
  private var accessToken = ""
  private var expires = Date.distantPast
  static let fields = "id,name,size,md5Checksum,appProperties,parents,mimeType"

  init(credentials: OAuthCredentials, session: URLSession = .shared) {
    self.credentials = credentials
    self.session = session
  }

  private func token() async throws -> String {
    if !accessToken.isEmpty && expires > Date() { return accessToken }
    let object = try await OAuthTokenClient.request(
      fields: [
        "client_id": credentials.clientID,
        "client_secret": credentials.clientSecret,
        "refresh_token": credentials.refreshToken,
        "grant_type": "refresh_token",
      ],
      session: session,
      failureMessage: "Google 로그인이 만료됐습니다. 설정에서 다시 연결하세요.")
    guard let value = object["access_token"] as? String else {
      throw ArchiveError("Google 로그인이 만료됐습니다. 설정에서 다시 연결하세요.")
    }
    accessToken = value
    expires = Date().addingTimeInterval(max(30, (object["expires_in"] as? Double ?? 3600) - 120))
    return value
  }

  private func url(_ path: String, _ query: [String: String] = [:]) -> URL {
    var parts = URLComponents(string: "https://www.googleapis.com/drive/v3/" + path)!
    parts.queryItems = query.sorted(by: { $0.key < $1.key }).map {
      URLQueryItem(name: $0.key, value: $0.value)
    }
    return parts.url!
  }

  private func checked(_ body: Data, _ response: URLResponse) throws -> HTTPURLResponse {
    guard let http = response as? HTTPURLResponse else {
      throw ArchiveError("Drive 응답을 읽지 못했습니다.")
    }
    guard (200...299).contains(http.statusCode) else {
      let text = String(data: body, encoding: .utf8) ?? ""
      if text.contains("SERVICE_DISABLED") || text.contains("accessNotConfigured") {
        throw ArchiveError(
          "Google Drive API가 꺼져 있습니다. Google Cloud의 Film Archive 프로젝트에서 Google Drive API를 사용 설정하세요."
        )
      }
      if text.contains("storageQuotaExceeded") {
        throw ArchiveError("Google Drive 저장공간이 부족합니다.")
      }
      throw ArchiveError(
        "Drive 요청 실패 (HTTP \(http.statusCode)). 연결과 API 설정을 확인하세요. 완료된 파일은 다음 백업에서 재사용합니다.")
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
          if h.statusCode == 401 {
            accessToken = ""
            expires = .distantPast
            continue
          }
          if h.statusCode == 429 || h.statusCode >= 500 {
            last = ArchiveError("Drive가 일시적으로 응답하지 않습니다. 완료된 파일은 다음 백업에서 재사용합니다.")
          } else {
            _ = try checked(body, response)
            return body
          }
        }
      } catch let e as URLError {
        last = e
      }
      if attempt < 2 { try await Task.sleep(nanoseconds: UInt64(attempt + 1) * 1_000_000_000) }
    }
    throw last
  }

  private func jsonRequest(
    _ path: String,
    method: String = "GET",
    query: [String: String] = [:],
    object: [String: Any]? = nil
  ) async throws -> Data {
    var r = URLRequest(url: url(path, query))
    r.httpMethod = method
    if let object {
      r.setValue("application/json; charset=UTF-8", forHTTPHeaderField: "Content-Type")
      r.httpBody = try JSONSerialization.data(withJSONObject: object)
    }
    return try await request(r)
  }

  func list(_ query: String) async throws -> [DriveObject] {
    struct Page: Decodable {
      var files: [DriveObject]
      var nextPageToken: String?
      var incompleteSearch: Bool?
    }
    var all: [DriveObject] = [], page: String? = nil
    repeat {
      var parameters = [
        "q": "trashed = false and (\(query))",
        "pageSize": "1000",
        "fields": "nextPageToken,incompleteSearch,files(\(Self.fields))",
      ]
      if let page { parameters["pageToken"] = page }
      let result = try JSONDecoder().decode(
        Page.self, from: await jsonRequest("files", query: parameters))
      guard result.incompleteSearch != true else {
        throw ArchiveError("Drive 파일 목록이 완전하지 않아 백업을 중단했습니다. 다시 시도하세요.")
      }
      all += result.files
      page = result.nextPageToken
    } while page != nil
    return all
  }

  private func newID() async throws -> String {
    struct IDs: Decodable { var ids: [String] }
    let result = try JSONDecoder().decode(
      IDs.self,
      from: await jsonRequest(
        "files/generateIds", query: ["count": "1", "space": "drive", "type": "files"]))
    guard let id = result.ids.first else { throw ArchiveError("Drive 파일 ID를 받지 못했습니다.") }
    return id
  }

  private func get(_ id: String) async throws -> DriveObject {
    try JSONDecoder().decode(
      DriveObject.self, from: await jsonRequest("files/\(id)", query: ["fields": Self.fields]))
  }

  func folder(_ name: String, parent: String?, role: String, libraryID: String? = nil) async throws
    -> String
  {
    var query =
      "mimeType = 'application/vnd.google-apps.folder' and appProperties has { key='faRole' and value='\(role)' }"
    if let parent { query += " and '\(parent)' in parents" }
    if let libraryID {
      query += " and appProperties has { key='faLibrary' and value='\(libraryID)' }"
    }
    if let found = try await list(query).sorted(by: { $0.id < $1.id }).first {
      if found.name != name {
        _ = try await jsonRequest(
          "files/\(found.id)", method: "PATCH", query: ["fields": Self.fields],
          object: ["name": name])
      }
      return found.id
    }
    let id = try await newID()
    var props = ["faRole": role]
    if let libraryID { props["faLibrary"] = libraryID }
    var metadata: [String: Any] = [
      "id": id, "name": name, "mimeType": "application/vnd.google-apps.folder",
      "appProperties": props,
    ]
    if let parent { metadata["parents"] = [parent] }
    do {
      let data = try await jsonRequest(
        "files", method: "POST", query: ["fields": Self.fields], object: metadata)
      return try JSONDecoder().decode(DriveObject.self, from: data).id
    } catch {
      // Reusing a pre-generated ID makes a lost create response safe to recover.
      if let object = try? await get(id) { return object.id }
      throw error
    }
  }

  func trashEmptyFolder(_ id: String) async throws {
    guard try await list("'\(id)' in parents").isEmpty else { return }
    _ = try await jsonRequest(
      "files/\(id)", method: "PATCH", query: ["fields": "id"], object: ["trashed": true])
  }

  func place(_ object: DriveObject, name: String, parent: String, mimeType: String?) async throws
    -> DriveObject
  {
    let currentParents = object.parents ?? []
    var query = ["fields": Self.fields]
    var metadata: [String: Any] = [:]
    if object.name != name { metadata["name"] = name }
    if let mimeType, object.mimeType != mimeType { metadata["mimeType"] = mimeType }
    if !currentParents.contains(parent) { query["addParents"] = parent }
    let old = currentParents.filter { $0 != parent }
    if !old.isEmpty { query["removeParents"] = old.joined(separator: ",") }
    guard !metadata.isEmpty || query.count > 1 else { return object }
    return try JSONDecoder().decode(
      DriveObject.self,
      from: await jsonRequest("files/\(object.id)", method: "PATCH", query: query, object: metadata)
    )
  }

  func upload(_ file: URL, name: String, parent: String, digest: BackupDigest, path: String)
    async throws -> DriveObject
  {
    let id = try await newID()
    let mime =
      UTType(filenameExtension: URL(fileURLWithPath: name).pathExtension)?.preferredMIMEType
      ?? "application/octet-stream"
    var parts = URLComponents(string: "https://www.googleapis.com/upload/drive/v3/files")!
    parts.queryItems = [
      URLQueryItem(name: "uploadType", value: "resumable"),
      URLQueryItem(name: "fields", value: Self.fields),
    ]
    var start = URLRequest(url: parts.url!)
    start.httpMethod = "POST"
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
      guard let location = http.value(forHTTPHeaderField: "Location"),
        let target = URL(string: location),
        target.scheme == "https",
        ["www.googleapis.com", "content.googleapis.com"].contains(target.host ?? "")
      else { throw ArchiveError("올바른 Drive 업로드 주소를 받지 못했습니다.") }
      var put = URLRequest(url: target)
      put.httpMethod = "PUT"
      put.timeoutInterval = 600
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

  func download(fileID: String) async throws -> Data {
    var r = URLRequest(url: url("files/\(fileID)", ["alt": "media"]))
    r.timeoutInterval = 300
    return try await request(r)
  }

  func downloadFile(fileID: String, to destination: URL, expected: BackupDigest) async throws {
    let data = try await download(fileID: fileID)
    try FileManager.default.createDirectory(
      at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
    try data.write(to: destination, options: .atomic)
    let actual = try BackupDigest.read(destination)
    guard actual == expected else {
      try? FileManager.default.removeItem(at: destination)
      throw ArchiveError("복원 파일 무결성 검증 실패: \(destination.lastPathComponent)")
    }
  }
}
