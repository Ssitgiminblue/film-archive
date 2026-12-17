import AppKit
import CryptoKit
import Foundation
import Network

struct OAuthCredentials: Codable {
  var clientID: String
  var clientSecret: String
  var refreshToken: String
}

struct Keychain {
  static let service = "local.filmarchive.drive"
  private static let store = KeychainStore(service: service, account: "oauth")

  static func load() -> OAuthCredentials? {
    guard let data = store.loadData() else { return nil }
    return try? JSONDecoder().decode(OAuthCredentials.self, from: data)
  }

  static func save(_ value: OAuthCredentials) throws {
    let data = try JSONEncoder().encode(value)
    try store.saveData(data, saveError: "키체인 저장 실패", updateError: "키체인 갱신 실패")
  }

  static func delete() {
    store.deleteIgnoringError()
  }
}

@MainActor final class Drive: ObservableObject {
  @Published var message = "Google Drive 연결 전"
  @Published var busy = false
  @Published var connected = !(Keychain.load()?.refreshToken.isEmpty ?? true)
  var listener: NWListener?
  var oauthCompletion: ((Result<String, Error>) -> Void)?
  var timeout: Task<Void, Never>?

  func loadClient(_ url: URL) throws {
    let obj = try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any]
    guard let installed = obj?["installed"] as? [String: Any],
      let id = installed["client_id"] as? String,
      let secret = installed["client_secret"] as? String,
      id.hasSuffix(".apps.googleusercontent.com")
    else { throw ArchiveError("Google Cloud에서 받은 '데스크톱 앱' OAuth JSON 파일을 선택하세요.") }
    try Keychain.save(OAuthCredentials(clientID: id, clientSecret: secret, refreshToken: ""))
    connected = false
    message = "OAuth 설정을 저장했습니다. Google 연결을 누르세요."
  }

  func disconnect() {
    finish(.failure(ArchiveError("연결 취소")))
    Keychain.delete()
    connected = false
    message = "이 Mac의 연결 정보를 삭제했습니다. Google 계정에서 권한을 철회할 수도 있습니다."
  }

  func finish(_ result: Result<String, Error>) {
    listener?.cancel()
    listener = nil
    timeout?.cancel()
    timeout = nil
    let callback = oauthCompletion
    oauthCompletion = nil
    callback?(result)
  }

  func connect() async {
    guard !busy else { return }
    busy = true
    defer { busy = false }
    do {
      guard var cred = Keychain.load() else { throw ArchiveError("먼저 OAuth 클라이언트 JSON을 불러오세요.") }
      let verifier = UUID().uuidString + UUID().uuidString
      let challenge = Data(SHA256.hash(data: Data(verifier.utf8))).base64EncodedString()
        .replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_")
        .replacingOccurrences(of: "=", with: "")
      let state = UUID().uuidString
      let parameters = NWParameters.tcp
      parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
      let server = try NWListener(using: parameters)
      listener = server
      var redirect = ""
      let code: String = try await withCheckedThrowingContinuation { continuation in
        oauthCompletion = { continuation.resume(with: $0) }
        server.stateUpdateHandler = { [weak self] status in
          Task { @MainActor in
            guard let self else { return }
            if case .ready = status, let port = server.port {
              redirect = "http://127.0.0.1:\(port.rawValue)/oauth2callback"
              var url = URLComponents(string: "https://accounts.google.com/o/oauth2/v2/auth")!
              url.queryItems = [
                "client_id": cred.clientID, "redirect_uri": redirect, "response_type": "code",
                "scope": "https://www.googleapis.com/auth/drive.file", "access_type": "offline",
                "prompt": "consent", "state": state, "code_challenge": challenge,
                "code_challenge_method": "S256",
              ].map { URLQueryItem(name: $0.key, value: $0.value) }
              NSWorkspace.shared.open(url.url!)
              self.message = "브라우저에서 Google 로그인을 완료하세요. (3분 후 만료)"
            } else if case .failed(let e) = status {
              self.finish(.failure(e))
            }
          }
        }
        server.newConnectionHandler = { [weak self] connection in
          connection.start(queue: .main)
          Task { @MainActor in self?.handleCallback(connection, state: state) }
        }
        server.start(queue: .main)
        timeout = Task {
          try? await Task.sleep(nanoseconds: 180_000_000_000)
          if !Task.isCancelled {
            self.finish(.failure(ArchiveError("로그인 시간이 만료되었습니다. 다시 연결하세요.")))
          }
        }
      }
      let token = try await OAuthTokenClient.request(
        fields: [
          "client_id": cred.clientID, "client_secret": cred.clientSecret, "code": code,
          "code_verifier": verifier, "redirect_uri": redirect, "grant_type": "authorization_code",
        ],
        failureMessage: "Google 토큰 요청 실패. OAuth 설정과 계정 권한을 확인하거나 다시 연결하세요.")
      guard let refresh = token["refresh_token"] as? String else {
        throw ArchiveError("갱신 토큰을 받지 못했습니다. Google 권한을 철회한 후 다시 연결하세요.")
      }
      cred.refreshToken = refresh
      try Keychain.save(cred)
      connected = true
      message = "Google Drive 연결 완료 · 자동 백업은 아래에서 켤 수 있습니다."
    } catch {
      message = "연결 실패: \(error.localizedDescription)"
      listener?.cancel()
      listener = nil
    }
  }

  private func handleCallback(_ connection: NWConnection, state: String) {
    LoopbackHTTP.readRequest(from: connection) { [weak self] text in
      guard let self else {
        connection.cancel()
        return
      }
      let pieces = (text.components(separatedBy: "\r\n").first ?? "").split(separator: " ")
      let parts = pieces.count > 1 ? URLComponents(string: "http://127.0.0.1" + pieces[1]) : nil
      let items = parts?.queryItems ?? []
      guard pieces.first == "GET", parts?.path == "/oauth2callback",
        items.first(where: { $0.name == "state" })?.value == state
      else {
        LoopbackHTTP.sendResponse(connection, status: "400 Bad Request")
        return
      }
      let body = Data(
        "<html><meta charset='utf-8'><p>필름 아카이브로 돌아가 연결 결과를 확인하세요. 이 창은 닫아도 됩니다.</p></html>"
          .utf8)
      LoopbackHTTP.sendResponse(
        connection, status: "200 OK",
        headers: [("Content-Type", "text/html; charset=utf-8")], body: body)
      if let code = items.first(where: { $0.name == "code" })?.value {
        self.finish(.success(code))
      } else {
        self.finish(.failure(ArchiveError("Google 로그인이 취소되었거나 거절되었습니다.")))
      }
    }
  }
}
