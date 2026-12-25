import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'element_web.dart';

void main() => runApp(const LVElements());

class LVElements extends StatefulWidget {
  const LVElements({super.key});

  @override
  State<LVElements> createState() => _LVElementsState();
}

class _LVElementsState extends State<LVElements> {
  static const _appearance = MethodChannel('lv_elements/appearance');
  ThemeMode _mode = ThemeMode.dark;

  @override
  void initState() {
    super.initState();
    _appearance.setMethodCallHandler((call) async {
      if (!mounted || call.method != 'setTheme') return;
      final next = switch (call.arguments) {
        'system' => ThemeMode.system,
        'light' => ThemeMode.light,
        _ => ThemeMode.dark,
      };
      if (next != _mode) setState(() => _mode = next);
    });
  }

  @override
  void dispose() {
    _appearance.setMethodCallHandler(null);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'LV Elements',
    debugShowCheckedModeBanner: false,
    themeMode: _mode,
    theme: ThemeData.light(),
    darkTheme: ThemeData.dark(),
    home: Builder(
      builder: (context) {
        final background = Theme.of(context).brightness == Brightness.dark
            ? const Color(0xff090d18)
            : const Color(0xfff2f4fa);
        return ElementWebPanel(
          bundledPage: 'assets/web/index.html',
          dayCanvas: background,
          nightCanvas: background,
          options: const ElementWebOptions(
            constrainToBundle: true,
            ephemeralSession: true,
            previewLinks: false,
            swipeNavigation: false,
          ),
        );
      },
    ),
  );
}
