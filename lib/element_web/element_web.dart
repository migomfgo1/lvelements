import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

part 'navigation.dart';
part 'site_storage.dart';
part 'document_events.dart';

const _platformSurfaceId = 'lv_elements/web_surface';

@immutable
class ElementPageSnapshot {
  const ElementPageSnapshot({
    this.isAttached = false,
    this.location = '',
    this.heading = '',
    this.hasPrevious = false,
    this.hasNext = false,
    this.isBusy = false,
    this.completionRatio = 0,
    this.failureText,
  });

  factory ElementPageSnapshot._decodeWire(Map<Object?, Object?> payload) {
    return ElementPageSnapshot(
      isAttached: true,
      location: payload['url'] as String,
      heading: payload['title'] as String,
      hasPrevious: payload['canGoBack'] as bool,
      hasNext: payload['canGoForward'] as bool,
      isBusy: payload['isLoading'] as bool,
      completionRatio: (payload['progress'] as num).toDouble().clamp(0, 1),
      failureText: payload['error'] as String?,
    );
  }

  final bool isAttached;
  final String location;
  final String heading;
  final bool hasPrevious;
  final bool hasNext;
  final bool isBusy;
  final double completionRatio;
  final String? failureText;
}

/// Controls one mounted [ElementWebSurface]. Wait for [ElementPageSnapshot.isAttached]
/// before issuing navigation commands. Dispose the controller with its owner.
class ElementWebSession extends ChangeNotifier
    implements ValueListenable<ElementPageSnapshot> {
  ElementWebSession({
    this.options = const ElementWebOptions(),
    this.popupHandle,
    this.onPopupRequested,
    this.onWindowDismissed,
  });

  final ElementWebOptions options;
  final int? popupHandle;
  final void Function(int popupHandle)? onPopupRequested;
  final VoidCallback? onWindowDismissed;
  final _router = _DocumentRouter();
  MethodChannel? _transport;
  ElementPageSnapshot _snapshot = const ElementPageSnapshot();

  @override
  ElementPageSnapshot get value => _snapshot;

  void _publish(Map<Object?, Object?> payload) {
    _snapshot = ElementPageSnapshot._decodeWire(payload);
    notifyListeners();
  }

  Future<void> _connect(int platformHandle) async {
    if (_transport != null) {
      throw StateError('An ElementWebSession can control only one view.');
    }
    final port = MethodChannel('$_platformSurfaceId/$platformHandle');
    _transport = port;
    var hasUpdate = false;
    port.setMethodCallHandler((invocation) async {
      if (!identical(_transport, port)) return null;
      if (_router.recognizes(invocation.method)) {
        return _router.dispatch(invocation);
      }
      if (invocation.method == 'windows.present') {
        final listener = onPopupRequested;
        if (listener == null) return false;
        listener(invocation.arguments as int);
        return true;
      }
      if (invocation.method == 'windows.dismiss') {
        onWindowDismissed?.call();
        return null;
      }
      if (invocation.method == 'session.changed') {
        hasUpdate = true;
        _publish(invocation.arguments as Map<Object?, Object?>);
      }
    });
    await _router.bindChannel(port);
    if (!identical(_transport, port)) return;
    final initialSnapshot = await port.invokeMapMethod<Object?, Object?>(
      'session.snapshot',
    );
    if (identical(_transport, port) && !hasUpdate && initialSnapshot != null) {
      _publish(initialSnapshot);
    }
  }

  void _disconnect() {
    _router.releaseChannel(_transport);
    _transport?.setMethodCallHandler(null);
    _transport = null;
    _snapshot = const ElementPageSnapshot();
    // Widget disposal and controller replacement can happen during a build.
    if (hasListeners) {
      scheduleMicrotask(() {
        if (_transport == null && hasListeners) notifyListeners();
      });
    }
  }

  Future<T?> _requestNative<T>(String operation, [Object? parameter]) async {
    final port = _transport;
    if (port == null || !value.isAttached) {
      throw StateError('WebView is not ready.');
    }
    return port.invokeMethod<T>(operation, parameter);
  }

  static bool _acceptsNetworkUri(Uri destination) =>
      (destination.scheme == 'https' || destination.scheme == 'http') &&
      destination.host.isNotEmpty;

  Future<void> openUri(Uri destination) async {
    if (!_acceptsNetworkUri(destination)) {
      throw ArgumentError.value(
        destination,
        'address',
        'Expected an HTTP(S) URL.',
      );
    }
    await _requestNative<void>('route.open', destination.toString());
  }

  /// Loads a bundled HTML file and grants WebKit read access to assets/web/.
  Future<void> openAsset(String assetPath) async {
    if (!RegExp(r'^assets/web/[A-Za-z0-9_-][A-Za-z0-9_.-]*\.html$')
        .hasMatch(assetPath)) {
      throw ArgumentError.value(
        assetPath,
        'asset',
        'Expected HTML in assets/web/.',
      );
    }
    await _requestNative<void>('route.asset', assetPath);
  }

  /// Displays an HTML document. [baseAddress] resolves its relative links.
  Future<void> showMarkup(String markup, {Uri? baseAddress}) async {
    if (baseAddress != null && !_acceptsNetworkUri(baseAddress)) {
      throw ArgumentError.value(
        baseAddress,
        'baseUrl',
        'Expected an HTTP(S) URL.',
      );
    }
    await _requestNative<void>('route.markup', {
      'html': markup,
      'baseUrl': baseAddress?.toString(),
    });
  }

  /// Runs app-supplied JavaScript in the current page and returns its result.
  Future<Object?> evaluateScript(String scriptText) =>
      _requestNative<Object>('script.evaluate', scriptText);

  Future<void> previousPage() => _requestNative<void>('route.previous');
  Future<void> nextPage() => _requestNative<void>('route.next');
  Future<void> refreshPage() => _requestNative<void>('route.refresh');
  Future<void> cancelNavigation() => _requestNative<void>('route.halt');

  @override
  void dispose() {
    _disconnect();
    super.dispose();
  }
}

/// Embeds the project's native WKWebView in the Flutter widget tree.
class ElementWebSurface extends StatefulWidget {
  const ElementWebSurface({super.key, required this.session});

  final ElementWebSession session;

  @override
  State<ElementWebSurface> createState() => _MountedElementSurface();
}

class _MountedElementSurface extends State<ElementWebSurface> {
  int? _surfaceHandle;

  @override
  void didUpdateWidget(ElementWebSurface previousWidget) {
    super.didUpdateWidget(previousWidget);
    if (previousWidget.session != widget.session && _surfaceHandle != null) {
      previousWidget.session._disconnect();
      _surfaceHandle = null;
    }
  }

  @override
  Widget build(BuildContext buildContext) {
    final session = widget.session;
    return UiKitView(
      key: ObjectKey(session),
      viewType: _platformSurfaceId,
      creationParamsCodec: const StandardMessageCodec(),
      creationParams: {
        'windowId': widget.session.popupHandle,
        'supportsWindows': widget.session.onPopupRequested != null,
        'settings': widget.session.options._creationPayload(),
      },
      gestureRecognizers: {
        Factory<EagerGestureRecognizer>(EagerGestureRecognizer.new),
      },
      onPlatformViewCreated: (platformHandle) {
        if (!mounted || !identical(widget.session, session)) return;
        _surfaceHandle = platformHandle;
        session._connect(platformHandle);
      },
    );
  }

  @override
  void dispose() {
    if (_surfaceHandle != null) widget.session._disconnect();
    super.dispose();
  }
}
