import Flutter
import UIKit
import WebKit

final class ElementViewportCommands {
  private var activeFilters: WKContentRuleList?
  private var filterRevision = 0

  static func webConfiguration(_ preferences: [String: Any]) -> WKWebViewConfiguration {
    let pageConfiguration = WKWebViewConfiguration()
    pageConfiguration.websiteDataStore =
      preferences["incognito"] as? Bool == true ? .nonPersistent() : .default()
    pageConfiguration.defaultWebpagePreferences.allowsContentJavaScript =
      preferences["javaScriptEnabled"] as? Bool ?? true
    pageConfiguration.allowsInlineMediaPlayback = preferences["allowsInlineMediaPlayback"] as? Bool ?? true
    pageConfiguration.mediaTypesRequiringUserActionForPlayback =
      preferences["mediaPlaybackRequiresUserGesture"] as? Bool == false ? [] : .all
    return pageConfiguration
  }

  func dispatch(_ command: FlutterMethodCall, surface: WKWebView, result reply: @escaping FlutterResult)
    -> Bool
  {
    switch command.method {
    case "preferences.agent":
      surface.customUserAgent = command.arguments as? String
    case "preferences.scale":
      guard let magnification = command.arguments as? Double, magnification.isFinite, magnification > 0 else {
        reply(FlutterError(code: "invalid_zoom", message: "Invalid page zoom", details: nil))
        return true
      }
      surface.pageZoom = magnification
    case "viewport.offset":
      let scrollOffset = surface.scrollView.contentOffset
      reply([scrollOffset.x, scrollOffset.y])
      return true
    case "viewport.move":
      guard let fields = command.arguments as? [String: Any],
        let horizontalPosition = fields["x"] as? Double, horizontalPosition.isFinite,
        let verticalPosition = fields["y"] as? Double, verticalPosition.isFinite
      else {
        reply(FlutterError(code: "invalid_position", message: "Invalid scroll position", details: nil))
        return true
      }
      surface.scrollView.setContentOffset(
        CGPoint(x: horizontalPosition, y: verticalPosition), animated: fields["animated"] as? Bool ?? false)
    case "script.await":
      guard let fields = command.arguments as? [String: Any], let functionSource = fields["body"] as? String
      else {
        reply(
          FlutterError(code: "invalid_script", message: "Expected JavaScript function body", details: nil))
        return true
      }
      surface.callAsyncJavaScript(
        functionSource, arguments: fields["arguments"] as? [String: Any] ?? [:],
        in: nil, in: .page
      ) { outcome in
        switch outcome {
        case .success(let returnedValue):
          if JSONSerialization.isValidJSONObject([returnedValue]) {
            reply(returnedValue)
          } else {
            reply(FlutterError(code: "unsupported_result", message: "Expected JSON value", details: nil))
          }
        case .failure(let failure):
          reply(FlutterError(code: "javascript_error", message: failure.localizedDescription, details: nil))
        }
      }
      return true
    case "export.archive":
      surface.createWebArchiveData { outcome in
        switch outcome {
        case .success(let encodedBytes): reply(FlutterStandardTypedData(bytes: encodedBytes))
        case .failure(let failure):
          reply(FlutterError(code: "archive_error", message: failure.localizedDescription, details: nil))
        }
      }
      return true
    case "preferences.rules":
      applyFilters(command.arguments, surface: surface, result: reply)
      return true
    default: return false
    }
    reply(nil)
    return true
  }

  private func applyFilters(_ parameters: Any?, surface: WKWebView, result reply: @escaping FlutterResult) {
    guard let descriptors = parameters as? [[String: Any]],
      let encodedBytes = try? JSONSerialization.data(withJSONObject: descriptors),
      let encodedSource = String(data: encodedBytes, encoding: .utf8)
    else {
      reply(FlutterError(code: "invalid_rules", message: "Invalid content rules", details: nil))
      return
    }
    filterRevision += 1
    let generationAtStart = filterRevision
    let ruleController = surface.configuration.userContentController
    func replaceFilters(_ compiledList: WKContentRuleList?) {
      if let previousList = activeFilters { ruleController.remove(previousList) }
      if let compiledList { ruleController.add(compiledList) }
      activeFilters = compiledList
    }
    if descriptors.isEmpty {
      replaceFilters(nil)
      reply(nil)
      return
    }
    // A unique compilation name prevents two live views from overwriting one
    // another. Once installed, the view retains its compiled list independently.
    let compilationID = "element-rules-" + UUID().uuidString
    let storage = WKContentRuleListStore.default()!
    storage.compileContentRuleList(forIdentifier: compilationID, encodedContentRuleList: encodedSource) {
      compiledList, failure in
      if let compiledList {
        if generationAtStart == self.filterRevision { replaceFilters(compiledList) }
        storage.removeContentRuleList(forIdentifier: compilationID) { _ in }
        reply(nil)
      } else {
        reply(FlutterError(code: "invalid_rules", message: failure?.localizedDescription, details: nil))
      }
    }
  }
}
