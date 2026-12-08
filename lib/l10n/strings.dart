import 'dart:convert';
import 'dart:ui';

import 'package:flutter/services.dart';

/// Locales shipped.
const Map<String, String> supportedLocales = {
  'en': 'English',
  'es': 'Español',
  'fr': 'Français',
  'de': 'Deutsch',
  'it': 'Italiano',
  'nl': 'Nederlands',
  'ko': '한국어',
  'ja': '日本語',
  'pt-BR': 'Português (Brasil)',
  'vi': 'Tiếng Việt',
  'zh-CN': '简体中文',
  'zh-TW': '繁體中文',
  'tr': 'Türkçe',
};

Locale localeFromCode(String code) {
  final parts = code.split('-');
  return parts.length > 1 ? Locale(parts[0], parts[1]) : Locale(parts[0]);
}

/// Picks the best supported locale for the phone's language list.
String resolveLocaleCode(List<Locale> device) {
  for (final l in device) {
    final full = l.countryCode == null ? l.languageCode : '${l.languageCode}-${l.countryCode}';
    if (supportedLocales.containsKey(full)) return full;
    if (l.languageCode == 'zh') {
      final traditional = l.scriptCode == 'Hant' || ['TW', 'HK', 'MO'].contains(l.countryCode);
      return traditional ? 'zh-TW' : 'zh-CN';
    }
    if (l.languageCode == 'pt') return 'pt-BR';
    if (supportedLocales.containsKey(l.languageCode)) return l.languageCode;
  }
  return 'en';
}

/// Translations live in `assets/l10n/<code>.json` as flat `key: text` maps.
/// English is written inline at each call site and used as the fallback.
class Strings {
  Strings._();
  static final Strings instance = Strings._();

  String code = 'en';
  Map<String, String> _table = const {};

  Future<void> load(String localeCode) async {
    code = localeCode;
    if (localeCode == 'en') {
      _table = const {};
      return;
    }
    try {
      final raw = await rootBundle.loadString('assets/l10n/$localeCode.json');
      _table = Map<String, String>.from(jsonDecode(raw) as Map);
    } catch (_) {
      _table = const {};
    }
  }

  String lookup(String key, String english, Map<String, Object?>? args) {
    var text = _table[key] ?? english;
    if (args != null) {
      args.forEach((k, v) => text = text.replaceAll('{$k}', '$v'));
    }
    return text;
  }
}

/// Translate: `tr('home.record', 'Record screen')`, with `{name}` placeholders.
String tr(String key, String english, [Map<String, Object?>? args]) =>
    Strings.instance.lookup(key, english, args);
