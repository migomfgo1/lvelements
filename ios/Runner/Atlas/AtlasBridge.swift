import Flutter
import PhotosUI
import WebKit

/// Native services for the bundled atlas. Only its main frame can use this endpoint.
/// The browser's general-purpose JS API and network origin rules stay independent.
@MainActor
final class AtlasBridge: NSObject, WKScriptMessageHandlerWithReply, PHPickerViewControllerDelegate {
  private static let endpoint = "elementAtlas"
  private typealias Reply = (Any?, String?) -> Void
  private let document: URL
  private let appearance: FlutterMethodChannel
  private let store = AtlasStore()
  private var stagedPhoto: Data?
  private var pickerReply: Reply?

  private init(entry: URL, appearance: FlutterMethodChannel) {
    document = entry.standardizedFileURL
    self.appearance = appearance
    super.init()
  }

  static func attach(to surface: WKWebView, entry: URL, appearance: FlutterMethodChannel) {
    let controller = surface.configuration.userContentController
    controller.removeScriptMessageHandler(forName: endpoint, contentWorld: .page)
    let bridge = AtlasBridge(entry: entry, appearance: appearance)
    controller.addScriptMessageHandler(bridge, contentWorld: .page, name: endpoint)
  }

  private func local(_ url: URL?) -> Bool {
    guard let url, url.isFileURL, url.host == document.host else { return false }
    return url.standardizedFileURL.path == document.path
  }

  private func encode<Value: Encodable>(_ value: Value) throws -> Any {
    try JSONSerialization.jsonObject(with: JSONEncoder().encode(value))
  }

  func userContentController(
    _ controller: WKUserContentController, didReceive message: WKScriptMessage,
    replyHandler reply: @escaping (Any?, String?) -> Void
  ) {
    guard message.frameInfo.isMainFrame, let web = message.webView, local(web.url),
      local(message.frameInfo.request.url),
      let data = message.body as? [String: Any], let command = data["command"] as? String
    else {
      reply(nil, "This page cannot perform that action.")
      return
    }

    let id = data["id"] as? String ?? ""
    let previousTheme = store.journal.theme
    var result = [String: Any]()
    do {
      switch command {
      case "open":
        stagedPhoto = nil
        result["library"] = try encode(Sample.library)
      case "reload":
        store.load()
      case "bookmark":
        guard store.contains(id) else { throw AtlasFailure.invalid }
        store.toggle(id)
        if store.warning == nil && store.journal.haptics {
          UISelectionFeedbackGenerator().selectionChanged()
        }
      case "choosePhoto":
        presentPicker(from: web, reply: reply)
        return
      case "discardPhoto":
        stagedPhoto = nil
        reply(true, nil)
        return
      case "photo":
        let jpeg = store.photo(for: id, thumbnail: data["small"] as? Bool == true)
        reply(jpeg?.base64EncodedString() ?? "", nil)
        return
      case "save":
        let sample = try saveSample(data)
        result["saved"] = sample.id
      case "delete":
        guard let item = store.journal.custom.first(where: { $0.id == id }) else {
          throw AtlasFailure.invalid
        }
        _ = store.delete(item)
      case "profile":
        guard let alias = (data["alias"] as? String)?.trim, !alias.isEmpty,
          let avatar = data["avatar"] as? Int, (0..<18).contains(avatar)
        else {
          throw AtlasFailure.invalid
        }
        store.change {
          $0.alias = String(alias.prefix(30))
          $0.avatar = avatar
        }
      case "theme":
        guard let theme = Theme(rawValue: data["theme"] as? String ?? "") else {
          throw AtlasFailure.invalid
        }
        store.change { $0.theme = theme }
      case "haptics":
        store.change { $0.haptics.toggle() }
      case "reset":
        store.reset()
        stagedPhoto = nil
      default:
        throw AtlasFailure.invalid
      }
      if previousTheme != store.journal.theme || command == "open" {
        let mode: String
        switch store.journal.theme {
        case .system: mode = "system"
        case .light: mode = "light"
        case .dark: mode = "dark"
        }
        appearance.invokeMethod("setTheme", arguments: mode)
      }
      result["journal"] = try encode(store.journal)
      result["readOnly"] = store.readOnly
      result["warning"] = store.warning
      store.warning = nil
      reply(result, nil)
    } catch {
      reply(nil, store.warning ?? "Could not complete the action. Check the element details.")
      store.warning = nil
    }
  }

  private enum AtlasFailure: Error { case invalid }

  private func saveSample(_ data: [String: Any]) throws -> Sample {
    guard let values = data["sample"] as? [String: Any] else { throw AtlasFailure.invalid }
    var item = try JSONDecoder().decode(
      Sample.self, from: JSONSerialization.data(withJSONObject: values))
    guard !item.builtIn, !item.name.trim.isEmpty, item.name.trim.count <= 60,
      item.symbol.count <= 3, (0..<18).contains(item.artwork),
      [item.strength, item.energy, item.risk].allSatisfy({ (0...100).contains($0) })
    else { throw AtlasFailure.invalid }

    // The page can retain an existing photo, but never chooses a storage path.
    let existing = store.journal.custom.first { $0.id == item.id }
    if item.id.isEmpty {
      item.id = UUID().uuidString
    } else if existing == nil {
      throw AtlasFailure.invalid
    }
    item.photo = data["keepPhoto"] as? Bool == true ? existing?.photo : nil
    let replace = data["newPhoto"] as? Bool == true
    if replace && stagedPhoto == nil { throw AtlasFailure.invalid }
    guard store.save(item, newPhoto: replace ? stagedPhoto : nil) else {
      throw AtlasFailure.invalid
    }
    stagedPhoto = nil
    return item
  }

  private func presentPicker(from web: WKWebView, reply: @escaping Reply) {
    guard pickerReply == nil, let root = web.window?.rootViewController,
      root.presentedViewController == nil
    else {
      reply(nil, "Could not open Photos. Try again.")
      return
    }
    var options = PHPickerConfiguration()
    options.selectionLimit = 1
    options.filter = .images
    let picker = PHPickerViewController(configuration: options)
    picker.delegate = self
    pickerReply = reply
    root.present(picker, animated: true)
  }

  func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
    picker.dismiss(animated: true)
    guard let complete = pickerReply else { return }
    pickerReply = nil
    guard let provider = results.first?.itemProvider else {
      complete("", nil)
      return
    }
    provider.loadDataRepresentation(forTypeIdentifier: "public.image") { [weak self] data, _ in
      let jpeg = data.flatMap { AtlasStore.preparePhoto($0) }
      DispatchQueue.main.async {
        guard let self, let jpeg else {
          complete(nil, "Choose a photo available on this device.")
          return
        }
        self.stagedPhoto = jpeg
        complete(jpeg.base64EncodedString(), nil)
      }
    }
  }
}
