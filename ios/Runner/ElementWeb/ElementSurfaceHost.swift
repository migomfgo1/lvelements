import Flutter
import UIKit
import WebKit

final class ElementSurfaceFactory: NSObject, FlutterPlatformViewFactory {
  static let identifier = "lv_elements/web_surface"
  private let popupRegistry: ElementPopupRegistry
  private let bus: FlutterBinaryMessenger

  @MainActor init(bus: FlutterBinaryMessenger) {
    popupRegistry = ElementPopupRegistry()
    self.bus = bus
    super.init()
  }

  func createArgsCodec() -> FlutterMessageCodec & NSObjectProtocol {
    FlutterStandardMessageCodec.sharedInstance()
  }

  func create(
    withFrame boundsRect: CGRect,
    viewIdentifier surfaceNumber: Int64,
    arguments fields: Any?
  ) -> FlutterPlatformView {
    ElementSurfaceHost(
      boundsRect: boundsRect, surfaceNumber: surfaceNumber, bus: bus, popupRegistry: popupRegistry,
      arguments: fields as? [String: Any] ?? [:])
  }
}

final class ElementSurfaceHost: NSObject, FlutterPlatformView, WKNavigationDelegate, WKUIDelegate {
  private final class InlinePage: NSObject {
    let markup: String
    let originURL: URL?
    var shownURL: URL { originURL ?? URL(string: "about:blank")! }

    init(markup: String, originURL: URL?) {
      self.markup = markup
      self.originURL = originURL
    }
  }

  private let surface: WKWebView
  private let transport: FlutterMethodChannel
  private let popupRegistry: ElementPopupRegistry
  private var waitingPopup: ElementPopupRegistry.DeferredPopup?
  private let acceptsPopups: Bool
  private let sandboxedContent: Bool
  private let followsSecureLinks: Bool
  private var permittedFile: URL?
  private let documentBridge: ElementDocumentBridge
  private let appearance: FlutterMethodChannel
  private let viewportCommands = ElementViewportCommands()
  private var changeTokens: [NSKeyValueObservation] = []
  private var activeTransition: WKNavigation?
  private var requestedLocation: URL?
  private var pendingMarkup: InlinePage?
  private var currentMarkup: InlinePage?
  private let inlineHistory = NSMapTable<WKBackForwardListItem, InlinePage>.weakToStrongObjects()
  private var rejectedMarkup: InlinePage?
  private var rejectedLocation: URL?
  private var failureText: String?
  private var mayRestorePrevious = false

