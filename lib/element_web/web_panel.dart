import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'element_web.dart';

/// Self-contained viewer with optional local fallback. No endpoint is built in.
/// Supply a new key to replace the initial source or WKWebView configuration.
class ElementWebPanel extends StatefulWidget {
  const ElementWebPanel({
    super.key,
    this.initialUri,
    this.bundledPage,
    this.options,
    this.respectInsets = true,
    this.dayCanvas,
    this.nightCanvas,
    this.returnHosts = const {},
    this.onSessionReady,
  }) : assert(initialUri != null || bundledPage != null);

  final Uri? initialUri;
  final String? bundledPage;
  final ElementWebOptions? options;
  final bool respectInsets;
  final Color? dayCanvas;
  final Color? nightCanvas;
  final Set<String> returnHosts;
  final FutureOr<void> Function(ElementWebSession session)? onSessionReady;

  @override
  State<ElementWebPanel> createState() => _ElementWebPanelState();
}

enum _PageIssue { disconnected, remote, resource }

class _ElementWebPanelState extends State<ElementWebPanel> {
  late final ElementWebSession _session;
  bool _usingBundle = false;
  bool _isWaiting = true;
  bool _lastBusy = false;
  Timer? _settle;
  _PageIssue? _issue;

  @override
  void initState() {
    super.initState();
    _session = ElementWebSession(
      options:
          widget.options ??
          ElementWebOptions(
            constrainToBundle: widget.bundledPage != null,
            permitSecureLinks: widget.initialUri != null,
            previewLinks: false,
          ),
    );
    _session.onNavigationStarted = (_) => _begin();
    _session.onNavigationFinished = (_) => _end();
    _session.onNavigationFailed = (_, _) => _report(_PageIssue.remote);
    _session.onConnectionLost = (_, _) => _report(_PageIssue.disconnected);
    _session.onHttpFailure = (_, _, topLevel) {
      if (topLevel) _report(_PageIssue.remote);
    };
    _session.addListener(_ready);
  }

  Future<void> _ready() async {
    if (!_session.value.isAttached) return;
    _session.removeListener(_ready);
    _session.addListener(_observeProgress);
    try {
      await widget.onSessionReady?.call(_session);
      if (mounted) await _openResource(widget.initialUri == null);
    } on Exception {
      _report(_PageIssue.remote);
    }
  }

  void _observeProgress() {
    final busy = _session.value.isBusy;
    if (_lastBusy == busy) return;
    _lastBusy = busy;
    if (busy) {
      _begin();
    } else {
      _end();
    }
  }

  void _begin() {
    _settle?.cancel();
    if (mounted && !_isWaiting && _issue == null) {
      setState(() => _isWaiting = true);
    }
  }

  void _end() {
    _settle?.cancel();
    if (!mounted || !_isWaiting) return;
    // Keep the spinner stable over short redirect chains.
    _settle = Timer(
      _usingBundle ? Duration.zero : const Duration(milliseconds: 300),
      () {
        if (mounted) setState(() => _isWaiting = false);
      },
    );
  }

  void _report(_PageIssue reason) {
    _settle?.cancel();
    if (!mounted) return;
    setState(() {
      _isWaiting = false;
      _issue = _usingBundle ? _PageIssue.resource : reason;
    });
  }

  Future<void> _openResource(bool preferBundle) async {
    _settle?.cancel();
    setState(() {
      _usingBundle = preferBundle;
      _isWaiting = true;
      _issue = null;
    });
    try {
      if (preferBundle) {
        final asset = widget.bundledPage;
        if (asset == null) return _report(_PageIssue.resource);
        await _session.openAsset(asset);
      } else {
        final target = widget.initialUri;
        if (target == null) return _report(_PageIssue.remote);
        await _session.openUri(target);
      }
    } on PlatformException {
      _report(_PageIssue.remote);
    } on ArgumentError {
      _report(_PageIssue.remote);
    }
  }

  bool _showsReturn(String rawLocation) {
    final destination = Uri.tryParse(rawLocation);
    return !_usingBundle &&
        destination != null &&
        destination.scheme == 'https' &&
        destination.userInfo.isEmpty &&
        widget.returnHosts.contains(destination.host);
  }

  @override
  Widget build(BuildContext context) {
    final night = MediaQuery.platformBrightnessOf(context) == Brightness.dark;
    final canvas =
        (night ? widget.nightCanvas : widget.dayCanvas) ??
        Theme.of(context).colorScheme.surface;
    final safe = widget.respectInsets || _usingBundle;
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: ThemeData.estimateBrightnessForColor(canvas) == Brightness.dark
          ? SystemUiOverlayStyle.light
          : SystemUiOverlayStyle.dark,
      child: ColoredBox(
        color: canvas,
        child: Stack(
          fit: StackFit.expand,
          children: [
            SafeArea(
              left: safe,
              top: safe,
              right: safe,
              bottom: safe,
              child: ElementWebSurface(session: _session),
            ),
            if (_issue case final problem?)
              _recovery(problem, canvas)
            else if (widget.returnHosts.isNotEmpty)
              Positioned(
                top: 8,
                left: 8,
                child: ValueListenableBuilder<ElementPageSnapshot>(
                  valueListenable: _session,
                  builder: (_, snapshot, _) => _showsReturn(snapshot.location)
                      ? SafeArea(
                          child: Material(
                            shape: const CircleBorder(),
                            elevation: 3,
                            child: IconButton(
                              tooltip: 'Back',
                              icon: const Icon(
                                Icons.arrow_back_ios_new_rounded,
                              ),
                              onPressed: snapshot.hasPrevious
                                  ? _session.previousPage
                                  : null,
                            ),
                          ),
                        )
                      : const SizedBox.shrink(),
                ),
              ),
            if (_isWaiting && _issue == null)
              const IgnorePointer(
                child: Center(
                  child: CircularProgressIndicator(semanticsLabel: 'Loading'),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _recovery(_PageIssue problem, Color canvas) {
    return ColoredBox(
      color: canvas,
      child: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  problem == _PageIssue.disconnected
                      ? Icons.wifi_off_rounded
                      : Icons.error_outline_rounded,
                  size: 44,
                ),
                const SizedBox(height: 12),
                Text(
                  switch (problem) {
                    _PageIssue.resource =>
                      'Could not open the local page',
                    _PageIssue.remote => 'Could not load the page',
                    _PageIssue.disconnected => 'You are offline',
                  },
                  textAlign: TextAlign.center,
                  style: Theme.of(context).textTheme.titleLarge,
                ),
                const SizedBox(height: 16),
                FilledButton(
                  onPressed: () => _openResource(_usingBundle),
                  child: const Text('Try again'),
                ),
                if (widget.initialUri != null && widget.bundledPage != null)
                  TextButton(
                    onPressed: () => _openResource(!_usingBundle),
                    child: Text(
                      _usingBundle ? 'Go online' : 'Continue offline',
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  @override
  void dispose() {
    _settle?.cancel();
    _session.dispose();
    super.dispose();
  }
}
