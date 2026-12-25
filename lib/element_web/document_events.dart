part of 'element_web.dart';

enum ElementRouteKind {
  link,
  form,
  backForward,
  refreshPage,
  formResubmit,
  other,
}

class ElementRouteEvent {
  ElementRouteEvent._(Map<Object?, Object?> payload)
    : location = Uri.parse(payload['url'] as String),
      verb = payload['method'] as String,
      topLevel = payload['mainFrame'] as bool,
      newWindowRequested = payload['newWindow'] as bool,
      trigger = switch (payload['type']) {
        0 => ElementRouteKind.link,
        1 => ElementRouteKind.form,
        2 => ElementRouteKind.backForward,
        3 => ElementRouteKind.refreshPage,
        4 => ElementRouteKind.formResubmit,
        _ => ElementRouteKind.other,
      };

  final Uri location;
  final String verb;
  final bool topLevel;
  final bool newWindowRequested;
  final ElementRouteKind trigger;
}

typedef ElementRouteGuard = FutureOr<bool> Function(ElementRouteEvent intent);
typedef ElementScriptCallback = FutureOr<Object?> Function(
  Uri sourceOrigin,
  List<Object?> parameters,
);

enum ElementInjectionPhase { documentStart, documentEnd }

class _DocumentRouter {
  MethodChannel? _boundPort;
  final bindings =
      <String, ({Set<String> trustedSites, ElementScriptCallback listener})>{};
  final injections = <String, Map<String, Object?>>{};
  ElementRouteGuard? routeGuard;
  void Function(Uri?)? started;
  void Function(Uri?)? finished;
  void Function(Uri?, String)? failed;
  void Function(Uri?, String)? connectionLost;
  void Function(Uri, int, bool)? statusFailure;

  Future<void> bindChannel(MethodChannel port) async {
    _boundPort = port;
    await Future.wait([
      if (routeGuard != null) synchronize('gate', true),
      for (final record in bindings.entries)
        synchronize('bind', {
          'name': record.key,
          'origins': record.value.trustedSites.toList(),
        }),
      for (final scriptText in injections.values)
        synchronize('install', scriptText),
    ]);
  }

  void releaseChannel(MethodChannel? port) {
    if (port == null || !identical(port, _boundPort)) return;
    _boundPort = null;
    port.invokeMethod<void>('document.reset').ignore();
  }

  Future<void> synchronize(String verb, Object? envelope) async {
    await _boundPort?.invokeMethod<void>('document.$verb', envelope);
  }

  bool recognizes(String verb) => verb.startsWith('document.');

  Future<Object?> dispatch(MethodCall invocation) async {
    final payload = invocation.arguments as Map<Object?, Object?>;
    switch (invocation.method) {
      case 'document.call':
        final bindingPort = _boundPort;
        final label = payload['name'] as String;
        final sourceOrigin = Uri.parse(payload['origin'] as String);
        final receiver = bindings[label];
        if (bindingPort == null ||
            receiver == null ||
            !receiver.trustedSites.contains(sourceOrigin.origin)) {
          throw PlatformException(code: 'handler_unavailable');
        }
        final output = await receiver.listener(
          sourceOrigin,
          List<Object?>.of(payload['args'] as List),
        );
        if (!identical(_boundPort, bindingPort) ||
            !identical(receiver.listener, bindings[label]?.listener)) {
          throw PlatformException(code: 'handler_detached');
        }
        return output;
      case 'document.navigate':
        final bindingPort = _boundPort;
        final listener = routeGuard;
        if (bindingPort == null || listener == null) return false;
        final permitted = await listener(ElementRouteEvent._(payload));
        return identical(_boundPort, bindingPort) &&
            identical(routeGuard, listener) &&
            permitted;
      case 'document.phase':
        final location = payload['url'] is String
            ? Uri.tryParse(payload['url'] as String)
            : null;
        switch (payload['kind']) {
          case 'start':
            started?.call(location);
          case 'stop':
            finished?.call(location);
          case 'offline':
            (connectionLost ?? failed)?.call(
              location,
              payload['error'] as String? ?? '',
            );
          case 'error':
            failed?.call(location, payload['error'] as String? ?? '');
        }
      case 'document.httpFailure':
        statusFailure?.call(
          Uri.parse(payload['url'] as String),
          payload['status'] as int,
          payload['mainFrame'] as bool,
        );
      default:
        throw MissingPluginException(
          'Unknown page method: ${invocation.method}',
        );
    }
    return null;
  }
}

/// Callbacks and scripts belong to this controller and can be set before the view is mounted.
extension ElementDocumentEvents on ElementWebSession {
  /// Return true to allow a navigation. A policy error or timeout cancels that request.
  Future<void> setRouteGuard(ElementRouteGuard? listener) {
    _router.routeGuard = listener;
    return _router.synchronize('gate', listener != null);
  }

  /// Exposes a Promise at window.elementWeb.invoke(name, ...args) to listed main-frame origins.
  /// Callback arguments and results must be JSON-compatible.
  Future<void> bindScriptCallback(
    String label, {
    required Set<Uri> trustedOrigins,
    required ElementScriptCallback receiver,
  }) async {
    if (label.isEmpty || trustedOrigins.isEmpty) {
      throw ArgumentError(
        'Provide a handler name and at least one website origin.',
      );
    }
    final trustedSites = <String>{};
    for (final siteUri in trustedOrigins) {
      if (!ElementWebSession._acceptsNetworkUri(siteUri) ||
          siteUri.userInfo.isNotEmpty ||
          (siteUri.path.isNotEmpty && siteUri.path != '/') ||
          siteUri.hasQuery ||
          siteUri.hasFragment) {
        throw ArgumentError.value(
          siteUri,
          'allowedOrigins',
          'Expected a website origin.',
        );
      }
      trustedSites.add(siteUri.origin);
    }
    _router.bindings[label] = (trustedSites: trustedSites, listener: receiver);
    await _router.synchronize('bind', {
      'name': label,
      'origins': trustedSites.toList(),
    });
  }

  Future<void> unbindScriptCallback(String label) {
    _router.bindings.remove(label);
    return _router.synchronize('unbind', label);
  }

  /// Installs or replaces a named script for subsequent documents.
  Future<void> installInjection(
    String label,
    String program, {
    ElementInjectionPhase phase = ElementInjectionPhase.documentStart,
    bool topFrameOnly = true,
  }) {
    if (label.isEmpty) throw ArgumentError.value(label, 'name');
    final envelope = <String, Object?>{
      'name': label,
      'source': program,
      'start': phase == ElementInjectionPhase.documentStart,
      'mainFrameOnly': topFrameOnly,
    };
    _router.injections[label] = envelope;
    return _router.synchronize('install', envelope);
  }

  Future<void> uninstallInjection(String label) {
    _router.injections.remove(label);
    return _router.synchronize('uninstall', label);
  }

  set onNavigationStarted(void Function(Uri?)? listener) =>
      _router.started = listener;
  set onNavigationFinished(void Function(Uri?)? listener) =>
      _router.finished = listener;
  set onNavigationFailed(void Function(Uri?, String)? listener) =>
      _router.failed = listener;

  /// Handles network loss during navigation. Defaults to onNavigationFailed.
  set onConnectionLost(void Function(Uri?, String)? listener) =>
      _router.connectionLost = listener;
  set onHttpFailure(void Function(Uri, int, bool)? listener) =>
      _router.statusFailure = listener;
}
