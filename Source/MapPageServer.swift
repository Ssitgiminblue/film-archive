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
    let task = Task { @MainActor in
      try await withCheckedThrowingContinuation {
        (continuation: CheckedContinuation<Void, Error>) in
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
              } else if Self.failed(state) {
                if waiting {
                  waiting = false
                  continuation.resume(
                    throwing: ArchiveError(
                      "지도 표시용 로컬 포트 39871을 사용할 수 없습니다. 다른 앱이 이 포트를 사용 중인지 확인하세요."))
                }
              }
            }
          }
          server.newConnectionHandler = { [weak self] connection in
            connection.start(queue: .main)
            Task { @MainActor in self?.receive(connection, data: Data()) }
          }
          server.start(queue: .main)
        } catch { continuation.resume(throwing: error) }
      }
    }
    starting = task
    do { try await task.value } catch {
      listener?.cancel()
      listener = nil
      starting = nil
      throw error
    }
  }
  private static func failed(_ state: NWListener.State) -> Bool {
    switch state {
    case .failed, .waiting: return true
    default: return false
    }
  }
  private func receive(_ connection: NWConnection, data: Data) {
    connection.receive(minimumIncompleteLength: 1, maximumLength: 8192) {
      [weak self] incoming, _, complete, error in
      Task { @MainActor in
        guard let self else {
          connection.cancel()
          return
        }
        var buffer = data
        if let incoming { buffer.append(incoming) }
        guard buffer.count <= 16384 else {
          connection.cancel()
          return
        }
        let text = String(data: buffer, encoding: .utf8) ?? ""
        guard text.contains("\r\n\r\n") else {
          if !complete && error == nil {
            self.receive(connection, data: buffer)
          } else {
            connection.cancel()
          }
          return
        }
        let request = (text.components(separatedBy: "\r\n").first ?? "").split(separator: " ")
        let body = request.count == 3 && request[0] == "GET" ? self.pages[String(request[1])] : nil
        let payload = body ?? Data("Not found".utf8)
        let headers =
          "HTTP/1.1 \(body == nil ? "404 Not Found" : "200 OK")\r\nContent-Type: text/html; charset=utf-8\r\nCache-Control: no-store\r\nReferrer-Policy: strict-origin-when-cross-origin\r\nX-Content-Type-Options: nosniff\r\nContent-Length: \(payload.count)\r\nConnection: close\r\n\r\n"
        connection.send(
          content: Data(headers.utf8) + payload,
          completion: .contentProcessed { _ in connection.cancel() })
      }
    }
  }
}
