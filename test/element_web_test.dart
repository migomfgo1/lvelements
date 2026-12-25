import 'package:lv_elements/element_web.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('address bar resolves bare hosts and rejects non-web input', () {
    expect(
      parseElementAddress(' example.org/a ')?.toString(),
      'https://example.org/a',
    );
    expect(parseElementAddress('http://localhost:9000')?.port, 9000);
    for (final invalid in [
      '',
      'test',
      'bad name',
      'file:///tmp/x',
      'data:text/plain,x',
      'https://example.org:65536',
    ]) {
      expect(parseElementAddress(invalid), isNull, reason: invalid);
    }
  });

  test('unmounted sessions do not issue commands', () async {
    final session = ElementWebSession();
    addTearDown(session.dispose);
    expect(session.value.isAttached, isFalse);
    await expectLater(
      session.openUri(Uri.parse('https://example.org')),
      throwsStateError,
    );
    await expectLater(session.evaluateScript('1 + 1'), throwsStateError);
    await expectLater(
      session.openUri(Uri.parse('file:///')),
      throwsArgumentError,
    );
    await expectLater(
      session.openAsset('assets/web/../private.html'),
      throwsArgumentError,
    );
    await expectLater(
      session.showMarkup('', baseAddress: Uri.parse('data:,x')),
      throwsArgumentError,
    );
    expect(() => session.changeZoom(double.nan), throwsArgumentError);
  });

  test('script callbacks require explicit website origins', () async {
    final session = ElementWebSession();
    addTearDown(session.dispose);
    for (final invalid in [
      'https://example.org/path',
      'https://user@example.org',
      'file:///',
      'https://example.org/#hash',
    ]) {
      await expectLater(
        session.bindScriptCallback(
          'echo',
          trustedOrigins: {Uri.parse(invalid)},
          receiver: (_, _) => null,
        ),
        throwsArgumentError,
      );
    }
    await session.bindScriptCallback(
      'echo',
      trustedOrigins: {Uri.parse('https://example.org')},
      receiver: (_, values) => values.first,
    );
    await session.unbindScriptCallback('echo');
    await session.installInjection('sample', 'void 0');
    await session.uninstallInjection('sample');
  });

  test('request validation precedes opening the Flutter channel', () async {
    final session = ElementWebSession();
    addTearDown(session.dispose);
    final target = Uri.parse('https://example.org');
    await expectLater(
      session.sendRequest(target, verb: 'GET '),
      throwsArgumentError,
    );
    await expectLater(
      session.sendRequest(target, headerFields: {'Accept': 'a\nb'}),
      throwsArgumentError,
    );
  });

  test('panel policies and private browsing are opt-in', () {
    const defaults = ElementWebOptions();
    expect(defaults.permitSecureLinks, isFalse);
    expect(defaults.ephemeralSession, isFalse);
    expect(defaults.requirePlaybackGesture, isTrue);
    const panel = ElementWebPanel(bundledPage: 'assets/web/index.html');
    expect(panel.initialUri, isNull);
    const browser = ElementBrowser(
      options: ElementWebOptions(ephemeralSession: true),
    );
    expect(browser.options.ephemeralSession, isTrue);
  });

  testWidgets('tabs preserve the current view and release closed views', (
    tester,
  ) async {
    final views = _MockWebKit(tester);
    await tester.pumpWidget(const MaterialApp(home: ElementBrowser()));
    await tester.pumpAndSettle();
    final first = views.active.keys.single;
    final tabs = find.byKey(const ValueKey('element-web-tabs'));
    await tester.tap(tabs);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('element-web-add')));
    await tester.pumpAndSettle();
    expect(views.active.length, 2);
    expect(views.active.keys, contains(first));
    await tester.tap(tabs);
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Close tab').last);
    await tester.pumpAndSettle();
    expect(views.active.keys.single, first);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
    expect(views.active, isEmpty);
  });

  testWidgets('network failure offers retry and the bundled page', (
    tester,
  ) async {
    final views = _MockWebKit(tester);
    const asset = 'assets/web/index.html';
    await tester.pumpWidget(
      MaterialApp(
        home: ElementWebPanel(
          initialUri: Uri.parse('https://example.org'),
          bundledPage: asset,
        ),
      ),
    );
    await tester.pump();
    expect(views.commands.last.method, 'route.open');
    await views.emit('document.phase', {'kind': 'offline'});
    await tester.pumpAndSettle();
    expect(find.text('Try again'), findsOneWidget);
    await tester.tap(find.text('Continue offline'));
    await tester.pump();
    expect(views.commands.last.method, 'route.asset');
    expect(views.commands.last.arguments, asset);
    await views.emit('document.phase', {'kind': 'stop'});
    await tester.pumpAndSettle();
    expect(find.byType(CircularProgressIndicator), findsNothing);
    expect(find.text('Try again'), findsNothing);
  });
}

/// Simulate the iOS channel only. No network or platform view is needed.
class _MockWebKit {
  _MockWebKit(WidgetTester tester)
    : messenger = tester.binding.defaultBinaryMessenger {
    messenger.setMockMethodCallHandler(SystemChannels.platform_views, (
      call,
    ) async {
      if (call.method == 'create') {
        final args = call.arguments as Map;
        expect(args['viewType'], 'lv_elements/web_surface');
        final channel = MethodChannel("${args['viewType']}/${args['id']}");
        active[args['id'] as int] = channel;
        messenger.setMockMethodCallHandler(channel, (command) async {
          commands.add(command);
          if (command.method == 'session.snapshot') {
            return {
              'url': '',
              'title': '',
              'progress': 0.0,
              'canGoBack': false,
              'canGoForward': false,
              'isLoading': false,
            };
          }
          return null;
        });
      } else if (call.method == 'dispose') {
        active.remove(call.arguments);
      }
      return null;
    });
  }

  final TestDefaultBinaryMessenger messenger;
  final active = <int, MethodChannel>{};
  final commands = <MethodCall>[];

  Future<void> emit(String event, Map<String, Object> body) async {
    final channel = active.values.single;
    await messenger.handlePlatformMessage(
      channel.name,
      channel.codec.encodeMethodCall(MethodCall(event, body)),
      (_) {},
    );
  }
}
