import Flutter
import WebKit

/// Per-view page callbacks and user scripts. WKFrameInfo supplies the sender's origin.
final class ElementDocumentBridge: NSObject, WKScriptMessageHandlerWithReply {
  private weak var surface: WKWebView?
  private let userContent: WKUserContentController
  private let transport: FlutterMethodChannel
  private let messageEndpoint = "elementWebMailbox"
  private let apiDefinition = WKUserScript(
    source: """
      Object.defineProperty(window, 'elementWeb', {
        value: Object.freeze({invoke(label, ...parameters) {
          return window.webkit.messageHandlers.elementWebMailbox.postMessage({name: label, args: parameters});
        }}), configurable: false
      });
      """, injectionTime: .atDocumentStart, forMainFrameOnly: true)
  private var injections: [(name: String, script: WKUserScript)] = []
  private var approvedOrigins: [String: Set<String>] = [:]
  private var hasRouteGuard = false
  private var sessionEpoch = 0

  init(surface: WKWebView, transport: FlutterMethodChannel) {
    self.surface = surface
    self.userContent = surface.configuration.userContentController
    self.transport = transport
    super.init()
    userContent.addUserScript(apiDefinition)
    userContent.addScriptMessageHandler(self, contentWorld: .page, name: messageEndpoint)
  }

  func disconnect() {
    clearBindings()
    userContent.removeScriptMessageHandler(forName: messageEndpoint, contentWorld: .page)
  }

  private func replaceInjections(_ updatedScripts: [(name: String, script: WKUserScript)]) {
    // WebKit supports removing scripts only as a group. Preserve other owners' scripts.
    let registeredIDs = Set(injections.map { ObjectIdentifier($0.script) })
    let preserved = userContent.userScripts.filter { !registeredIDs.contains(ObjectIdentifier($0)) }
    userContent.removeAllUserScripts()
    preserved.forEach(userContent.addUserScript)
    injections = updatedScripts
    updatedScripts.forEach { userContent.addUserScript($0.script) }
  }

  private func clearBindings() {
    sessionEpoch += 1
    hasRouteGuard = false
    approvedOrigins.removeAll()
    if !injections.isEmpty { replaceInjections([]) }
  }

  func dispatch(_ command: FlutterMethodCall, result reply: @escaping FlutterResult) -> Bool {
    let fields = command.arguments as? [String: Any]
    switch command.method {
    case "document.reset":
      clearBindings()
    case "document.gate":
      hasRouteGuard = command.arguments as? Bool == true
    case "document.bind":
      guard let bindingName = fields?["name"] as? String, !bindingName.isEmpty,
        let allowedSites = fields?["origins"] as? [String], !allowedSites.isEmpty
      else {
        reply(
          FlutterError(
            code: "invalid_handler", message: "Expected a name and explicit origins.", details: nil))
        return true
      }
      approvedOrigins[bindingName] = Set(allowedSites)
    case "document.unbind":
      if let bindingName = command.arguments as? String { approvedOrigins.removeValue(forKey: bindingName) }
    case "document.install":
      guard let bindingName = fields?["name"] as? String, !bindingName.isEmpty,
        let programText = fields?["source"] as? String
      else {
        reply(FlutterError(code: "invalid_script", message: "Expected a named user script.", details: nil))
        return true
      }
      let injectionTime: WKUserScriptInjectionTime =
        fields?["start"] as? Bool == true ? .atDocumentStart : .atDocumentEnd
      let injectedScript = WKUserScript(
        source: programText, injectionTime: injectionTime,
        forMainFrameOnly: fields?["mainFrameOnly"] as? Bool ?? true)
      var updatedScripts = injections
      if let slot = updatedScripts.firstIndex(where: { $0.name == bindingName }) {
        updatedScripts[slot] = (bindingName, injectedScript)
      } else {
        updatedScripts.append((bindingName, injectedScript))
      }
      replaceInjections(updatedScripts)
    case "document.uninstall":
      if let bindingName = command.arguments as? String {
        replaceInjections(injections.filter { $0.name != bindingName })
      }
    default:
      return false
    }
    reply(nil)
    return true
  }

