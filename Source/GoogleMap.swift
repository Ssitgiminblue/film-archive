import SwiftUI
import WebKit

struct MapPoint: Equatable {
  let latitude: Double
  let longitude: Double
  init?(_ latitude: Double?, _ longitude: Double?) {
    guard let latitude, let longitude, latitude.isFinite, longitude.isFinite,
      (-90...90).contains(latitude), (-180...180).contains(longitude)
    else { return nil }
    self.latitude = latitude
    self.longitude = longitude
  }
  var json: String { "{\"lat\":\(latitude),\"lng\":\(longitude)}" }
}

struct GoogleMap: NSViewRepresentable {
  let apiKey: String
  let point: MapPoint?
  let onSelect: (MapPoint) -> Void
  let onError: (String) -> Void
  func makeCoordinator() -> Coordinator { Coordinator(self) }
  func makeNSView(context: Context) -> WKWebView {
    let configuration = WKWebViewConfiguration()
    configuration.websiteDataStore = .nonPersistent()
    configuration.userContentController.add(context.coordinator, name: "mapBridge")
    let web = WKWebView(frame: .zero, configuration: configuration)
    web.navigationDelegate = context.coordinator
    context.coordinator.load(web, apiKey: apiKey, point: point)
    return web
  }
  func updateNSView(_ web: WKWebView, context: Context) {
    context.coordinator.parent = self
    if context.coordinator.apiKey != apiKey {
      context.coordinator.load(web, apiKey: apiKey, point: point)
    } else if context.coordinator.lastPoint != point {
      context.coordinator.lastPoint = point
      web.evaluateJavaScript(
        "window.setNativePoint && window.setNativePoint(\(point?.json ?? "null"))")
    }
  }
  static func dismantleNSView(_ web: WKWebView, coordinator: Coordinator) {
    coordinator.task?.cancel()
    MapPageServer.shared.remove(coordinator.page)
    web.stopLoading()
    web.configuration.userContentController.removeScriptMessageHandler(forName: "mapBridge")
    web.navigationDelegate = nil
  }
  @MainActor final class Coordinator: NSObject, WKScriptMessageHandler, WKNavigationDelegate {
    var parent: GoogleMap
    var page: URL?
    var apiKey = ""
    var lastPoint: MapPoint?
    var task: Task<Void, Never>?
    init(_ parent: GoogleMap) { self.parent = parent }
    func load(_ web: WKWebView, apiKey: String, point: MapPoint?) {
      task?.cancel()
      MapPageServer.shared.remove(page)
      page = nil
      self.apiKey = apiKey
      lastPoint = point
      task = Task { [weak self, weak web] in
        guard let self, let web else { return }
        do {
          let url = try await MapPageServer.shared.page(Self.html(key: apiKey, point: point))
          guard !Task.isCancelled else {
            MapPageServer.shared.remove(url)
            return
          }
          self.page = url
          web.load(URLRequest(url: url))
        } catch { self.parent.onError(error.localizedDescription) }
      }
    }
    func userContentController(
      _ userContentController: WKUserContentController, didReceive message: WKScriptMessage
    ) {
      guard message.frameInfo.isMainFrame, let url = message.frameInfo.request.url,
        url.host == "127.0.0.1", url.port == Int(MapPageServer.port), url.path == page?.path,
        let body = message.body as? [String: Any]
      else { return }
      if let lat = body["lat"] as? Double, let lon = body["lng"] as? Double,
        let p = MapPoint(lat, lon)
      {
        lastPoint = p
        parent.onSelect(p)
      } else if let error = body["error"] as? String {
        parent.onError(String(error.prefix(300)))
      }
    }
    func webView(
      _ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
      decisionHandler: @escaping (WKNavigationActionPolicy) -> Void
    ) {
      if navigationAction.targetFrame?.isMainFrame == true, navigationAction.request.url != page {
        if navigationAction.navigationType == .linkActivated,
          let url = navigationAction.request.url, url.scheme == "https"
        {
          NSWorkspace.shared.open(url)
        }
        decisionHandler(.cancel)
      } else {
        decisionHandler(.allow)
      }
    }
    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
      webView.evaluateJavaScript(
        "window.setNativePoint && window.setNativePoint(\(lastPoint?.json ?? "null"))")
    }
    func webView(
      _ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!,
      withError error: Error
    ) { parent.onError("지도를 불러오지 못했습니다. 인터넷 연결과 API 키 설정을 확인하세요.") }
    static func html(key: String, point: MapPoint?) -> String {
      // Encode values as JSON, never splice user text into executable HTML.
      let encodedKey = String(data: try! JSONEncoder().encode(key), encoding: .utf8)!
        .replacingOccurrences(of: "<", with: "\\u003c")
      return """
        <!doctype html><html lang="ko"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><style>
        html,body{margin:0;height:100%;font:13px -apple-system,sans-serif}#map{height:100%}#search{position:absolute;top:10px;left:10px;right:55px;display:flex;gap:5px;background:white;padding:7px;border-radius:8px;box-shadow:0 1px 5px #888}input{min-width:0;flex:1;border:0;font:inherit;padding:5px}button{border:0;background:#eee;border-radius:5px;padding:5px 10px}#status{position:absolute;bottom:30px;left:10px;background:white;border-radius:5px;padding:6px;max-width:85%}
        </style></head><body><div id="map"></div><form id="search"><input id="query" aria-label="장소 검색" placeholder="장소 또는 주소 검색"><button>검색</button></form><div id="status">지도에서 촬영 위치를 클릭하세요.</div><script>
        const bridge=body=>window.webkit.messageHandlers.mapBridge.postMessage(body);
        const status=text=>document.getElementById('status').textContent=text;
        let map,marker,geocoder,nativePoint=\(point?.json ?? "null");
        window.gm_authFailure=()=>{status('Google 지도 인증 실패. API 키·결제·웹사이트 제한을 확인하세요.');bridge({error:'Google 지도 인증 실패. API 키·결제·웹사이트 제한을 확인하세요.'})};
        window.setNativePoint=p=>{nativePoint=p;if(!map)return;if(p){marker.position=p;marker.map=map;map.panTo(p)}else{marker.map=null}};
        window.initMap=async()=>{try{
         const {Map}=await google.maps.importLibrary('maps');const {AdvancedMarkerElement}=await google.maps.importLibrary('marker');const {Geocoder}=await google.maps.importLibrary('geocoding');
         map=new Map(document.getElementById('map'),{center:nativePoint||{lat:0,lng:0},zoom:nativePoint?14:2,mapId:'DEMO_MAP_ID',streetViewControl:false,fullscreenControl:false,mapTypeControl:false,gestureHandling:'cooperative'});
         marker=new AdvancedMarkerElement({map:nativePoint?map:null,position:nativePoint||{lat:0,lng:0},gmpDraggable:true,title:'촬영 위치'});geocoder=new Geocoder();
         const select=p=>{nativePoint=p;marker.position=p;marker.map=map;status('촬영 위치가 선택되었습니다. 앱에서 촬영 기록을 저장하세요.');bridge(p)};
         map.addListener('click',event=>{if(event.latLng)select(event.latLng.toJSON())});marker.addListener('dragend',()=>{const p=marker.position;select({lat:Number(typeof p.lat==='function'?p.lat():p.lat),lng:Number(typeof p.lng==='function'?p.lng():p.lng)})});
         document.getElementById('search').onsubmit=async event=>{event.preventDefault();const address=document.getElementById('query').value.trim();if(!address)return;status('장소를 찾는 중…');try{const result=await geocoder.geocode({address});if(!result.results.length){status('검색 결과가 없습니다.');return}const first=result.results[0];map.fitBounds(first.geometry.viewport);select(first.geometry.location.toJSON());status(first.formatted_address+' · 촬영 기록을 저장하세요.')}catch(error){status('검색 실패. Geocoding API 설정과 검색어를 확인하세요.')}};
        }catch(error){status('지도를 시작하지 못했습니다.');bridge({error:'지도 초기화 실패. API 설정을 확인하세요.'})}};
        const script=document.createElement('script');script.src='https://maps.googleapis.com/maps/api/js?key='+encodeURIComponent(\(encodedKey))+'&callback=initMap&loading=async&v=quarterly&language=ko&region=KR';script.async=true;script.onerror=()=>{status('지도 연결 실패. 인터넷 연결을 확인하세요.');bridge({error:'Google 지도 서버에 연결하지 못했습니다.'})};document.head.appendChild(script);
        </script></body></html>
        """
    }
  }
}
