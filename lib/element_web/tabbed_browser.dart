import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'element_web.dart';

/// Resolves addresses entered by the user. A bare host opens over HTTPS.
Uri? parseElementAddress(String rawInput) {
  final trimmedInput = rawInput.trim();
  if (trimmedInput.isEmpty ||
      RegExp(r'[\x00-\x1f\x7f\\]').hasMatch(trimmedInput)) {
    return null;
  }

  final schemeProvided = RegExp(r'^[A-Za-z][A-Za-z0-9+.-]*://')
      .hasMatch(trimmedInput);
  final normalizedUri = schemeProvided ? trimmedInput : 'https://$trimmedInput';
  final parsedUri = Uri.tryParse(normalizedUri);
  if (parsedUri == null || !{'https', 'http'}.contains(parsedUri.scheme)) {
    return null;
  }

  try {
    final hostname = Uri.decodeComponent(parsedUri.host);
    if (hostname.isEmpty ||
        RegExp(r'[\s/\\%?#@\x00-\x1f\x7f]').hasMatch(hostname)) {
      return null;
    }
    if (parsedUri.hasPort && (parsedUri.port < 1 || parsedUri.port > 65535)) {
      return null;
    }
    if (!schemeProvided &&
        (parsedUri.userInfo.isNotEmpty ||
            !(hostname == 'localhost' ||
                hostname.contains('.') ||
                hostname.contains(':')))) {
      return null;
    }
  } on FormatException {
    return null;
  }
  return parsedUri;
}

class ElementBrowser extends StatefulWidget {
  const ElementBrowser({super.key, this.options = const ElementWebOptions()});

  final ElementWebOptions options;

  @override
  State<ElementBrowser> createState() => _ElementBrowserState();
}

class _ElementBrowserState extends State<ElementBrowser> {
  final _sessions = <ElementWebSession>[];
  late ElementWebSession _currentSession;
  bool _showSwitcher = false;
  bool _searchVisible = false;
  bool? _lastMatch;
  final _searchField = TextEditingController();
  final _locationField = TextEditingController();
  final _locationFocus = FocusNode();
  String? _addressIssue;

  @override
  void initState() {
    super.initState();
    _currentSession = _createSession();
    _sessions.add(_currentSession);
    _locationFocus.addListener(_updateAddressFocus);
  }

  ElementWebSession _createSession([int? popupHandle]) {
    late final ElementWebSession browsingSession;
    browsingSession = ElementWebSession(
      options: widget.options,
      popupHandle: popupHandle,
      onPopupRequested: _appendSession,
      onWindowDismissed: () => _removeSession(browsingSession),
    )..addListener(_refreshLocationField);
    return browsingSession;
  }

