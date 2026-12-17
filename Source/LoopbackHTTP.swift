import Foundation
import Network

/// Bounded loopback HTTP request reader and response writer for local callbacks and map pages.
@MainActor enum LoopbackHTTP {
  static let maxHeaderBytes = 16384

  static func readRequest(
    from connection: NWConnection,
    buffer: Data = Data(),
    onRequest: @escaping @MainActor (String) -> Void
  ) {
    connection.receive(minimumIncompleteLength: 1, maximumLength: 8192) { data, _, complete, error in
      Task { @MainActor in
        var accumulated = buffer
        if let data { accumulated.append(data) }
        guard accumulated.count <= maxHeaderBytes else {
          connection.cancel()
          return
        }
        let text = String(data: accumulated, encoding: .utf8) ?? ""
        guard text.contains("\r\n\r\n") else {
          if !complete, error == nil {
            readRequest(from: connection, buffer: accumulated, onRequest: onRequest)
          } else {
            connection.cancel()
          }
          return
        }
        onRequest(text)
      }
    }
  }

  static func sendResponse(
    _ connection: NWConnection,
    status: String,
    headers: [(String, String)] = [],
    body: Data = Data()
  ) {
    var lines = ["HTTP/1.1 \(status)"]
    for (name, value) in headers { lines.append("\(name): \(value)") }
    lines.append("Content-Length: \(body.count)")
    lines.append("Connection: close")
    let headerData = Data((lines.joined(separator: "\r\n") + "\r\n\r\n").utf8)
    connection.send(
      content: headerData + body,
      completion: .contentProcessed { _ in connection.cancel() })
  }
}
