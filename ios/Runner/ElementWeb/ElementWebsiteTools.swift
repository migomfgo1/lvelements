import Flutter
import WebKit

@MainActor
enum ElementWebsiteTools {
  static func dispatch(
    call command: FlutterMethodCall, surface: WKWebView, result reply: @escaping FlutterResult
  ) -> Bool {
    let storage = surface.configuration.websiteDataStore
    let cookieJar = storage.httpCookieStore
    let fields = command.arguments as? [String: Any] ?? [:]
    switch command.method {
    case "cookies.write", "cookies.remove", "cookies.match":
      guard let addressText = fields["url"] as? String, let destination = URL(string: addressText),
        ["http", "https"].contains(destination.scheme?.lowercased()), destination.host?.isEmpty == false
      else {
        reply(inputFailure("Expected an HTTP(S) URL."))
        return true
      }
      switch command.method {
      case "cookies.match":
        cookieJar.getAllCookies { storedCookies in
          reply(storedCookies.filter { cookieApplies($0, destination) }.map(serializeCookie))
        }
      case "cookies.write":
        saveCookie(fields, url: destination, cookieJar: cookieJar, result: reply)
      default:
        removeCookie(fields, url: destination, cookieJar: cookieJar, result: reply)
      }
    case "cookies.list":
      cookieJar.getAllCookies { reply($0.map(serializeCookie)) }
    case "cookies.erase":
      storage.removeData(ofTypes: [WKWebsiteDataTypeCookies], modifiedSince: .distantPast) { reply(nil) }
    case "storage.flush":
      let categories: Set<String> = [
        WKWebsiteDataTypeMemoryCache, WKWebsiteDataTypeDiskCache,
        WKWebsiteDataTypeFetchCache,
      ]
      storage.removeData(ofTypes: categories, modifiedSince: .distantPast) { reply(nil) }
    case "storage.reset":
      storage.removeData(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(), modifiedSince: .distantPast) {
        reply(nil)
      }
    case "search.match":
      guard let searchQuery = fields["text"] as? String else {
        reply(inputFailure("Expected search text."))
        return true
      }
      let pageConfiguration = WKFindConfiguration()
      pageConfiguration.backwards = fields["backwards"] as? Bool ?? false
      pageConfiguration.caseSensitive = fields["caseSensitive"] as? Bool ?? false
      pageConfiguration.wraps = fields["wraps"] as? Bool ?? true
      surface.find(searchQuery, configuration: pageConfiguration) { reply($0.matchFound) }
    case "export.png":
      surface.takeSnapshot(with: nil) { capturedImage, failure in
        if let rasterData = capturedImage?.pngData() {
          reply(FlutterStandardTypedData(bytes: rasterData))
        } else {
          reply(FlutterError(code: "snapshot_failed", message: failure?.localizedDescription, details: nil))
        }
      }
    case "export.pdf":
      surface.createPDF { exportResult in
        switch exportResult {
        case .success(let documentData): reply(FlutterStandardTypedData(bytes: documentData))
        case .failure(let failure):
          reply(FlutterError(code: "pdf_failed", message: failure.localizedDescription, details: nil))
        }
      }
    default:
      return false
    }
    return true
  }

  private static func inputFailure(_ explanation: String) -> FlutterError {
    FlutterError(code: "invalid_argument", message: explanation, details: nil)
  }

  private static func serializeCookie(_ siteCookie: HTTPCookie) -> [String: Any] {
    var representation: [String: Any] = [
      "name": siteCookie.name, "value": siteCookie.value, "domain": siteCookie.domain,
      "path": siteCookie.path,
      "secure": siteCookie.isSecure, "httpOnly": siteCookie.isHTTPOnly,
    ]
    if let expirationDate = siteCookie.expiresDate {
      representation["expires"] = Int64(expirationDate.timeIntervalSince1970 * 1000)
    }
    if let sameSiteRule = siteCookie.sameSitePolicy {
      representation["sameSite"] = sameSiteRule.rawValue.lowercased()
    }
    return representation
  }

  private static func cookieApplies(_ siteCookie: HTTPCookie, _ destination: URL) -> Bool {
    let hostname = hostForCookies(destination)
    let cookieDomain = siteCookie.domain.lowercased()
    if cookieDomain.hasPrefix(".") {
      guard hostname == String(cookieDomain.dropFirst()) || hostname.hasSuffix(cookieDomain) else {
        return false
      }
    } else if hostname != cookieDomain {
      return false
    }
    if siteCookie.isSecure && destination.scheme?.lowercased() != "https" { return false }
    if let expirationDate = siteCookie.expiresDate, expirationDate <= Date() { return false }
    let encodedPath =
      URLComponents(url: destination, resolvingAgainstBaseURL: false)?.percentEncodedPath ?? "/"
    let cookiePath = encodedPath.isEmpty ? "/" : encodedPath
    if cookiePath == siteCookie.path { return true }
    let directoryPrefix = siteCookie.path.hasSuffix("/") ? siteCookie.path : siteCookie.path + "/"
    return cookiePath.hasPrefix(directoryPrefix)
  }

