import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_localizations/flutter_localizations.dart';

import 'l10n/strings.dart';
import 'platform/native_bridge.dart';
import 'settings/app_settings.dart';
import 'ui/home_screen.dart';
import 'ui/theme/app_theme.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  LicenseRegistry.addLicense(() async* {
    yield LicenseEntryWithLineBreaks(['Figtree'], await rootBundle.loadString('assets/fonts/figtree/OFL.txt'));
  });
  NativeBridge.instance; // start listening for recorder events early
  await AppSettings.instance.load();
  await Strings.instance.load(_localeCode());
  runApp(const ProviderScope(child: TapcastApp()));
}

String _localeCode() =>
    AppSettings.instance.localeCode ?? resolveLocaleCode(WidgetsBinding.instance.platformDispatcher.locales);

class TapcastApp extends StatefulWidget {
  const TapcastApp({super.key});

  @override
  State<TapcastApp> createState() => _TapcastAppState();
}

class _TapcastAppState extends State<TapcastApp> {
  final settings = AppSettings.instance;
  String _loaded = Strings.instance.code;

  @override
  void initState() {
    super.initState();
    settings.addListener(_onSettings);
  }

  @override
  void dispose() {
    settings.removeListener(_onSettings);
    super.dispose();
  }

  Future<void> _onSettings() async {
    final code = _localeCode();
    if (code != _loaded) {
      await Strings.instance.load(code);
      _loaded = code;
    }
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      // Rebuild every screen with the new strings when the language changes.
      key: ValueKey(_loaded),
      title: 'Tapcast',
      debugShowCheckedModeBanner: false,
      themeMode: settings.themeMode,
      theme: buildTheme(Brightness.light),
      darkTheme: buildTheme(Brightness.dark),
      themeAnimationDuration: Motion.medium,
      locale: localeFromCode(_loaded),
      supportedLocales: [for (final code in supportedLocales.keys) localeFromCode(code)],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      home: const HomeScreen(),
    );
  }
}
