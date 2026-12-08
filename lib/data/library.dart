import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:path_provider/path_provider.dart';

import '../core/model/editor_project.dart';
import '../core/model/overlay_settings.dart';
import '../settings/app_settings.dart';
import '../core/model/touch_telemetry.dart';
import '../core/motion/zoom_suggestions.dart';
import '../platform/native_bridge.dart';

/// One recording on disk: `recordings/<id>/video.mp4` plus sidecars
/// (`video.mp4.cursor.json`, `video.mp4.thumb.jpg`, `project.tapcast`).
class LibraryItem {
  LibraryItem(this.directory, {this.name = '', this.sizeBytes = 0, this.deletedAt});
  final Directory directory;

  /// Project name ('' until renamed), file size, and when it went to the trash.
  final String name;
  final int sizeBytes;
  final DateTime? deletedAt;

  String get id => directory.uri.pathSegments.where((s) => s.isNotEmpty).last;
  String get videoPath => '${directory.path}/video.mp4';
  String get thumbnailPath => '$videoPath.thumb.jpg';
  String get projectPath => '${directory.path}/project.$projectFileExtension';
  String get telemetryPath => telemetryPathForVideo(videoPath);
  String get exportsDir => '${directory.path}/exports';
  String get webcamPath => '$videoPath.webcam.mp4';
  String get webcamMetaPath => '$videoPath.webcam.json';
  String get metaPath => '$videoPath.meta.json';

  DateTime get created => DateTime.fromMillisecondsSinceEpoch(int.tryParse(id) ?? 0);
  bool get hasThumbnail => File(thumbnailPath).existsSync();
  bool get hasVideo => File(videoPath).existsSync();

  /// Days until a trashed recording is removed for good.
  int get daysLeft => deletedAt == null
      ? Library.trashDays
      : (Library.trashDays - DateTime.now().difference(deletedAt!).inDays).clamp(0, Library.trashDays);

  @override
  bool operator ==(Object other) => other is LibraryItem && other.directory.path == directory.path;

  @override
  int get hashCode => directory.path.hashCode;
}

enum LibrarySort { newest, oldest, largest, smallest, name }

class Library {
  Library._();
  static final Library instance = Library._();

  /// Trashed recordings are kept this long, like Edits and the gallery.
  static const trashDays = 30;

  Directory? _root;

  Future<Directory> root() async {
    if (_root != null) return _root!;
    final docs = await getApplicationDocumentsDirectory();
    _root = Directory('${docs.path}/recordings');
    await _root!.create(recursive: true);
    return _root!;
  }

  Future<Directory> _trashRoot() async {
    final dir = Directory('${(await root()).path}/.trash');
    await dir.create(recursive: true);
    return dir;
  }

  static Future<String> _readName(Directory dir) async {
    try {
      final file = File('${dir.path}/project.$projectFileExtension');
      if (!await file.exists()) return '';
      final m = jsonDecode(await file.readAsString());
      return m is Map && m['name'] is String ? m['name'] as String : '';
    } catch (_) {
      return '';
    }
  }

  Future<LibraryItem> _load(Directory dir, {DateTime? deletedAt}) async {
    final video = File('${dir.path}/video.mp4');
    return LibraryItem(
      dir,
      name: await _readName(dir),
      sizeBytes: await video.exists() ? await video.length() : 0,
      deletedAt: deletedAt,
    );
  }

  static List<LibraryItem> sorted(List<LibraryItem> items, LibrarySort sort) {
    final out = [...items];
    switch (sort) {
      case LibrarySort.newest:
        out.sort((a, b) => b.created.compareTo(a.created));
      case LibrarySort.oldest:
        out.sort((a, b) => a.created.compareTo(b.created));
      case LibrarySort.largest:
        out.sort((a, b) => b.sizeBytes.compareTo(a.sizeBytes));
      case LibrarySort.smallest:
        out.sort((a, b) => a.sizeBytes.compareTo(b.sizeBytes));
      case LibrarySort.name:
        out.sort((a, b) => (a.name.isEmpty ? '￿' : a.name.toLowerCase())
            .compareTo(b.name.isEmpty ? '￿' : b.name.toLowerCase()));
    }
    return out;
  }

  Future<List<LibraryItem>> list() async {
    final dir = await root();
    final items = <LibraryItem>[];
    await for (final entity in dir.list()) {
      if (entity is! Directory || entity.uri.pathSegments.where((s) => s.isNotEmpty).last.startsWith('.')) continue;
      final probe = LibraryItem(entity);
      // A recording only joins Recents once it is finished: the recorder writes
      // the thumbnail when it stops, imports get one when copied in.
      if (probe.hasVideo && (probe.hasThumbnail || File(probe.projectPath).existsSync())) {
        items.add(await _load(entity));
      }
    }
    items.sort((a, b) => b.created.compareTo(a.created));
    return items;
  }

  /// Trashed recordings, most recently deleted first. Expired ones are purged.
  Future<List<LibraryItem>> listTrash() async {
    final trash = await _trashRoot();
    final items = <LibraryItem>[];
    await for (final entity in trash.list()) {
      if (entity is! Directory) continue;
      DateTime deletedAt;
      try {
        deletedAt = DateTime.parse(await File('${entity.path}/.deleted').readAsString());
      } catch (_) {
        deletedAt = DateTime.now();
      }
      if (DateTime.now().difference(deletedAt).inDays >= trashDays) {
        await entity.delete(recursive: true);
        continue;
      }
      items.add(await _load(entity, deletedAt: deletedAt));
    }
    items.sort((a, b) => b.deletedAt!.compareTo(a.deletedAt!));
    return items;
  }

