import Flutter
import WebKit

/// One registry per Flutter engine. WebKit creates the popup synchronously;
/// Flutter adopts that exact view when it builds the corresponding tab.
@MainActor
final class ElementPopupRegistry {
  final class DeferredPopup: NSObject, WKNavigationDelegate, WKUIDelegate {
    let surface: WKWebView
    fileprivate weak var parentSurface: WKWebView?
    private var queuedPolicies: [(WKNavigationAction, (WKNavigationActionPolicy) -> Void)] = []
    private var alreadyDismissed = false

    fileprivate init(webConfiguration: WKWebViewConfiguration, parentSurface: WKWebView) {
      // The WebKit-provided configuration retains the opener relationship and
      // website data store. Script handlers are private to each Flutter view.
      webConfiguration.userContentController = WKUserContentController()
      self.surface = WKWebView(frame: .zero, configuration: webConfiguration)
      self.parentSurface = parentSurface
      super.init()
      surface.navigationDelegate = self
      surface.uiDelegate = self
    }

    func webView(
      _ surface: WKWebView, decidePolicyFor newWindowAction: WKNavigationAction,
      decisionHandler decideRoute: @escaping (WKNavigationActionPolicy) -> Void
    ) {
      queuedPolicies.append((newWindowAction, decideRoute))
    }

    func webViewDidClose(_ surface: WKWebView) {
      alreadyDismissed = true
    }

    func transfer(using adopter: WKNavigationDelegate & WKUIDelegate) {
      surface.navigationDelegate = adopter
      surface.uiDelegate = adopter
      let deferredPolicies = queuedPolicies
      queuedPolicies.removeAll()
      if alreadyDismissed {
        for (_, resolve) in deferredPolicies { resolve(.cancel) }
        adopter.webViewDidClose?(surface)
        return
      }
      for (navigationIntent, resolve) in deferredPolicies {
        if adopter.webView?(surface, decidePolicyFor: navigationIntent, decisionHandler: { resolve($0) })
          == nil
        {
          resolve(.allow)
        }
      }
    }

    func abandon() {
      let deferredPolicies = queuedPolicies
      queuedPolicies.removeAll()
      for (_, resolve) in deferredPolicies { resolve(.cancel) }
      surface.stopLoading()
    }
  }

  private var deferred: [Int: DeferredPopup] = [:]
  private var serial = 0

  func beginPopup(
    webConfiguration: WKWebViewConfiguration, parentSurface: WKWebView,
    transport: FlutterMethodChannel
  ) -> WKWebView {
    serial += 1
    let ticket = serial
    let popupEntry = DeferredPopup(webConfiguration: webConfiguration, parentSurface: parentSurface)
    deferred[ticket] = popupEntry
    transport.invokeMethod("windows.present", arguments: ticket) { [weak self] navigationResponse in
      if (navigationResponse as? Bool) != true { self?.expire(ticket) }
    }
    DispatchQueue.main.asyncAfter(deadline: .now() + 15) { [weak self] in
      self?.expire(ticket)
    }
    return popupEntry.surface
  }

  func claim(_ ticket: Int) -> DeferredPopup? { deferred.removeValue(forKey: ticket) }

  func closePopups(of parentSurface: WKWebView) {
    for ticket in deferred.compactMap({ $0.value.parentSurface === parentSurface ? $0.key : nil }) {
      expire(ticket)
    }
  }

  private func expire(_ ticket: Int) {
    deferred.removeValue(forKey: ticket)?.abandon()
  }
}
