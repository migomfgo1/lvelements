import 'package:lv_elements/element_web.dart';
import 'package:lv_elements/main.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('Cold start loads only the packaged LV Elements atlas', (
    tester,
  ) async {
    final messenger = tester.binding.defaultBinaryMessenger;
    final requests = <MethodCall>[];
    messenger.setMockMethodCallHandler(SystemChannels.platform_views, (
      call,
    ) async {
      if (call.method != 'create') return null;
      final config = call.arguments as Map;
      expect(config['viewType'], 'lv_elements/web_surface');
      final channel = MethodChannel(
        "lv_elements/web_surface/${config['id']}",
      );
      messenger.setMockMethodCallHandler(channel, (command) async {
        if (command.method == 'session.snapshot') {
          return {
            'url': '',
            'title': '',
            'progress': 0,
            'canGoBack': false,
            'canGoForward': false,
            'isLoading': false,
          };
        }
        requests.add(command);
        return null;
      });
      return null;
    });
    await tester.pumpWidget(const LVElements());
    await tester.pump();
    final panel = tester.widget<ElementWebPanel>(find.byType(ElementWebPanel));
    expect(panel.initialUri, isNull);
    expect(panel.options!.constrainToBundle, isTrue);
    expect(panel.options!.permitSecureLinks, isFalse);
    expect(panel.options!.ephemeralSession, isTrue);
    expect(requests.single.method, 'route.asset');
    expect(requests.single.arguments, 'assets/web/index.html');
  });

  test('All atlas resources are packaged for offline use', () async {
    TestWidgetsFlutterBinding.ensureInitialized();
    final page = await rootBundle.loadString('assets/web/index.html');
    expect(page, contains('<title>LV Elements</title>'));
    for (final name in [
      'atlas.css',
      'atlas.js',
      'AtlasA.png',
      'AtlasB.png',
    ]) {
      expect(
        (await rootBundle.load('assets/web/$name')).lengthInBytes,
        greaterThan(0),
      );
    }
  });
}
