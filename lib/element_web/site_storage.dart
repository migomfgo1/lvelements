part of 'element_web.dart';

enum ElementCookiePolicy { lax, strict, none }

/// A cookie returned by the website data store associated with this view.
@immutable
class ElementSiteCookie {
  const ElementSiteCookie({
    required this.label,
    required this.contents,
    required this.siteDomain,
    required this.routePath,
    required this.httpsOnly,
    required this.scriptRestricted,
    this.expiration,
    this.policyMode,
  });

  final String label;
  final String contents;
  final String siteDomain;
  final String routePath;
  final bool httpsOnly;
  final bool scriptRestricted;
  final DateTime? expiration;
  final ElementCookiePolicy? policyMode;
  bool get exactHost => !siteDomain.startsWith('.');

  factory ElementSiteCookie._decodeWire(Map<Object?, Object?> payload) {
    final expiryMillis = payload['expires'] as int?;
    return ElementSiteCookie(
      label: payload['name'] as String,
      contents: payload['value'] as String,
      siteDomain: payload['domain'] as String,
      routePath: payload['path'] as String,
      httpsOnly: payload['secure'] as bool,
      scriptRestricted: payload['httpOnly'] as bool,
      expiration: expiryMillis == null
          ? null
          : DateTime.fromMillisecondsSinceEpoch(expiryMillis, isUtc: true),
      policyMode: ElementCookiePolicy.values.asNameMap()[payload['sameSite']],
    );
  }
}

extension ElementSiteStorage on ElementWebSession {
  /// With no [siteDomain], the cookie is confined to the URL's exact host.
  Future<void> writeCookie(
    Uri location, {
    required String label,
    required String contents,
    String? siteDomain,
    String routePath = '/',
    bool httpsOnly = false,
    bool scriptRestricted = false,
    DateTime? expiration,
    ElementCookiePolicy? policyMode,
  }) => _requestNative<void>('cookies.write', {
    'url': location.toString(),
    'name': label,
    'value': contents,
    'domain': siteDomain,
    'path': routePath,
    'secure': httpsOnly,
    'httpOnly': scriptRestricted,
    'expires': expiration?.millisecondsSinceEpoch,
    'sameSite': policyMode?.name,
  });

  /// Returns cookies matching this URL's host, path and scheme, including HttpOnly.
  Future<List<ElementSiteCookie>> cookiesFor(Uri location) =>
      _decodeCookieList('cookies.match', {'url': location.toString()});

  Future<List<ElementSiteCookie>> listCookies() =>
      _decodeCookieList('cookies.list');

  Future<List<ElementSiteCookie>> _decodeCookieList(
    String operation, [
    Object? parameters,
  ]) async {
    final cookieRows = await _requestNative<List<Object?>>(
      operation,
      parameters,
    );
    return [
      for (final record in cookieRows!)
        ElementSiteCookie._decodeWire(record as Map<Object?, Object?>),
    ];
  }

  /// Matches the exact name, path and domain used to set the cookie.
  Future<void> removeCookie(
    Uri location, {
    required String label,
    String routePath = '/',
    String? siteDomain,
  }) => _requestNative<void>('cookies.remove', {
    'url': location.toString(),
    'name': label,
    'path': routePath,
    'domain': siteDomain,
  });

  /// Affects every view sharing this website data store.
  Future<void> eraseCookies() => _requestNative<void>('cookies.erase');

  /// Clears memory, disk and fetch caches in the view's store.
  Future<void> flushCache() => _requestNative<void>('storage.flush');

  /// Removes all website data, including cookies, for this view's entire store.
  Future<void> removeSiteData() => _requestNative<void>('storage.reset');

  /// Captures the web view's visible viewport as PNG bytes.
  Future<Uint8List> captureViewport() async =>
      (await _requestNative<Uint8List>('export.png'))!;

  /// Exports the current web document as PDF bytes.
  Future<Uint8List> exportDocumentPdf() async =>
      (await _requestNative<Uint8List>('export.pdf'))!;

  /// Finds the next matching text in the page, starting at its current selection.
  Future<bool> locateText(
    String needle, {
    bool reverse = false,
    bool matchCase = false,
    bool wrapAround = true,
  }) async => (await _requestNative<bool>('search.match', {
    'text': needle,
    'backwards': reverse,
    'caseSensitive': matchCase,
    'wraps': wrapAround,
  }))!;
}