  private func serializeOrigin(_ senderOrigin: WKSecurityOrigin) -> String? {
    let protocolName = senderOrigin.protocol.lowercased()
    guard ["https", "http"].contains(protocolName), !senderOrigin.host.isEmpty else { return nil }
    let unwrappedHost = senderOrigin.host.lowercased()
    let hostname =
      unwrappedHost.contains(":") && !unwrappedHost.hasPrefix("[") ? "[\(unwrappedHost)]" : unwrappedHost
    let servicePort = senderOrigin.port
    let implicitPort = protocolName == "https" ? 443 : 80
    return "\(protocolName)://\(hostname)"
      + (servicePort == 0 || servicePort == implicitPort ? "" : ":\(servicePort)")
  }

  func userContentController(
    _ contentDispatcher: WKUserContentController, didReceive incomingMessage: WKScriptMessage,
    replyHandler respondToScript: @escaping (Any?, String?) -> Void
  ) {
    guard incomingMessage.webView === surface, incomingMessage.frameInfo.isMainFrame else {
      respondToScript(nil, "Handler requires the main frame of its WebView.")
      return
    }
    guard let envelope = incomingMessage.body as? [String: Any],
      let bindingName = envelope["name"] as? String,
      let payloadValues = envelope["args"] as? [Any], JSONSerialization.isValidJSONObject(payloadValues)
    else {
      respondToScript(nil, "Expected a handler name and JSON argument list.")
      return
    }
    guard let senderOrigin = serializeOrigin(incomingMessage.frameInfo.securityOrigin),
      approvedOrigins[bindingName]?.contains(senderOrigin) == true
    else {
      respondToScript(nil, "Handler unavailable for this origin.")
      return
    }
    let initialEpoch = sessionEpoch
    transport.invokeMethod(
      "document.call", arguments: ["name": bindingName, "origin": senderOrigin, "args": payloadValues]
    ) {
      [weak self] returnedValue in
      guard let self, self.sessionEpoch == initialEpoch,
        self.approvedOrigins[bindingName]?.contains(senderOrigin) == true
      else {
        respondToScript(nil, "Handler has been removed.")
        return
      }
      if let failure = returnedValue as? FlutterError {
        respondToScript(nil, failure.message ?? failure.code)
      } else if let returnedValue, !JSONSerialization.isValidJSONObject([returnedValue]) {
        respondToScript(nil, "Handler result must be JSON-compatible.")
      } else {
        respondToScript(returnedValue ?? NSNull(), nil)
      }
    }
  }

  func requestDecision(
    _ navigationIntent: WKNavigationAction,
    completion resolveRoute: @escaping (WKNavigationActionPolicy) -> Void
  ) {
    guard hasRouteGuard else {
      resolveRoute(.allow)
      return
    }
    guard let destination = navigationIntent.request.url else {
      resolveRoute(.cancel)
      return
    }
    let initialEpoch = sessionEpoch
    // A delegate that takes no decision must not stall WebKit indefinitely.
    var deferred: ((WKNavigationActionPolicy) -> Void)? = resolveRoute
    let deadline = DispatchWorkItem {
      deferred?(.cancel)
      deferred = nil
    }
    DispatchQueue.main.asyncAfter(deadline: .now() + 5, execute: deadline)
    let requestDetails: [String: Any] = [
      "url": destination.absoluteString, "method": navigationIntent.request.httpMethod ?? "GET",
      "mainFrame": navigationIntent.targetFrame?.isMainFrame ?? false,
      "newWindow": navigationIntent.targetFrame == nil, "type": navigationIntent.navigationType.rawValue,
    ]
    transport.invokeMethod("document.navigate", arguments: requestDetails) { [weak self] reply in
      deadline.cancel()
      let accepted = self?.sessionEpoch == initialEpoch && (reply as? Bool) == true
      deferred?(accepted ? .allow : .cancel)
      deferred = nil
    }
  }

  func monitor(_ navigationResponse: WKNavigationResponse) {
    guard let http = navigationResponse.response as? HTTPURLResponse, http.statusCode >= 400,
      let destination = http.url
    else { return }
    transport.invokeMethod(
      "document.httpFailure",
      arguments: [
        "url": destination.absoluteString, "status": http.statusCode,
        "mainFrame": navigationResponse.isForMainFrame,
      ])
  }

  func notifyPhase(_ eventType: String, url destination: URL?, error failure: String? = nil) {
    transport.invokeMethod(
      "document.phase",
      arguments: [
        "kind": eventType, "url": destination?.absoluteString as Any? ?? NSNull(),
        "error": failure as Any? ?? NSNull(),
      ])
  }
}
