import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

/// A bundled wallpaper listed in `assets/wallpapers/index.json`.
class BuiltInWallpaper {
  const BuiltInWallpaper(this.file, this.label, this.isVideo);
  final String file;
  final String label;
  final bool isVideo;

  String get asset => 'assets/wallpapers/$file';
}

class Wallpapers {
  Wallpapers._();
  static final Wallpapers instance = Wallpapers._();

  List<BuiltInWallpaper>? _list;

  Future<List<BuiltInWallpaper>> list() async {
    if (_list != null) return _list!;
    try {
      final raw = jsonDecode(await rootBundle.loadString('assets/wallpapers/index.json')) as List;
      _list = [
        for (final e in raw.whereType<Map>())
          BuiltInWallpaper(
            e['file'] as String,
            e['label'] as String? ?? '',
            RegExp(r'\.(mp4|webm|mov)$', caseSensitive: false).hasMatch(e['file'] as String),
          ),
      ];
    } catch (_) {
      _list = const [];
    }
    return _list!;
  }

  /// Copies the asset to app storage (the exporter needs a real file) and returns its path.
  Future<String> materialize(BuiltInWallpaper w) async {
    final dir = Directory('${(await getApplicationDocumentsDirectory()).path}/wallpapers');
    await dir.create(recursive: true);
    final out = File('${dir.path}/${w.file}');
    if (!await out.exists()) {
      final data = await rootBundle.load(w.asset);
      await out.writeAsBytes(data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes), flush: true);
    }
    return out.path;
  }

  /// Copies a user-picked file into app storage.
  Future<String> importFile(String path) async {
    final dir = Directory('${(await getApplicationDocumentsDirectory()).path}/backgrounds');
    await dir.create(recursive: true);
    final name = path.split(Platform.pathSeparator).last.split('/').last;
    final dest = '${dir.path}/${DateTime.now().millisecondsSinceEpoch}-$name';
    await File(path).copy(dest);
    return dest;
  }
}
