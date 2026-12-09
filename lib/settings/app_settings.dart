import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';

import '../core/model/editor_project.dart';
import '../core/model/frame_style.dart';
import '../core/motion/motion_presets.dart';
import '../data/library.dart';

/// App-wide preferences.
class AppSettings extends ChangeNotifier {
  AppSettings._();
  static final AppSettings instance = AppSettings._();

  ThemeMode themeMode = ThemeMode.system;

  /// Locale code such as 'pt-BR', or null to follow the phone.
  String? localeCode;
  bool autoAddZooms = true;
  bool connectZooms = true;
  MotionPresetId motionPreset = MotionPresetId.focused;
  String? defaultDeviceFrame;
  LibrarySort librarySort = LibrarySort.newest;

  /// Saved custom backgrounds (up to 50 of each).
  List<String> customColors = [];
  List<String> customGradients = [];
  List<String> customWallpapers = [];

  // Recording options.
  bool mic = true;
  bool webcam = false;
  int fps = 30;
  int maxEdge = 1920;
  int countdown = 3;

  /// Successful exports, and how often / when we last asked for a Play rating.
  int exportsDone = 0;
  int ratePrompts = 0;
  int lastRatePromptMs = 0;

  bool _loaded = false;

  Future<File> _file() async =>
      File('${(await getApplicationDocumentsDirectory()).path}/app_settings.json');

  Future<void> load() async {
    if (_loaded) return;
    _loaded = true;
    try {
      final m = jsonDecode(await (await _file()).readAsString()) as Map;
      themeMode = ThemeMode.values.asNameMap()[m['themeMode']] ?? ThemeMode.system;
      localeCode = m['locale'] as String?;
      autoAddZooms = m['autoAddZooms'] != false;
      connectZooms = m['connectZooms'] != false;
      motionPreset = MotionPresetId.values.asNameMap()[m['motionPreset']] ?? MotionPresetId.focused;
      defaultDeviceFrame = m['defaultDeviceFrame'] as String?;
      librarySort = LibrarySort.values.asNameMap()[m['librarySort']] ?? LibrarySort.newest;
      List<String> list(String k) => (m[k] is List ? (m[k] as List).whereType<String>().toList() : <String>[]);
      customColors = list('customColors');
      customGradients = list('customGradients');
      customWallpapers = list('customWallpapers');
      mic = m['mic'] != false;
      webcam = m['webcam'] == true;
      fps = m['fps'] is int ? m['fps'] as int : 30;
      maxEdge = m['maxEdge'] is int ? m['maxEdge'] as int : 1920;
      countdown = m['countdown'] is int ? m['countdown'] as int : 3;
      exportsDone = m['exportsDone'] is int ? m['exportsDone'] as int : 0;
      ratePrompts = m['ratePrompts'] is int ? m['ratePrompts'] as int : 0;
      lastRatePromptMs = m['lastRatePromptMs'] is int ? m['lastRatePromptMs'] as int : 0;
    } catch (_) {
      // First launch or unreadable file: keep defaults.
    }
    notifyListeners();
  }

  Future<void> update(void Function(AppSettings s) change) async {
    change(this);
    notifyListeners();
    await (await _file()).writeAsString(jsonEncode({
      'themeMode': themeMode.name,
      'locale': localeCode,
      'autoAddZooms': autoAddZooms,
      'connectZooms': connectZooms,
      'motionPreset': motionPreset.name,
      'defaultDeviceFrame': defaultDeviceFrame,
      'librarySort': librarySort.name,
      'customColors': customColors,
      'customGradients': customGradients,
      'customWallpapers': customWallpapers,
      'mic': mic,
      'webcam': webcam,
      'fps': fps,
      'maxEdge': maxEdge,
      'countdown': countdown,
      'exportsDone': exportsDone,
      'ratePrompts': ratePrompts,
      'lastRatePromptMs': lastRatePromptMs,
    }));
  }

  /// Adds to the front of a saved list, without duplicates, keeping 50.
  static List<String> remember(List<String> list, String value) =>
      [value, ...list.where((v) => v != value)].take(50).toList();

  /// Starting look for new projects.
  EditorState projectDefaults() => EditorState(
        padding: const FramePadding.all(defaultFreshPadding),
        borderRadius: 4,
        connectZooms: connectZooms,
        deviceFrame: defaultDeviceFrame,
      ).withMotionPreset(motionPreset);
}
