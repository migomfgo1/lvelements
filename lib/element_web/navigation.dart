part of 'element_web.dart';

/// Creation settings. A popup inherits the WebKit configuration of its opener.
@immutable
class ElementWebOptions {
  const ElementWebOptions({
    this.constrainToBundle = false,
    this.permitSecureLinks = false,
    this.ephemeralSession = false,
    this.enablePageScripts = true,
    this.agentOverride,
    this.playMediaInline = true,
    this.requirePlaybackGesture = true,
    this.swipeNavigation = true,
    this.previewLinks = true,
    this.refreshGesture = false,
  });

  /// Confines file navigation to the HTML file selected by [ElementWebSession.openAsset].
  final bool constrainToBundle;

  /// Allows a bundled app to follow HTTPS links in the same view.
  final bool permitSecureLinks;
  final bool ephemeralSession;
  final bool enablePageScripts;
  final String? agentOverride;
  final bool playMediaInline;
  final bool requirePlaybackGesture;
  final bool swipeNavigation;
  final bool previewLinks;
  final bool refreshGesture;

  Map<String, Object?> _creationPayload() => {
    'bundledApp': constrainToBundle,
    'allowExternalHttps': permitSecureLinks,
    'incognito': ephemeralSession,
    'javaScriptEnabled': enablePageScripts,
    'userAgent': agentOverride,
    'allowsInlineMediaPlayback': playMediaInline,
    'mediaPlaybackRequiresUserGesture': requirePlaybackGesture,
    'backForwardGestures': swipeNavigation,
    'linkPreview': previewLinks,
    'pullToRefresh': refreshGesture,
  };
}

@immutable
class ElementHistoryEntry {
  const ElementHistoryEntry(this.relativeIndex, this.location, this.heading);

  /// Zero is the current item; negative offsets are in the back list.
  final int relativeIndex;
  final Uri location;
  final String heading;
}

extension ElementNavigation on ElementWebSession {
  /// Sends a top-level request. Header and body values are never sent to Dart
  /// by the navigation callback unless explicitly exposed there.
  Future<void> sendRequest(
    Uri location, {
    String verb = 'GET',
    Map<String, String> headerFields = const {},
    Uint8List? bytes,
  }) async {
    if (!ElementWebSession._acceptsNetworkUri(location)) {
      throw ArgumentError.value(location, 'url');
    }
    if (!RegExp(r'^[A-Za-z]+$').hasMatch(verb) ||
        headerFields.entries.any(
          (header) =>
              header.key.isEmpty ||
              header.key.contains(RegExp(r'[\r\n:]')) ||
              header.value.contains(RegExp(r'[\r\n]')),
        )) {
      throw ArgumentError('Invalid HTTP method or header.');
    }
    await _requestNative<void>('route.request', {
      'url': location.toString(),
      'method': verb.toUpperCase(),
      'headers': headerFields,
      'body': bytes,
    });
  }

  /// Awaits a JavaScript function body, including a returned Promise. Argument
  /// values are passed as data by WebKit (no string interpolation).
  Future<Object?> runScriptFunction(
    String functionSource, {
    Map<String, Object?> parameters = const {},
  }) => _requestNative<Object>('script.await', {
    'body': functionSource,
    'arguments': parameters,
  });

  Future<List<ElementHistoryEntry>> historyEntries() async {
    final rows = await _requestNative<List<Object?>>('route.entries') ?? [];
    return rows
        .cast<Map>()
        .map(
          (row) => ElementHistoryEntry(
            row['offset'] as int,
            Uri.parse(row['url'] as String),
            row['title'] as String,
          ),
        )
        .toList(growable: false);
  }

  Future<bool> jumpInHistory(int relativeIndex) async =>
      await _requestNative<bool>('route.jump', relativeIndex) ?? false;

  Future<void> changeAgent(String? agent) =>
      _requestNative<void>('preferences.agent', agent);
  Future<void> changeZoom(double scale) {
    if (!scale.isFinite || scale <= 0) {
      throw ArgumentError.value(scale, 'factor');
    }
    return _requestNative<void>('preferences.scale', scale);
  }

  Future<Offset> readViewport() async {
    final coordinates = (await _requestNative<List<Object?>>(
      'viewport.offset',
    ))!;
    return Offset(
      (coordinates[0] as num).toDouble(),
      (coordinates[1] as num).toDouble(),
    );
  }

  Future<void> moveViewport(Offset point, {bool animate = false}) {
    if (!point.dx.isFinite || !point.dy.isFinite) {
      throw ArgumentError.value(point);
    }
    return _requestNative<void>('viewport.move', {
      'x': point.dx,
      'y': point.dy,
      'animated': animate,
    });
  }

  Future<Uint8List> exportArchive() async =>
      (await _requestNative<Uint8List>('export.archive'))!;

  /// Replaces this view's WebKit content blocking rules. An empty list clears
  /// them. Invalid rules leave the last successfully installed list active.
  Future<void> updateBlockingRules(List<Map<String, Object?>> filters) =>
      _requestNative<void>('preferences.rules', filters);
}