  private static func removeCookie(
    _ fields: [String: Any], url destination: URL, cookieJar: WKHTTPCookieStore,
    result reply: @escaping FlutterResult
  ) {
    let hostname = hostForCookies(destination)
    guard let cookieName = fields["name"] as? String, !cookieName.isEmpty, !hostname.isEmpty else {
      reply(inputFailure("Expected a cookie name and host."))
      return
    }
    let cookiePath = fields["path"] as? String ?? "/"
    let cookieDomain: String
    if let proposedDomain = fields["domain"] as? String {
      let strippedHost = canonicalDomain(proposedDomain)
      guard !strippedHost.isEmpty, hostname == strippedHost || hostname.hasSuffix("." + strippedHost) else {
        reply(inputFailure("Cookie domain must match the URL."))
        return
      }
      // Foundation stores explicit IP-address domains without a leading dot.
      let probeHeaders = ["Set-Cookie": "domainprobe=1; Domain=\(strippedHost)"]
      guard
        let normalizedCookie = HTTPCookie.cookies(withResponseHeaderFields: probeHeaders, for: destination)
          .first
      else {
        reply(inputFailure("Invalid cookie domain."))
        return
      }
      cookieDomain = normalizedCookie.domain.lowercased()
    } else {
      cookieDomain = hostname
    }
    cookieJar.getAllCookies { storedCookies in
      guard
        let siteCookie = storedCookies.first(where: {
          $0.name == cookieName && $0.path == cookiePath && $0.domain.lowercased() == cookieDomain
        })
      else {
        reply(nil)
        return
      }
      cookieJar.delete(siteCookie) { reply(nil) }
    }
  }

  private static func hostForCookies(_ destination: URL) -> String {
    let hostname = destination.host?.lowercased() ?? ""
    return hostname.hasSuffix(".") ? String(hostname.dropLast()) : hostname
  }

  private static func canonicalDomain(_ cookieText: String) -> String {
    let strippedHost = cookieText.hasPrefix(".") ? String(cookieText.dropFirst()) : cookieText
    var addressParts = URLComponents()
    addressParts.scheme = "https"
    addressParts.host = strippedHost
    return addressParts.url.map(hostForCookies) ?? strippedHost.lowercased()
  }

  private static func saveCookie(
    _ fields: [String: Any], url destination: URL, cookieJar: WKHTTPCookieStore,
    result reply: @escaping FlutterResult
  ) {
    let delimiters = CharacterSet(charactersIn: "()<>@,;:/[]?={}")
    guard let cookieName = fields["name"] as? String, !cookieName.isEmpty,
      cookieName.unicodeScalars.allSatisfy({
        (33...126).contains($0.value) && !delimiters.contains($0) && ![34, 92].contains($0.value)
      }),
      let cookieText = fields["value"] as? String,
      cookieText.utf8.allSatisfy({ (33...126).contains($0) && ![34, 44, 59, 92].contains($0) })
    else {
      reply(inputFailure("Invalid cookie name or value. Encode special characters in the value."))
      return
    }
    let cookiePath = fields["path"] as? String ?? "/"
    let requiresHTTPS = fields["secure"] as? Bool ?? false
    let sameSiteRule = (fields["sameSite"] as? String)?.lowercased()
    let cookieDomain = (fields["domain"] as? String).map(canonicalDomain)
    guard cookiePath.hasPrefix("/"), !cookiePath.contains(";"),
      cookiePath.rangeOfCharacter(from: .controlCharacters) == nil,
      !requiresHTTPS || destination.scheme?.lowercased() == "https",
      !cookieName.hasPrefix("__Secure-") || requiresHTTPS,
      !cookieName.hasPrefix("__Host-") || (requiresHTTPS && cookieDomain == nil && cookiePath == "/"),
      sameSiteRule == nil || ["none", "lax", "strict"].contains(sameSiteRule!),
      sameSiteRule != "none" || requiresHTTPS
    else {
      reply(inputFailure("Invalid cookie path, prefix, Secure or SameSite attributes."))
      return
    }

    var segments = ["\(cookieName)=\(cookieText)", "Path=\(cookiePath)"]
    if let cookieDomain {
      let hostname = hostForCookies(destination)
      guard !cookieDomain.isEmpty, hostname == cookieDomain || hostname.hasSuffix("." + cookieDomain) else {
        reply(inputFailure("Cookie domain must match the URL."))
        return
      }
      segments.append("Domain=\(cookieDomain)")
    }
    if requiresHTTPS { segments.append("Secure") }
    if fields["httpOnly"] as? Bool == true { segments.append("HttpOnly") }
    if let sameSiteRule { segments.append("SameSite=\(sameSiteRule)") }
    if let timestampMs = fields["expires"] as? NSNumber {
      let expirationDate = Date(timeIntervalSince1970: timestampMs.doubleValue / 1000)
      if expirationDate <= Date() {
        removeCookie(fields, url: destination, cookieJar: cookieJar, result: reply)
        return
      }
      let datePrinter = DateFormatter()
      datePrinter.locale = Locale(identifier: "en_US_POSIX")
      datePrinter.timeZone = TimeZone(secondsFromGMT: 0)
      datePrinter.dateFormat = "EEE, dd MMM yyyy HH:mm:ss 'GMT'"
      segments.append("Expires=\(datePrinter.string(from: expirationDate))")
    }

    // Foundation handles host-only semantics and public-suffix validation.
    let representation = ["Set-Cookie": segments.joined(separator: "; ")]
    guard
      let siteCookie = HTTPCookie.cookies(withResponseHeaderFields: representation, for: destination).first,
      let verifier = URLSessionConfiguration.ephemeral.httpCookieStorage
    else {
      reply(inputFailure("Invalid cookie."))
      return
    }
    verifier.setCookies([siteCookie], for: destination, mainDocumentURL: destination)
    guard verifier.cookies?.isEmpty == false else {
      reply(inputFailure("Cookie rejected for this host."))
      return
    }
    cookieJar.setCookie(siteCookie) { reply(nil) }
  }
}
