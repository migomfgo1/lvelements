# LV Elements

A private, offline atlas of fictional materials for iPhone and iPad. The English interface opens directly in a local WKWebView. The app needs no account or server.

## Development

Open the project root in Android Studio or open `ios/Runner.xcworkspace` in Xcode. Use Flutter and Xcode on macOS.

```sh
flutter pub get
flutter analyze
flutter test
flutter run
```

- `lib/main.dart` opens `assets/web/index.html` through `ElementWebPanel`. Web navigation is disabled for this screen.
- `assets/web/atlas.js` and `atlas.css` implement the catalog, collection, analytics, comparison, editor and profile.
- `ios/Runner/Atlas/AtlasModels.swift` defines the 18 built-in elements. Stable identifiers keep bookmarks intact across languages.
- `ios/Runner/Atlas/AtlasBridge.swift` limits native actions to the local main frame and presents the iOS photo picker.
- `ios/Runner/Atlas/AtlasStore.swift` keeps the journal and resized JPEGs in the protected, backup-excluded `Library/Application Support/ElementAtlas` folder. Removing an element leaves the original photo untouched. The reader supports previous category and appearance values.

## Verification

1. Open the catalog offline, search by world and bookmark a card.
2. Create an element with a photo already on the device. Restart and check Collection → Mine.
3. Choose a chart segment and a metric in Analytics. Compare two elements.
4. Edit your name, avatar and appearance. Use a disposable simulator to test the full data reset.

To build without signing, run `flutter build ios --release --no-codesign`. Choose your signing team and confirm the Runner bundle identifier before archiving.
