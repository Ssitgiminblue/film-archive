import Foundation
import WebKit

@MainActor struct MapSmokeTest {
  private final class Probe {
    var completion: ((Result<MapPoint, Error>) -> Void)?
    func finish(_ result: Result<MapPoint, Error>) {
      let c = completion
      completion = nil
      c?(result)
    }
  }
  static func run() async throws {
    let probe = Probe()
    let testHTML = """
      <!doctype html><meta charset="utf-8"><script>
      window.webkit.messageHandlers.mapBridge.postMessage({lat:999,lng:126});
      window.webkit.messageHandlers.mapBridge.postMessage({lat:37.5665,lng:126.978});
      </script>
      """
    let url = try await MapPageServer.shared.page(testHTML)
    defer { MapPageServer.shared.remove(url) }
    let (data, response) = try await URLSession.shared.data(from: url)
    try SelfTest.check(
      (response as? HTTPURLResponse)?.statusCode == 200
        && String(data: data, encoding: .utf8) == testHTML, "map loopback page response")
    let (_, missing) = try await URLSession.shared.data(
      from: URL(string: "http://127.0.0.1:\(MapPageServer.port)/unknown")!)
    try SelfTest.check(
      (missing as? HTTPURLResponse)?.statusCode == 404, "map server unknown route denied")
    let parent = GoogleMap(
      apiKey: "offline-test", point: nil, onSelect: { probe.finish(.success($0)) },
      onError: { probe.finish(.failure(ArchiveError($0))) })
    let coordinator = parent.makeCoordinator()
    coordinator.page = url
    let configuration = WKWebViewConfiguration()
    configuration.websiteDataStore = .nonPersistent()
    configuration.userContentController.add(coordinator, name: "mapBridge")
    let web = WKWebView(frame: .zero, configuration: configuration)
    web.navigationDelegate = coordinator
    defer {
      web.stopLoading()
      web.navigationDelegate = nil
      configuration.userContentController.removeScriptMessageHandler(forName: "mapBridge")
    }
    let timeout = Task {
      try? await Task.sleep(nanoseconds: 15_000_000_000)
      if !Task.isCancelled { probe.finish(.failure(ArchiveError("map bridge test timed out"))) }
    }
    defer { timeout.cancel() }
    let selected: MapPoint = try await withCheckedThrowingContinuation { continuation in
      probe.completion = { continuation.resume(with: $0) }
      web.load(URLRequest(url: url))
    }
    try SelfTest.check(selected == MapPoint(37.5665, 126.978), "WKWebView coordinate bridge")
    print(
      "Map loopback HTTP, unknown-route rejection, WKWebView coordinate bridge and invalid coordinate rejection: PASS"
    )
  }
}