  Future<void> moveToTrash(Iterable<LibraryItem> items) async {
    final trash = await _trashRoot();
    for (final item in items) {
      if (!await item.directory.exists()) continue;
      final moved = await item.directory.rename('${trash.path}/${item.id}');
      await File('${moved.path}/.deleted').writeAsString(DateTime.now().toIso8601String());
    }
  }

  Future<void> restore(Iterable<LibraryItem> items) async {
    final dir = await root();
    for (final item in items) {
      if (!await item.directory.exists()) continue;
      final back = await item.directory.rename('${dir.path}/${item.id}');
      final marker = File('${back.path}/.deleted');
      if (await marker.exists()) await marker.delete();
    }
  }

  Future<void> deleteForever(Iterable<LibraryItem> items) async {
    for (final item in items) {
      if (await item.directory.exists()) await item.directory.delete(recursive: true);
    }
  }

  /// A fresh folder for a recording that is about to start.
  Future<LibraryItem> allocate() async {
    final dir = await root();
    var id = DateTime.now().millisecondsSinceEpoch;
    while (Directory('${dir.path}/$id').existsSync()) {
      id += 1;
    }
    final folder = Directory('${dir.path}/$id');
    await folder.create(recursive: true);
    return LibraryItem(folder);
  }

  /// Copies a video from elsewhere (e.g. the gallery) into the library.
  Future<LibraryItem> importVideo(String sourcePath) async {
    final item = await allocate();
    await File(sourcePath).copy(item.videoPath);
    try {
      await NativeBridge.instance.writeThumbnail(item.videoPath, item.thumbnailPath);
    } catch (_) {}
    return item;
  }

  Future<void> delete(LibraryItem item) async {
    if (await item.directory.exists()) await item.directory.delete(recursive: true);
  }

  Future<void> discardEmpty(String videoPath) async {
    final dir = File(videoPath).parent;
    if (!File(videoPath).existsSync() && await dir.exists()) {
      await dir.delete(recursive: true);
    }
  }

  /// Opens the saved project, or creates one. A new project gets automatic
  /// zooms from its tap data.
  Future<(EditorProject, VideoInfo)> openProject(LibraryItem item) async {
    final info = await NativeBridge.instance.probeVideo(item.videoPath);
    final file = File(item.projectPath);
    if (await file.exists()) {
      final project = EditorProject.decode(await file.readAsString());
      if (project != null && project.videoPath == item.videoPath) return (project, info);
    }

    final settings = AppSettings.instance;
    // Status/navigation bar sizes saved by the recorder (absent for imported videos).
    var statusFrac = 0.0;
    var navFrac = 0.0;
    try {
      final meta = jsonDecode(await File(item.metaPath).readAsString()) as Map;
      final screenH = (meta['screenHeight'] as num).toDouble();
      if (screenH > 0) {
        statusFrac = (meta['statusBarPx'] as num).toDouble() / screenH;
        navFrac = (meta['navBarPx'] as num).toDouble() / screenH;
      }
    } catch (_) {}
    var project = EditorProject.create(
      projectId: item.id,
      videoPath: item.videoPath,
      durationMs: info.durationMs,
      width: info.width,
      height: info.height,
      defaults: settings.projectDefaults(),
      statusBarFrac: statusFrac,
      navBarFrac: navFrac,
    ).withGuessedBars();
    // A front-camera recording made alongside the screen becomes the webcam bubble.
    if (File(item.webcamPath).existsSync()) {
      var offset = 0;
      try {
        final meta = jsonDecode(await File(item.webcamMetaPath).readAsString()) as Map;
        offset = (meta['offsetMs'] as num).round();
      } catch (_) {}
      project = project.copyWith(
        editor: project.editor.copyWith(
          webcam: WebcamSettings(enabled: true, sourcePath: item.webcamPath, timeOffsetMs: -offset),
        ),
      );
    }
    final telemetry = await loadTelemetry(item);
    if (telemetry.isNotEmpty && settings.autoAddZooms) {
      var zooms = buildManualMarkerZooms(telemetry, info.durationMs);
      if (zooms.isEmpty) {
        final result = buildTapZoomSuggestions(
          telemetry: telemetry,
          totalMs: info.durationMs,
          clips: project.editor.clipRegions,
          motion: project.editor.zoomTiming,
        );
        zooms = result.suggestions;
      }
      final random = Random();
      project = project.copyWith(
        editor: project.editor.copyWith(zoomRegions: [
          for (final z in zooms) suggestionToRegion(z, 'zoom-${random.nextInt(1 << 32)}'),
        ]),
      );
    }
    await save(item, project);
    return (project, info);
  }

  Future<List<TouchSample>> loadTelemetry(LibraryItem item) async {
    final file = File(item.telemetryPath);
    if (!await file.exists()) return const [];
    return decodeTouchTelemetry(await file.readAsString());
  }

  /// Atomic save: write a temp file, then rename over the old one.
  Future<void> save(LibraryItem item, EditorProject project) async {
    final temp = File('${item.projectPath}.tmp');
    await temp.writeAsString(project.encode(), flush: true);
    await temp.rename(item.projectPath);
  }
}