  void _activateSession(ElementWebSession browsingSession) {
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() {
      _currentSession = browsingSession;
      _showSwitcher = false;
      _searchVisible = false;
      _lastMatch = null;
      _addressIssue = null;
      _searchField.clear();
      _locationField.text = browsingSession.value.location;
    });
  }

  void _appendSession([int? popupHandle]) {
    if (!mounted) return;
    final browsingSession = _createSession(popupHandle);
    _sessions.add(browsingSession);
    _activateSession(browsingSession);
  }

  void _removeSession(ElementWebSession browsingSession) {
    final position = _sessions.indexOf(browsingSession);
    if (!mounted || position == -1) return;
    final selectedBeforeRemoval = identical(browsingSession, _currentSession);
    browsingSession.removeListener(_refreshLocationField);
    _sessions.removeAt(position);
    if (_sessions.isEmpty) _sessions.add(_createSession());
    if (selectedBeforeRemoval) {
      _activateSession(_sessions[position == 0 ? 0 : position - 1]);
    } else {
      setState(() {});
    }
    // Let the platform-view widget detach its channel before releasing the owner.
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => browsingSession.dispose(),
    );
  }

  Future<void> _searchDocument({bool reverse = false}) async {
    final searchTerm = _searchField.text;
    final browsingSession = _currentSession;
    if (searchTerm.isEmpty) return;
    await _performAction(() async {
      final didMatch = await browsingSession.locateText(
        searchTerm,
        reverse: reverse,
      );
      if (mounted &&
          _searchVisible &&
          identical(browsingSession, _currentSession) &&
          searchTerm == _searchField.text) {
        setState(() => _lastMatch = didMatch);
      }
    });
  }

  Widget _sessionPicker() {
    return SafeArea(
      child: Column(
        children: [
          ListTile(
            title: const Text('Tabs'),
            leading: IconButton(
              tooltip: 'Back to page',
              icon: const Icon(Icons.arrow_back_rounded),
              onPressed: () => setState(() => _showSwitcher = false),
            ),
            trailing: IconButton(
              key: const ValueKey('element-web-add'),
              tooltip: 'New tab',
              icon: const Icon(Icons.add),
              onPressed: () => _appendSession(),
            ),
          ),
          Expanded(
            child: ListView.builder(
              itemCount: _sessions.length,
              itemBuilder: (context, position) {
                final browsingSession = _sessions[position];
                return ValueListenableBuilder<ElementPageSnapshot>(
                  valueListenable: browsingSession,
                  builder: (context, snapshot, _) => ListTile(
                    selected: identical(browsingSession, _currentSession),
                    title: Text(
                      snapshot.heading.isNotEmpty
                          ? snapshot.heading
                          : snapshot.location.isNotEmpty
                          ? snapshot.location
                          : 'New tab',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    subtitle:
                        snapshot.heading.isNotEmpty &&
                            snapshot.location.isNotEmpty
                        ? Text(
                            snapshot.location,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          )
                        : null,
                    onTap: () => _activateSession(browsingSession),
                    trailing: IconButton(
                      tooltip: 'Close tab',
                      icon: const Icon(Icons.close),
                      onPressed: () => _removeSession(browsingSession),
                    ),
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }

  void _refreshLocationField() {
    final location = _currentSession.value.location;
    if (!_locationFocus.hasFocus && _locationField.text != location) {
      _locationField.value = TextEditingValue(
        text: location,
        selection: TextSelection.collapsed(offset: location.length),
      );
    }
  }

  void _updateAddressFocus() {
    if (!_locationFocus.hasFocus) _refreshLocationField();
    setState(() => _addressIssue = null);
  }

  Future<void> _navigateInput(String typedAddress) async {
    final parsedUri = parseElementAddress(typedAddress);
    if (parsedUri == null) {
      _locationFocus.requestFocus();
      setState(
        () => _addressIssue = 'Enter a web address, such as example.com',
      );
      return;
    }
    if (!_currentSession.value.isAttached) {
      setState(() => _addressIssue = 'Please wait while the browser starts.');
      return;
    }
    _locationFocus.unfocus();
    await _performAction(() => _currentSession.openUri(parsedUri));
  }

  Future<void> _performAction(Future<void> Function() action) async {
    try {
      await action();
    } on PlatformException catch (failureText) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            failureText.message ?? 'Couldn’t complete this action.',
          ),
        ),
      );
    }
  }

  @override
  void dispose() {
    for (final browsingSession in _sessions) {
      browsingSession.removeListener(_refreshLocationField);
      browsingSession.dispose();
    }
    _searchField.dispose();
    _locationFocus.removeListener(_updateAddressFocus);
    _locationFocus.dispose();
    _locationField.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final appearance = Theme.of(context);
    final palette = appearance.colorScheme;
    return Scaffold(
      backgroundColor: palette.surface,
      body: Stack(
        fit: StackFit.expand,
        children: [
          Offstage(
            offstage: _showSwitcher,
            child: SafeArea(
              child: ValueListenableBuilder<ElementPageSnapshot>(
                valueListenable: _currentSession,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    for (final browsingSession in _sessions)
                      Offstage(
                        key: ObjectKey(browsingSession),
                        offstage: !identical(browsingSession, _currentSession),
                        child: ElementWebSurface(session: browsingSession),
                      ),
                  ],
                ),
                builder: (context, status, surface) {
                  final blank =
                      status.location.isEmpty &&
                      !status.isBusy &&
                      status.failureText == null;
                  final caption = status.heading.isNotEmpty
                      ? status.heading
                      : Uri.tryParse(status.location)?.host ?? '';
                  return Column(
                    children: [
                      Padding(
                        padding: const EdgeInsets.fromLTRB(12, 6, 12, 6),
                        child: TextField(
                          key: const ValueKey('element-web-address'),
                          controller: _locationField,
                          focusNode: _locationFocus,
                          keyboardType: TextInputType.url,
                          textInputAction: TextInputAction.go,
                          autocorrect: false,
                          enableSuggestions: false,
                          selectAllOnFocus: true,
                          onTapOutside: (_) => _locationFocus.unfocus(),
                          onEditingComplete: () {},
                          onSubmitted: _navigateInput,
                          onChanged: (_) {
                            if (_addressIssue != null) {
                              setState(() => _addressIssue = null);
                            }
                          },
                          decoration: InputDecoration(
                            hintText: 'Web address',
                            prefixIcon: const Icon(
                              Icons.language_rounded,
                              size: 20,
                            ),
                            errorText: _addressIssue,
                            filled: true,
                            fillColor: palette.surfaceContainerHigh,
                            border: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(14),
                              borderSide: BorderSide.none,
                            ),
                            contentPadding: const EdgeInsets.symmetric(
                              horizontal: 14,
                              vertical: 12,
                            ),
                            suffixIcon: _locationFocus.hasFocus
                                ? IconButton(
                                    tooltip: 'Go',
                                    onPressed: () =>
                                        _navigateInput(_locationField.text),
                                    icon: const Icon(
                                      Icons.arrow_forward_rounded,
                                    ),
                                  )
                                : null,
                          ),
                        ),
                      ),
                      if (_searchVisible)
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 12),
                          child: Row(
                            children: [
                              Expanded(
                                child: TextField(
                                  key: const ValueKey('element-web-find-query'),
                                  autofocus: true,
                                  controller: _searchField,
                                  textInputAction: TextInputAction.search,
                                  decoration: InputDecoration(
                                    hintText: 'Find on page',
                                    errorText: _lastMatch == false
                                        ? 'No matches'
                                        : null,
                                  ),
                                  onChanged: (_) {
                                    if (_lastMatch != null) {
                                      setState(() => _lastMatch = null);
                                    }
                                  },
                                  onSubmitted: (_) => _searchDocument(),
                                ),
                              ),
                              IconButton(
                                tooltip: 'Previous match',
                                icon: const Icon(Icons.expand_less),
                                onPressed: () => _searchDocument(reverse: true),
                              ),
                              IconButton(
                                tooltip: 'Next match',
                                icon: const Icon(Icons.expand_more),
                                onPressed: _searchDocument,
                              ),
                              IconButton(
                                tooltip: 'Close search',
                                icon: const Icon(Icons.close),
                                onPressed: () => setState(() {
                                  _searchVisible = false;
                                  _lastMatch = null;
                                }),
                              ),
                            ],
                          ),
                        ),
                      SizedBox(
                        height: 2,
                        child: status.isBusy
                            ? LinearProgressIndicator(
                                value: status.completionRatio > 0
                                    ? status.completionRatio
                                    : null,
                                semanticsLabel: 'Loading page',
                              )
                            : null,
                      ),
                      Expanded(
                        child: Stack(
                          fit: StackFit.expand,
                          children: [
                            ExcludeSemantics(
                              excluding: blank || status.failureText != null,
                              child: surface!,
                            ),
                            if (blank || status.failureText != null)
                              ColoredBox(
                                color: palette.surface,
                                child: Center(
                                  child: SingleChildScrollView(
                                    padding: const EdgeInsets.all(24),
                                    child: status.failureText != null
                                        ? Column(
                                            mainAxisSize: MainAxisSize.min,
                                            children: [
                                              Icon(
                                                Icons.link_off_rounded,
                                                size: 32,
                                                color: palette.onSurfaceVariant,
                                              ),
                                              const SizedBox(height: 12),
                                              Text(
                                                'Couldn’t load the page',
                                                textAlign: TextAlign.center,
                                                style: appearance
                                                    .textTheme
                                                    .titleLarge,
                                              ),
                                              const SizedBox(height: 8),
                                              Text(
                                                status.failureText!,
                                                textAlign: TextAlign.center,
                                                style: appearance
                                                    .textTheme
                                                    .bodyMedium,
                                              ),
                                              const SizedBox(height: 16),
                                              FilledButton(
                                                key: const ValueKey(
                                                  'element-web-retry',
                                                ),
                                                onPressed: () => _performAction(
                                                  _currentSession.refreshPage,
                                                ),
                                                child: const Text('Try again'),
                                              ),
                                            ],
                                          )
                                        : TextButton.icon(
                                            onPressed:
                                                _locationFocus.requestFocus,
                                            icon: const Icon(
                                              Icons.public_rounded,
                                            ),
                                            label: const Text(
                                              'Enter a web address',
                                            ),
                                          ),
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                      Divider(height: 1, color: palette.outlineVariant),
                      Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 2,
                        ),
                        child: Row(
                          children: [
                            IconButton(
                              key: const ValueKey('element-web-back'),
                              tooltip: 'Back',
                              onPressed: status.hasPrevious
                                  ? () => _performAction(
                                      _currentSession.previousPage,
                                    )
                                  : null,
                              icon: const Icon(
                                Icons.arrow_back_ios_new_rounded,
                                size: 20,
                              ),
                            ),
                            IconButton(
                              key: const ValueKey('element-web-forward'),
                              tooltip: 'Forward',
                              onPressed: status.hasNext
                                  ? () =>
                                        _performAction(_currentSession.nextPage)
                                  : null,
                              icon: const Icon(
                                Icons.arrow_forward_ios_rounded,
                                size: 20,
                              ),
                            ),
                            Expanded(
                              child: Padding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 8,
                                ),
                                child: Text(
                                  caption,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: appearance.textTheme.labelMedium
                                      ?.copyWith(
                                        color: palette.onSurfaceVariant,
                                      ),
                                ),
                              ),
                            ),
                            IconButton(
                              tooltip: 'Find on page',
                              icon: const Icon(Icons.search_rounded),
                              onPressed: blank
                                  ? null
                                  : () => setState(
                                      () => _searchVisible = !_searchVisible,
                                    ),
                            ),
                            IconButton(
                              key: const ValueKey('element-web-tabs'),
                              tooltip: 'Tabs (${_sessions.length})',
                              icon: const Icon(Icons.tab_rounded),
                              onPressed: () {
                                FocusManager.instance.primaryFocus?.unfocus();
                                setState(() => _showSwitcher = true);
                              },
                            ),
                            IconButton(
                              key: const ValueKey('element-web-reload'),
                              tooltip: status.isBusy ? 'Stop' : 'Reload',
                              onPressed: status.isBusy
                                  ? () => _performAction(
                                      _currentSession.cancelNavigation,
                                    )
                                  : blank
                                  ? null
                                  : () => _performAction(
                                      _currentSession.refreshPage,
                                    ),
                              icon: Icon(
                                status.isBusy
                                    ? Icons.close_rounded
                                    : Icons.refresh_rounded,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  );
                },
              ),
            ),
          ),
          if (_showSwitcher) _sessionPicker(),
        ],
      ),
    );
  }
}
