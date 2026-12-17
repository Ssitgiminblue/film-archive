import Foundation
import Network

/// Real loopback HTTP origin keeps website-restricted Maps keys usable in WKWebView.
/// Only registered, unpredictable page paths are served; no filesystem access.
@MainActor final class MapPageServer {
  static let shared = MapPageServer()
  static let port: UInt16 = 39871
  private var pages: [String: Data] = [:]
  private var listener: NWListener?
  private var starting: Task<Void, Error>?

  func page(_ html: String) async throws -> URL {
    try await start()
    let path = "/map/\(UUID().uuidString)"
    pages[path] = Data(html.utf8)
    return URL(string: "http://127.0.0.1:\(Self.port)\(path)")!
  }

  func remove(_ url: URL?) { if let url { pages[url.path] = nil } }

  private func start() async throws {
    if let starting { return try await starting.value }
    let task = Task { @MainActor [weak self] in
      guard let self else { return }
      try await self.startListener()
    }
    starting = task
    do {
      try await task.value
    } catch {
      listener?.cancel()
      listener = nil
      starting = nil
      throw error
    }
  }

  private func startListener() async throws {
    try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
      do {
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(
          host: "127.0.0.1", port: NWEndpoint.Port(rawValue: Self.port)!)
        let server = try NWListener(using: parameters)
        self.listener = server
        var waiting = true
        server.stateUpdateHandler = { state in
          Task { @MainActor in
            if case .ready = state, waiting {
              waiting = false
              continuation.resume()
            } else if Self.failed(state), waiting {
              waiting = false
              continuation.resume(
                throwing: ArchiveError(
                  "지도 표시용 로컬 포트 39871을 사용할 수 없습니다. 다른 앱이 이 포트를 사용 중인지 확인하세요."))
            }
          }
        }
        server.newConnectionHandler = { [weak self] connection in
          connection.start(queue: .main)
          Task { @MainActor in self?.handleConnection(connection) }
        }
        server.start(queue: .main)
      } catch {
        continuation.resume(throwing: error)
      }
    }
  }

  private static func failed(_ state: NWListener.State) -> Bool {
    switch state {
    case .failed, .waiting: return true
    default: return false
    }
  }

  private func handleConnection(_ connection: NWConnection) {
    LoopbackHTTP.readRequest(from: connection) { [weak self] text in
      guard let self else {
        connection.cancel()
        return
      }
      let request = (text.components(separatedBy: "\r\n").first ?? "").split(separator: " ")
      let body = request.count == 3 && request[0] == "GET" ? self.pages[String(request[1])] : nil
      let payload = body ?? Data("Not found".utf8)
      LoopbackHTTP.sendResponse(
        connection,
        status: body == nil ? "404 Not Found" : "200 OK",
        headers: [
          ("Content-Type", "text/html; charset=utf-8"),
          ("Cache-Control", "no-store"),
          ("Referrer-Policy", "strict-origin-when-cross-origin"),
          ("X-Content-Type-Options", "nosniff"),
        ],
        body: payload)
    }
  }
}
