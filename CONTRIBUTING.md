# Contributing to Tapcast

Thanks for helping make Tapcast better. Bug reports, translations, device
frames and code are all welcome.

## Reporting bugs

Open an [issue](https://github.com/WaliMedugu/tapcast/issues/new/choose) with
your phone model, Android version and Tapcast version (Settings → Version).
A short screen recording of the problem helps a lot; please make sure it shows
nothing private.

## Setting up

1. Install Flutter 3.47 or newer, the Android SDK and JDK 17.
2. `flutter pub get`
3. `flutter run` with an Android 10+ phone connected. Screen capture does not
   work in most emulators, so a real phone is best.

## Making a change

- Keep pull requests focused on one thing.
- Run `flutter analyze` and `flutter test` before pushing; CI runs both.
- Preview and export share the layout in `lib/render/scene.dart`. If you
  change how something looks, check it in both the editor and an exported MP4.
- Native code lives in `android/app/src/main/kotlin/dev/tapcast/tapcast/`.
  The exporter's shader is in `Exporter.kt`.

## Translations

UI text goes through `tr('key', 'English text')`. To add or update a language:

1. Run `python tool/extract_strings.py` to refresh `assets/l10n/en.source.json`.
2. Copy it to `assets/l10n/<code>.json` (for example `pl.json`) and translate
   the values. Keep `{placeholders}` as they are.
3. Add the locale to the list in `lib/l10n/strings.dart`.

## License

By contributing you agree that your contribution is licensed under the
[AGPL-3.0](LICENSE), the same licence as the project.