  init(
    boundsRect: CGRect, surfaceNumber: Int64, bus: FlutterBinaryMessenger,
    popupRegistry: ElementPopupRegistry,
    arguments parameters: [String: Any]
  ) {
    appearance = FlutterMethodChannel(name: "lv_elements/appearance", binaryMessenger: bus)
    self.popupRegistry = popupRegistry
    acceptsPopups = parameters["supportsWindows"] as? Bool ?? false
    let preferences = parameters["settings"] as? [String: Any] ?? [:]
    sandboxedContent = preferences["bundledApp"] as? Bool == true
    followsSecureLinks = preferences["allowExternalHttps"] as? Bool == true
    let popupNumber = parameters["windowId"] as? Int
    let deferred = popupNumber.flatMap(popupRegistry.claim)
    waitingPopup = deferred
    surface =
      deferred?.surface
      ?? WKWebView(frame: boundsRect, configuration: ElementViewportCommands.webConfiguration(preferences))
    if popupNumber != nil && deferred == nil { failureText = "The request to open a new window expired." }
    transport = FlutterMethodChannel(
      name: "\(ElementSurfaceFactory.identifier)/\(surfaceNumber)", binaryMessenger: bus)
    documentBridge = ElementDocumentBridge(surface: surface, transport: transport)
    super.init()

    if deferred == nil {
      surface.navigationDelegate = self
      surface.uiDelegate = self
    }
    if let identity = preferences["userAgent"] as? String { surface.customUserAgent = identity }
    surface.allowsLinkPreview = preferences["linkPreview"] as? Bool ?? true
    surface.allowsBackForwardNavigationGestures = preferences["backForwardGestures"] as? Bool ?? true
    if preferences["pullToRefresh"] as? Bool == true {
      let pullControl = UIRefreshControl()
      pullControl.addTarget(self, action: #selector(refreshContent), for: .valueChanged)
      surface.scrollView.refreshControl = pullControl
    }
    surface.scrollView.contentInsetAdjustmentBehavior = .never
    if sandboxedContent {
      surface.isOpaque = false
      surface.backgroundColor = .clear
      surface.scrollView.backgroundColor = .clear
      surface.scrollView.bounces = false
      surface.overrideUserInterfaceStyle = .dark
    }

    transport.setMethodCallHandler { [weak self] command, reply in
      guard let self else {
        reply(FlutterError(code: "disposed", message: "The WebView was closed.", details: nil))
        return
      }
      self.dispatch(command, result: reply)
    }
    monitor(\.url)
    monitor(\.title)
    monitor(\.isLoading)
    monitor(\.estimatedProgress)
    monitor(\.canGoBack)
    monitor(\.canGoForward)
  }

  @objc private func refreshContent() {
    if let currentMarkup { beginTransition(currentMarkup) } else { activeTransition = surface.reload() }
    if !surface.isLoading { surface.scrollView.refreshControl?.endRefreshing() }
  }

  deinit {
    documentBridge.disconnect()
    DispatchQueue.main.async { [popupRegistry, surface, waitingPopup] in
      popupRegistry.closePopups(of: surface)
      waitingPopup?.abandon()
    }
    transport.setMethodCallHandler(nil)
    changeTokens.forEach { $0.invalidate() }
  }

  func view() -> UIView { surface }

  private func monitor<Value>(_ lookupKey: KeyPath<WKWebView, Value>) {
    changeTokens.append(
      surface.observe(lookupKey, options: [.new]) { [weak self] _, _ in
        self?.broadcastSnapshot()
      })
  }

  private var snapshot: [String: Any] {
    [
      "url": (rejectedLocation ?? requestedLocation ?? surface.url ?? currentMarkup?.shownURL)?.absoluteString
        ?? "",
      "title": failureText == nil ? (surface.title ?? "") : "",
      "canGoBack": mayRestorePrevious || surface.canGoBack,
      "canGoForward": surface.canGoForward,
      "isLoading": surface.isLoading,
      "progress": surface.estimatedProgress,
      "error": failureText as Any? ?? NSNull(),
    ]
  }

  private func broadcastSnapshot() {
    if !surface.isLoading { surface.scrollView.refreshControl?.endRefreshing() }
    transport.invokeMethod("session.changed", arguments: snapshot)
  }

  private func resetFailure() {
    rejectedLocation = nil
    rejectedMarkup = nil
    failureText = nil
    mayRestorePrevious = false
  }

  private func beginTransition(_ navigationRequest: URLRequest) {
    resetFailure()
    requestedLocation = navigationRequest.url
    pendingMarkup = nil
    activeTransition = surface.load(navigationRequest)
    broadcastSnapshot()
  }

  private func beginTransition(_ inlinePage: InlinePage) {
    resetFailure()
    requestedLocation = inlinePage.shownURL
    pendingMarkup = inlinePage
    activeTransition = surface.loadHTMLString(inlinePage.markup, baseURL: inlinePage.originURL)
    broadcastSnapshot()
  }

  private func resolveBundledPage(_ argument: Any?, result reply: FlutterResult) {
    guard let assetPath = argument as? String,
      assetPath.range(
        of: #"\Aassets/web/[A-Za-z0-9_-][A-Za-z0-9_.-]*\.html\z"#,
        options: .regularExpression) != nil
    else {
      reply(
        FlutterError(code: "invalid_asset", message: "Expected an HTML file in assets/web/.", details: nil))
      return
    }
    let bundleKey = FlutterDartProject.lookupKey(forAsset: assetPath)
    guard let resourceURL = Bundle.main.url(forResource: bundleKey, withExtension: nil),
      let resourceInfo = try? resourceURL.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey]),
      resourceInfo.isRegularFile == true, resourceInfo.isSymbolicLink != true
    else {
      reply(
        FlutterError(code: "missing_asset", message: "The app file could not be found.", details: assetPath))
      return
    }
    if sandboxedContent && !followsSecureLinks && assetPath == "assets/web/index.html" {
      surface.overrideUserInterfaceStyle = .unspecified
      AtlasBridge.attach(to: surface, entry: resourceURL, appearance: appearance)
    }
    openBundledPage(resourceURL, result: reply)
  }

  private func openBundledPage(_ resourceURL: URL, result reply: FlutterResult) {
    resetFailure()
    permittedFile = resourceURL
    requestedLocation = resourceURL
    pendingMarkup = nil
    activeTransition = surface.loadFileURL(
      resourceURL, allowingReadAccessTo: resourceURL.deletingLastPathComponent())
    if activeTransition == nil {
      requestedLocation = nil
      reply(
        FlutterError(
          code: "asset_load_failed", message: "Could not open the HTML file.",
          details: resourceURL.lastPathComponent))
      return
    }
    broadcastSnapshot()
    reply(nil)
  }

  private func parseNetworkLocation(_ rawAddress: Any?) -> URL? {
    guard let rawAddress = rawAddress as? String, let destination = URL(string: rawAddress),
      let protocolName = destination.scheme?.lowercased(), ["https", "http"].contains(protocolName),
      let hostname = destination.host, !hostname.isEmpty
    else { return nil }
    return destination
  }

  private func dispatch(_ command: FlutterMethodCall, result reply: @escaping FlutterResult) {
    switch command.method {
    case "session.snapshot":
      reply(snapshot)
      let deferred = waitingPopup
      waitingPopup = nil
      deferred?.transfer(using: self)
      return
    case "route.open":
      guard let destination = parseNetworkLocation(command.arguments) else {
        reply(FlutterError(code: "invalid_url", message: "Enter an HTTP or HTTPS address.", details: nil))
        return
      }
      beginTransition(URLRequest(url: destination))
    case "route.asset":
      resolveBundledPage(command.arguments, result: reply)
      return
    case "route.request":
      guard let fields = command.arguments as? [String: Any],
        let destination = parseNetworkLocation(fields["url"]),
        let httpVerb = fields["method"] as? String
      else {
        reply(FlutterError(code: "invalid_request", message: "Invalid HTTP request", details: nil))
        return
      }
      var navigationRequest = URLRequest(url: destination)
      navigationRequest.httpMethod = httpVerb
      navigationRequest.allHTTPHeaderFields = fields["headers"] as? [String: String]
      navigationRequest.httpBody = (fields["body"] as? FlutterStandardTypedData)?.data
      beginTransition(navigationRequest)
    case "route.entries":
      let timeline = surface.backForwardList
      let historyItems = (timeline.backList + [timeline.currentItem].compactMap { $0 } + timeline.forwardList)
      let cursor = timeline.backList.count
      reply(
        historyItems.enumerated().map { slot, historyItem -> [String: Any] in
          ["offset": slot - cursor, "title": historyItem.title ?? "", "url": historyItem.url.absoluteString]
        })
      return
    case "route.jump":
      guard let relativePosition = command.arguments as? Int,
        let historyItem = surface.backForwardList.item(at: relativePosition)
      else {
        reply(false)
        return
      }
      if relativePosition != 0 { selectHistoryEntry(to: historyItem) }
      reply(true)
      return
    case "route.markup":
      guard let fields = command.arguments as? [String: Any], let markup = fields["html"] as? String else {
        reply(FlutterError(code: "invalid_html", message: "Expected an HTML string.", details: nil))
        return
      }
      let originURL = parseNetworkLocation(fields["baseUrl"])
      if let proposedBase = fields["baseUrl"], !(proposedBase is NSNull), originURL == nil {
        reply(
          FlutterError(code: "invalid_url", message: "The base URL must use HTTP or HTTPS.", details: nil))
        return
      }
      beginTransition(InlinePage(markup: markup, originURL: originURL))
    case "script.evaluate":
      guard let sourceCode = command.arguments as? String else {
        reply(FlutterError(code: "invalid_script", message: "Expected a JavaScript string.", details: nil))
        return
      }
      surface.evaluateJavaScript(sourceCode) { returnedValue, failure in
        if let failure {
          reply(FlutterError(code: "javascript_error", message: failure.localizedDescription, details: nil))
        } else if let returnedValue, !JSONSerialization.isValidJSONObject([returnedValue]) {
          reply(
            FlutterError(
              code: "unsupported_result", message: "The result cannot be converted to JSON.", details: nil))
        } else {
          reply(returnedValue)
        }
      }
      return
    case "route.previous":
      if mayRestorePrevious {
        resetFailure()
        broadcastSnapshot()
      } else if let historyItem = surface.backForwardList.backItem {
        selectHistoryEntry(to: historyItem)
      }
    case "route.next":
      if let historyItem = surface.backForwardList.forwardItem { selectHistoryEntry(to: historyItem) }
    case "route.refresh":
      if let rejectedMarkup {
        beginTransition(rejectedMarkup)
      } else if let permittedFile, let rejectedLocation, rejectedLocation.isFileURL,
        rejectedLocation.path == permittedFile.path
      {
        openBundledPage(permittedFile, result: reply)
        return
      } else if let rejectedLocation {
        beginTransition(URLRequest(url: rejectedLocation))
      } else if let currentMarkup {
        beginTransition(currentMarkup)
      } else {
        activeTransition = surface.reload()
      }
    case "route.halt":
      surface.stopLoading()
    default:
      if documentBridge.dispatch(command, result: reply)
        || ElementWebsiteTools.dispatch(call: command, surface: surface, result: reply)
        || viewportCommands.dispatch(command, surface: surface, result: reply)
      {
        return
      }
      reply(FlutterMethodNotImplemented)
      return
    }
    reply(nil)
  }

  private func selectHistoryEntry(to historyItem: WKBackForwardListItem) {
    resetFailure()
    requestedLocation = historyItem.url
    pendingMarkup = inlineHistory.object(forKey: historyItem)
    activeTransition = surface.go(to: historyItem)
    broadcastSnapshot()
  }

  func webView(_ surface: WKWebView, didStartProvisionalNavigation transition: WKNavigation!) {
    if transition !== activeTransition {
      requestedLocation = nil
      pendingMarkup = nil
    }
    activeTransition = transition
    documentBridge.notifyPhase("start", url: requestedLocation ?? surface.url)
    resetFailure()
    broadcastSnapshot()
  }

  func webView(_ surface: WKWebView, didCommit transition: WKNavigation!) {
    guard transition === activeTransition else { return }
    let historyItem = surface.backForwardList.currentItem
    currentMarkup = pendingMarkup ?? historyItem.flatMap { inlineHistory.object(forKey: $0) }
    if let inlinePage = currentMarkup, let historyItem {
      inlineHistory.setObject(inlinePage, forKey: historyItem)
    }
    requestedLocation = nil
    broadcastSnapshot()
  }

  func webView(_ surface: WKWebView, didFinish transition: WKNavigation!) {
    guard transition === activeTransition else { return }
    requestedLocation = nil
    pendingMarkup = nil
    // One stop event per finished main document, including the final redirect destination.
    documentBridge.notifyPhase("stop", url: surface.url ?? currentMarkup?.shownURL)
    broadcastSnapshot()
  }

  func webView(
    _ surface: WKWebView, didFailProvisionalNavigation transition: WKNavigation!,
    withError failure: Error
  ) {
    reportFailure(transition, error: failure as NSError, provisional: true)
  }

  func webView(_ surface: WKWebView, didFail transition: WKNavigation!, withError failure: Error) {
    reportFailure(transition, error: failure as NSError, provisional: false)
  }

  private func reportFailure(
    _ transition: WKNavigation?, error failure: NSError, provisional beforeCommit: Bool
  ) {
    guard transition === activeTransition else { return }
    if failure.domain == NSURLErrorDomain && failure.code == NSURLErrorCancelled {
      requestedLocation = nil
      pendingMarkup = nil
      broadcastSnapshot()
      return
    }
    rejectedMarkup = pendingMarkup ?? (beforeCommit ? nil : currentMarkup)
    rejectedLocation =
      rejectedMarkup?.shownURL ?? (failure.userInfo[NSURLErrorFailingURLErrorKey] as? URL)
      ?? requestedLocation ?? surface.url
    requestedLocation = nil
    pendingMarkup = nil
    mayRestorePrevious =
      beforeCommit && surface.backForwardList.currentItem != nil
      && surface.backForwardList.currentItem?.url == surface.url
    let networkUnavailable =
      failure.domain == NSURLErrorDomain
      && (failure.code == NSURLErrorNotConnectedToInternet || failure.code == NSURLErrorNetworkConnectionLost)
    documentBridge.notifyPhase(
      networkUnavailable ? "offline" : "error", url: rejectedLocation, error: failure.localizedDescription)
    failureText = failure.localizedDescription
    broadcastSnapshot()
  }

  func webViewWebContentProcessDidTerminate(_ surface: WKWebView) {
    rejectedMarkup = pendingMarkup ?? currentMarkup
    rejectedLocation = requestedLocation ?? surface.url ?? rejectedMarkup?.shownURL
    requestedLocation = nil
    pendingMarkup = nil
    mayRestorePrevious = false
    failureText = "The web page stopped responding. Reload the page to try again."
    documentBridge.notifyPhase("error", url: rejectedLocation, error: failureText)
    broadcastSnapshot()
  }

  private func permitsTransition(_ navigationIntent: WKNavigationAction) -> Bool {
    guard let destination = navigationIntent.request.url else { return false }
    if destination.isFileURL {
      return navigationIntent.targetFrame?.isMainFrame == true && destination.host == permittedFile?.host
        && destination.path == permittedFile?.path
    }
    guard followsSecureLinks, destination.scheme?.lowercased() == "https",
      let hostname = destination.host, !hostname.isEmpty
    else { return false }
    // New-window links from the main frame open in the current view.
    return navigationIntent.targetFrame != nil || navigationIntent.sourceFrame.isMainFrame
  }

  func webView(
    _ surface: WKWebView, decidePolicyFor navigationIntent: WKNavigationAction,
    decisionHandler decideRoute: @escaping (WKNavigationActionPolicy) -> Void
  ) {
    if sandboxedContent && !permitsTransition(navigationIntent) {
      decideRoute(.cancel)
      return
    }
    documentBridge.requestDecision(navigationIntent) { [weak self] choice in
      if choice == .cancel, navigationIntent.targetFrame?.isMainFrame == true, let self,
        self.requestedLocation == navigationIntent.request.url
      {
        self.requestedLocation = nil
        self.pendingMarkup = nil
        self.broadcastSnapshot()
      }
      decideRoute(choice)
    }
  }

  func webView(
    _ surface: WKWebView, decidePolicyFor navigationResponse: WKNavigationResponse,
    decisionHandler decideRoute: @escaping (WKNavigationResponsePolicy) -> Void
  ) {
    documentBridge.monitor(navigationResponse)
    decideRoute(.allow)
  }

  func webViewDidClose(_ surface: WKWebView) {
    transport.invokeMethod("windows.dismiss", arguments: nil)
  }

  func webView(
    _ surface: WKWebView, createWebViewWith webConfiguration: WKWebViewConfiguration,
    for newWindowAction: WKNavigationAction, windowFeatures windowOptions: WKWindowFeatures
  ) -> WKWebView? {
    if sandboxedContent {
      if newWindowAction.targetFrame == nil && permitsTransition(newWindowAction) {
        beginTransition(newWindowAction.request)
      }
      return nil
    }
    if acceptsPopups && newWindowAction.targetFrame == nil {
      return popupRegistry.beginPopup(
        webConfiguration: webConfiguration, parentSurface: surface, transport: transport)
    }
    if newWindowAction.targetFrame == nil,
      let protocolName = newWindowAction.request.url?.scheme?.lowercased(),
      ["https", "http"].contains(protocolName)
    {
      beginTransition(newWindowAction.request)
    }
    return nil
  }

  private func showAlert(_ alertController: UIAlertController) -> Bool {
    guard let screenController = surface.window?.rootViewController,
      screenController.presentedViewController == nil,
      !screenController.isBeingDismissed
    else { return false }
    screenController.present(alertController, animated: true)
    return true
  }

  private func makeDialog(message notice: String, originatingFrame: WKFrameInfo) -> UIAlertController {
    let senderOrigin = originatingFrame.securityOrigin.host
    return UIAlertController(
      title: senderOrigin.isEmpty ? "Web page" : senderOrigin,
      message: notice, preferredStyle: .alert)
  }

  func webView(
    _ surface: WKWebView, runJavaScriptAlertPanelWithMessage notice: String,
    initiatedByFrame originatingFrame: WKFrameInfo, completionHandler finishAction: @escaping () -> Void
  ) {
    let promptController = makeDialog(message: notice, originatingFrame: originatingFrame)
    promptController.addAction(UIAlertAction(title: "OK", style: .default) { _ in finishAction() })
    if !showAlert(promptController) { finishAction() }
  }

  func webView(
    _ surface: WKWebView, runJavaScriptConfirmPanelWithMessage notice: String,
    initiatedByFrame originatingFrame: WKFrameInfo, completionHandler finishAction: @escaping (Bool) -> Void
  ) {
    let promptController = makeDialog(message: notice, originatingFrame: originatingFrame)
    promptController.addAction(UIAlertAction(title: "Cancel", style: .cancel) { _ in finishAction(false) })
    promptController.addAction(UIAlertAction(title: "OK", style: .default) { _ in finishAction(true) })
    if !showAlert(promptController) { finishAction(false) }
  }

  func webView(
    _ surface: WKWebView, runJavaScriptTextInputPanelWithPrompt promptText: String,
    defaultText suggestedText: String?, initiatedByFrame originatingFrame: WKFrameInfo,
    completionHandler finishAction: @escaping (String?) -> Void
  ) {
    let promptController = makeDialog(message: promptText, originatingFrame: originatingFrame)
    promptController.addTextField { inputBox in inputBox.text = suggestedText }
    promptController.addAction(UIAlertAction(title: "Cancel", style: .cancel) { _ in finishAction(nil) })
    promptController.addAction(
      UIAlertAction(title: "OK", style: .default) { [weak promptController] _ in
        finishAction(promptController?.textFields?.first?.text)
      })
    if !showAlert(promptController) { finishAction(nil) }
  }
}
