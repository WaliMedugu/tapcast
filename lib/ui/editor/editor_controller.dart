import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:video_player/video_player.dart';

import '../../core/model/clip_region.dart';
import '../../core/model/editor_project.dart';
import '../../core/model/frame_style.dart';
import '../../core/model/touch_telemetry.dart';
import '../../core/model/zoom_region.dart';
import '../../core/motion/motion_presets.dart';
import '../../core/motion/zoom_suggestions.dart';
import '../../data/library.dart';
import '../../platform/native_bridge.dart';
import '../../render/touch_track.dart';

/// What is selected: timeline items, or objects picked on the canvas.
/// Plays alongside the user's music instead of taking audio focus from it.
final _quietPlayback = VideoPlayerOptions(mixWithOthers: true);

enum Selection { none, zoom, clip, frame, webcam }

/// Holds the project being edited, undo/redo, selection and playback sync
/// (main video, webcam and video background players).
class EditorController extends ChangeNotifier {
  EditorController(this.item, this._project, this.info, this.telemetry)
      : video = VideoPlayerController.file(File(item.videoPath), videoPlayerOptions: _quietPlayback);

  final LibraryItem item;
  final VideoInfo info;
  final List<TouchSample> telemetry;
  final VideoPlayerController video;
  VideoPlayerController? webcamVideo;
  VideoInfo? webcamInfo;
  VideoPlayerController? backgroundVideo;
  String? _backgroundVideoPath;

  EditorProject _project;
  EditorProject get project => _project;
  EditorState get editor => _project.editor;
  int get durationMs => _project.timelineDurationMs;

  List<TapEvent> _taps = const [];
  List<ClipRegion>? _tapsFor;

  /// Taps on the edited timeline (recomputed when clips change).
  List<TapEvent> get taps {
    if (!identical(_tapsFor, editor.clipRegions)) {
      _taps = buildTapEvents(telemetry, editor.clipRegions);
      _tapsFor = editor.clipRegions;
    }
    return _taps;
  }

  final List<EditorState> _undo = [];
  final List<EditorState> _redo = [];
  bool get canUndo => _undo.isNotEmpty;
  bool get canRedo => _redo.isNotEmpty;

  Selection selection = Selection.none;
  String? selectedId;

  /// Playhead on the edited timeline, updated every frame while playing.
  final ValueNotifier<double> timelineMs = ValueNotifier(0);
  bool playing = false;
  bool ready = false;
  Timer? _saveTimer;
  bool _seeking = false;
  ClipRegion? _audioClip;

  /// Status bar icons light (true) or dark, judged from the recording's top edge.
  bool autoStatusLight = true;

  /// The app's top colour across the recording (from the film strip), for the
  /// phone status bar backdrop in the preview. Index = position in the source.
  List<ui.Color> statusColors = const [];

  ui.Color statusColorAt(double timelineMs) {
    if (statusColors.isEmpty || info.durationMs <= 0) return const ui.Color(0xFF000000);
    final source = mapTimelineToSource(timelineMs, editor.clipRegions);
    final i = (source / info.durationMs * statusColors.length).floor().clamp(0, statusColors.length - 1);
    return statusColors[i];
  }

  static Future<EditorController> open(LibraryItem item) async {
    final (project, info) = await Library.instance.openProject(item);
    final telemetry = await Library.instance.loadTelemetry(item);
    final controller = EditorController(item, project, info, telemetry);
    await controller.video.initialize();
    await controller.video.setLooping(false);
    await controller._syncWebcam();
    await controller._syncBackgroundVideo();
    await controller._judgeStatusColour();
    unawaited(controller._loadStatusColours());
    controller.ready = true;
    await controller._seekSource(0);
    return controller;
  }

  bool _disposed = false;

  @override
  void notifyListeners() {
    if (!_disposed) super.notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _saveTimer?.cancel();
    unawaited(Library.instance.save(item, _project));
    video.dispose();
    webcamVideo?.dispose();
    backgroundVideo?.dispose();
    timelineMs.dispose();
    super.dispose();
  }

  // ---------------------------------------------------------------- side media

  /// Averages the top rows under the status bar in each film-strip frame.
  Future<void> _loadStatusColours() async {
    final frames = await NativeBridge.instance.filmstrip(item.videoPath, '${item.directory.path}/strip', 24);
    final colours = <ui.Color>[];
    for (final path in frames) {
      try {
        final codec = await ui.instantiateImageCodec(await File(path).readAsBytes());
        final image = (await codec.getNextFrame()).image;
        final data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
        if (data == null) continue;
        final y = (image.height * (_project.statusBarFrac + 0.012)).round().clamp(0, image.height - 1);
        var r = 0, g = 0, b = 0, n = 0;
        for (var x = 0; x < image.width; x += 2) {
          final i = (y * image.width + x) * 4;
          r += data.getUint8(i);
          g += data.getUint8(i + 1);
          b += data.getUint8(i + 2);
          n++;
        }
        if (n > 0) colours.add(ui.Color.fromARGB(255, r ~/ n, g ~/ n, b ~/ n));
      } catch (_) {}
    }
    statusColors = colours;
    if (!_disposed) notifyListeners();
  }

  /// Light status icons over dark app headers, dark icons over light ones.
  Future<void> _judgeStatusColour() async {
    try {
      final bytes = await File(item.thumbnailPath).readAsBytes();
      final codec = await ui.instantiateImageCodec(bytes);
      final image = (await codec.getNextFrame()).image;
      final data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
      if (data == null) return;
      final w = image.width;
      final y0 = (image.height * (_project.statusBarFrac + 0.005)).round().clamp(0, image.height - 1);
      final y1 = (y0 + image.height * 0.03).round().clamp(y0 + 1, image.height);
      var sum = 0.0;
      var n = 0;
      for (var y = y0; y < y1; y++) {
        for (var x = 0; x < w; x += 4) {
          final i = (y * w + x) * 4;
          sum += 0.2126 * data.getUint8(i) + 0.7152 * data.getUint8(i + 1) + 0.0722 * data.getUint8(i + 2);
          n++;
        }
      }
      if (n > 0) autoStatusLight = sum / n < 150;
    } catch (_) {}
  }

  Future<void> _syncWebcam() async {
    final path = editor.webcam.sourcePath;
    if (path == null || !File(path).existsSync()) return;
    if (webcamVideo != null) return;
    final player = VideoPlayerController.file(File(path), videoPlayerOptions: _quietPlayback);
    try {
      await player.initialize();
      await player.setVolume(0);
      webcamVideo = player;
      webcamInfo = await NativeBridge.instance.probeVideo(path);
    } catch (_) {
      await player.dispose();
    }
  }

  Future<void> _syncBackgroundVideo() async {
    final bg = Background.parse(editor.wallpaper);
    final path = bg is VideoBackground ? bg.path : null;
    if (path == _backgroundVideoPath) return;
    _backgroundVideoPath = path;
    final old = backgroundVideo;
    backgroundVideo = null;
    await old?.dispose();
    if (path == null || !File(path).existsSync()) {
      notifyListeners();
      return;
    }
    final player = VideoPlayerController.file(File(path), videoPlayerOptions: _quietPlayback);
    try {
      await player.initialize();
      await player.setVolume(0);
      await player.setLooping(true);
      backgroundVideo = player;
      _syncBackground(force: true);
    } catch (_) {
      await player.dispose();
    }
    notifyListeners();
  }

  /// Attaches a webcam video picked by the user.
  Future<void> setWebcamSource(String path) async {
    final old = webcamVideo;
    webcamVideo = null;
    await old?.dispose();
    update((e) => e.copyWith(webcam: e.webcam.copyWith(sourcePath: path, enabled: true, timeOffsetMs: 0)));
    await _syncWebcam();
    _syncSideVideos(force: true);
    notifyListeners();
  }

  // ------------------------------------------------------------------ editing

  void update(EditorState Function(EditorState e) change, {bool record = true}) {
    final next = change(editor);
    if (identical(next, editor)) return;
    if (record) {
      _undo.add(editor);
      if (_undo.length > 100) _undo.removeAt(0);
      _redo.clear();
    }
    _project = _project.copyWith(editor: next);
    _afterChange();
  }

  void undo() {
    if (_undo.isEmpty) return;
    HapticFeedback.lightImpact();
    _redo.add(editor);
    _project = _project.copyWith(editor: _undo.removeLast());
    _afterHistoryJump();
  }

  void redo() {
    if (_redo.isEmpty) return;
    HapticFeedback.lightImpact();
    _undo.add(editor);
    _project = _project.copyWith(editor: _redo.removeLast());
    _afterHistoryJump();
  }

  void _afterHistoryJump() {
    if (selectedId != null &&
        !editor.zoomRegions.any((z) => z.id == selectedId) &&
        !editor.clipRegions.any((c) => c.id == selectedId)) {
      selection = Selection.none;
      selectedId = null;
    }
    _afterChange();
  }

  void _afterChange() {
    _clampPlayhead();
    _scheduleSave();
    unawaited(_syncBackgroundVideo());
    unawaited(_syncWebcam());
    notifyListeners();
  }

  void rename(String name) {
    _project = _project.copyWith(name: name.trim());
    _scheduleSave();
    notifyListeners();
  }

  void _scheduleSave() {
    _saveTimer?.cancel();
    _saveTimer = Timer(const Duration(milliseconds: 600), () {
      unawaited(Library.instance.save(item, _project));
    });
  }

  void select(Selection kind, String? id) {
    selection = id == null ? Selection.none : kind;
    selectedId = id;
    notifyListeners();
  }

  ZoomRegion? get selectedZoom => selection == Selection.zoom
      ? editor.zoomRegions.where((z) => z.id == selectedId).firstOrNull
      : null;

  ClipRegion? get selectedClip => selection == Selection.clip
      ? editor.clipRegions.where((c) => c.id == selectedId).firstOrNull
      : null;

  String _newId(String prefix) =>
      '$prefix-${DateTime.now().microsecondsSinceEpoch}-${math.Random().nextInt(1 << 20)}';

  /// Pushes the current state onto the undo stack before a continuous gesture.
  void beginGesture() {
    _undo.add(editor);
    _redo.clear();
  }

  // ----------------------------------------------------------- canvas objects

  /// Drags the frame (or phone) by a canvas-size fraction.
  void moveFrame(double dx, double dy) => update(
        (e) => e.copyWith(
          frameOffsetX: (e.frameOffsetX + dx).clamp(-1.0, 1.0),
          frameOffsetY: (e.frameOffsetY + dy).clamp(-1.0, 1.0),
        ),
        record: false,
      );

  void scaleFrame(double factor) =>
      update((e) => e.copyWith(frameScale: (e.frameScale * factor).clamp(0.2, 3.0)), record: false);

  void resetFramePlacement() => update((e) => e.copyWith(frameOffsetX: 0, frameOffsetY: 0, frameScale: 1));

  /// Places the webcam at an anchor (0..1 of the free space) and switches it to a custom position.
  void moveWebcam(double ax, double ay) => update(
        (e) => e.copyWith(
          webcam: e.webcam.copyWith(position: 'custom', positionX: ax.clamp(0.0, 1.0), positionY: ay.clamp(0.0, 1.0)),
        ),
        record: false,
      );

  void scaleWebcam(double factor) => update(
        (e) => e.copyWith(
          webcam: e.webcam.copyWith(
            size: (e.webcam.size * factor).clamp(10.0, 100.0),
            height: (e.webcam.height * factor).clamp(10.0, 100.0),
          ),
        ),
        record: false,
      );

  // -------------------------------------------------------------------- zooms

  List<ZoomRegion> get _sortedZooms =>
      [...editor.zoomRegions]..sort((a, b) => a.startMs.compareTo(b.startMs));

  ({int start, int end}) _gapAround(int atMs) {
    var start = 0;
    var end = durationMs;
    for (final z in _sortedZooms) {
      if (z.endMs <= atMs) start = math.max(start, z.endMs);
      if (z.startMs > atMs) end = math.min(end, z.startMs);
      if (z.startMs <= atMs && z.endMs > atMs) return (start: atMs, end: atMs);
    }
    return (start: start, end: end);
  }

  /// Adds a zoom at the playhead, aimed at the nearest tap if one is close.
  bool addZoomAtPlayhead() {
    final at = timelineMs.value.round();
    final gap = _gapAround(at);
    final end = math.min(gap.end, at + 1500);
    if (end - at < 300) return false;
    var focus = ZoomFocus.center;
    var space = FocusSpace.viewport;
    final near = taps.where((t) => (t.downMs - at).abs() < 2500).toList()
      ..sort((a, b) => (a.downMs - at).abs().compareTo((b.downMs - at).abs()));
    if (near.isNotEmpty) {
      focus = ZoomFocus(near.first.cx, near.first.cy);
      space = FocusSpace.source;
    }
    final region = ZoomRegion(
      id: _newId('zoom'),
      startMs: at,
      endMs: end,
      depth: defaultZoomDepth,
      focus: focus,
      focusSpace: space,
      mode: ZoomMode.manual,
    );
    HapticFeedback.mediumImpact();
    update((e) => e.copyWith(zoomRegions: [...e.zoomRegions, region]));
    select(Selection.zoom, region.id);
    return true;
  }

  void updateZoom(String id, ZoomRegion Function(ZoomRegion z) change, {bool record = true}) {
    update(
      (e) => e.copyWith(zoomRegions: [for (final z in e.zoomRegions) z.id == id ? change(z) : z]),
      record: record,
    );
  }

  /// Moves or resizes a zoom, kept inside the timeline and clear of its neighbours.
  void setZoomSpan(String id, int startMs, int endMs, {bool record = false}) {
    final zoom = editor.zoomRegions.where((z) => z.id == id).firstOrNull;
    if (zoom == null) return;
    var lower = 0;
    var upper = durationMs;
    for (final z in editor.zoomRegions) {
      if (z.id == id) continue;
      if (z.endMs <= zoom.startMs) lower = math.max(lower, z.endMs);
      if (z.startMs >= zoom.endMs) upper = math.min(upper, z.startMs);
    }
    const minLength = 200;
    final length = endMs - startMs;
    var s = startMs;
    var e = endMs;
    if (length == zoom.endMs - zoom.startMs) {
      s = s.clamp(lower, math.max(lower, upper - length));
      e = s + length;
    } else {
      s = s.clamp(lower, e - minLength);
      e = e.clamp(s + minLength, upper);
    }
    if (s == zoom.startMs && e == zoom.endMs) return;
    if (s == lower || e == upper) HapticFeedback.selectionClick();
    updateZoom(id, (z) => z.copyWith(startMs: s, endMs: e), record: record);
  }

  void setZoomFocus(String id, ZoomFocus focus) {
    HapticFeedback.selectionClick();
    updateZoom(id, (z) => z.copyWith(focus: focus, focusSpace: FocusSpace.viewport, mode: ZoomMode.manual));
  }

  void duplicateSelectedZoom() {
    final z = selectedZoom;
    if (z == null) return;
    final length = z.endMs - z.startMs;
    final gap = _gapAround(z.endMs);
    if (gap.end - z.endMs < 300) return;
    final copy = z.copyWith(startMs: z.endMs, endMs: math.min(gap.end, z.endMs + length));
    final region = ZoomRegion(
      id: _newId('zoom'),
      startMs: copy.startMs,
      endMs: copy.endMs,
      depth: z.depth,
      focus: z.focus,
      focusSpace: z.focusSpace,
      mode: z.mode,
    );
    update((e) => e.copyWith(zoomRegions: [...e.zoomRegions, region]));
    select(Selection.zoom, region.id);
  }

  void deleteSelected() {
    final id = selectedId;
    if (id == null) return;
    HapticFeedback.mediumImpact();
    if (selection == Selection.zoom) {
      update((e) => e.copyWith(zoomRegions: e.zoomRegions.where((z) => z.id != id).toList()));
      select(Selection.none, null);
    } else if (selection == Selection.clip) {
      deleteClip(id);
    }
  }

  /// Replaces all zooms with suggestions from recorded taps.
  SuggestionStatus autoZoom() {
    final result = buildTapZoomSuggestions(
      telemetry: telemetry,
      totalMs: durationMs,
      clips: editor.clipRegions,
      motion: editor.zoomTiming,
    );
    if (result.status == SuggestionStatus.ok) {
      HapticFeedback.mediumImpact();
      update((e) => e.copyWith(zoomRegions: [
            for (final s in result.suggestions) suggestionToRegion(s, _newId('zoom')),
          ]));
      select(Selection.none, null);
    }
    return result.status;
  }

  void setMotionPreset(MotionPresetId id) => update((e) => e.withMotionPreset(id));

  // -------------------------------------------------------------------- clips

  /// Re-maps zooms after a clip edit through source time, so each zoom stays on
  /// the same moment of the recording; zooms whose moment was cut are dropped.
  List<ZoomRegion> _rippleZooms(List<ClipRegion> oldClips, List<ClipRegion> newClips) {
    final out = <ZoomRegion>[];
    for (final z in editor.zoomRegions) {
      final srcStart = mapTimelineToSource(z.startMs, oldClips);
      final srcEnd = mapTimelineToSource(math.max(z.startMs, z.endMs - 1), oldClips);
      final kept = newClips.any((c) => srcStart < c.sourceEnd && srcEnd >= c.sourceStart);
      if (!kept) continue;
      final s = mapSourceToTimeline(srcStart, newClips);
      final e = mapSourceToTimeline(srcEnd, newClips) + 1;
      if (e - s >= 150) out.add(z.copyWith(startMs: s, endMs: e));
    }
    return out;
  }

  void _setClips(List<ClipRegion> clips, {bool record = true}) {
    final closed = closeClipGaps(clips);
    final zooms = _rippleZooms(editor.clipRegions, closed);
    update((e) => e.copyWith(clipRegions: closed, zoomRegions: zooms), record: record);
  }

  bool splitAtPlayhead() {
    final at = timelineMs.value.round();
    final clip = findClipAt(at, editor.clipRegions);
    if (clip == null || at - clip.startMs < 100 || clip.endMs - at < 100) return false;
    HapticFeedback.mediumImpact();
    final first = clip.copyWith(endMs: at, sourceStartMs: clip.sourceStart);
    final second = clip.copyWith(
      id: _newId('clip'),
      startMs: at,
      sourceStartMs: clip.sourceStart + ((at - clip.startMs) * clip.safeSpeed).round(),
    );
    update((e) => e.copyWith(clipRegions: [
          for (final c in e.clipRegions)
            if (c.id == clip.id) ...[first, second] else c,
        ]));
    select(Selection.clip, second.id);
    return true;
  }

  bool deleteClip(String id) {
    if (editor.clipRegions.length <= 1) return false;
    _setClips(editor.clipRegions.where((c) => c.id != id).toList());
    select(Selection.none, null);
    return true;
  }

  /// Places a copy of the clip right after it.
  void duplicateClip(String id) {
    final sorted = sortClips(editor.clipRegions);
    final index = sorted.indexWhere((c) => c.id == id);
    if (index < 0) return;
    final clip = sorted[index];
    final copy = clip.copyWith(id: _newId('clip'), sourceStartMs: clip.sourceStart);
    sorted.insert(index + 1, copy);
    // Lay clips end to end in this order (sources may now repeat).
    var cursor = 0;
    final laid = [
      for (final c in sorted)
        () {
          final len = c.endMs - c.startMs;
          final moved = c.copyWith(startMs: cursor, endMs: cursor + len, sourceStartMs: c.sourceStart);
          cursor += len;
          return moved;
        }(),
    ];
    HapticFeedback.mediumImpact();
    update((e) => e.copyWith(clipRegions: laid));
    select(Selection.clip, copy.id);
  }

  /// Changes a clip's speed, keeping its source range.
  void setClipSpeed(String id, double speed, {bool record = false}) {
    final clips = [
      for (final c in editor.clipRegions)
        if (c.id == id)
          c.copyWith(
            speed: speed,
            sourceStartMs: c.sourceStart,
            endMs: c.startMs + ((c.sourceEnd - c.sourceStart) / speed).round(),
          )
        else
          c,
    ];
    _setClips(clips, record: record);
  }

  void setClipVolume(String id, {double? volume, bool? muted, bool record = true}) {
    update(
      (e) => e.copyWith(clipRegions: [
        for (final c in e.clipRegions) c.id == id ? c.copyWith(volume: volume, muted: muted) : c,
      ]),
      record: record,
    );
  }

  /// Trims a clip edge by a timeline delta (positive start = shorter from the start).
  void trimClip(String id, {int startDelta = 0, int endDelta = 0, bool record = true}) {
    final clip = editor.clipRegions.where((c) => c.id == id).firstOrNull;
    if (clip == null) return;
    const minLength = 200;
    var newSourceStart = clip.sourceStart + (startDelta * clip.safeSpeed).round();
    newSourceStart = newSourceStart.clamp(0, clip.sourceEnd - minLength);
    var newSourceEnd = clip.sourceEnd + (endDelta * clip.safeSpeed).round();
    newSourceEnd = newSourceEnd.clamp(newSourceStart + minLength, info.durationMs);
    if ((newSourceStart == 0 && startDelta < 0) || (newSourceEnd == info.durationMs && endDelta > 0)) {
      HapticFeedback.selectionClick();
    }
    final length = ((newSourceEnd - newSourceStart) / clip.safeSpeed).round();
    final updated = clip.copyWith(sourceStartMs: newSourceStart, endMs: clip.startMs + length);
    final clips = [for (final c in editor.clipRegions) c.id == id ? updated : c];
    final closed = closeClipGaps(clips);
    final zooms = _rippleZooms(editor.clipRegions, closed);
    update((e) => e.copyWith(clipRegions: closed, zoomRegions: zooms), record: record);
  }

  // ----------------------------------------------------------------- playback

  void _clampPlayhead() {
    if (timelineMs.value > durationMs) seek(durationMs.toDouble());
  }

  Future<void> _seekSource(int sourceMs) async {
    if (!ready && sourceMs != 0) return;
    _seeking = true;
    try {
      await video.seekTo(Duration(milliseconds: sourceMs));
    } finally {
      _seeking = false;
    }
    _syncSideVideos(force: true);
    _syncBackground(force: true);
  }

  /// The video background loops from the start of the timeline and follows play/pause.
  void _syncBackground({bool force = false}) {
    final bg = backgroundVideo;
    if (bg == null) return;
    final length = bg.value.duration.inMilliseconds;
    if (length <= 0) return;
    final target = (timelineMs.value % length).round();
    final actual = bg.value.position.inMilliseconds;
    final drift = (actual - target).abs();
    if (force || (drift > 400 && drift < length - 400)) unawaited(bg.seekTo(Duration(milliseconds: target)));
    if (playing && !bg.value.isPlaying) unawaited(bg.play());
    if (!playing && bg.value.isPlaying) unawaited(bg.pause());
  }

  /// Keeps the webcam player on the main recording's source clock.
  void _syncSideVideos({bool force = false}) {
    final cam = webcamVideo;
    if (cam == null || !editor.webcam.visible) return;
    final target = mapTimelineToSource(timelineMs.value, editor.clipRegions) + editor.webcam.timeOffsetMs;
    final actual = cam.value.position.inMilliseconds;
    if (force || (actual - target).abs() > 300) {
      unawaited(cam.seekTo(Duration(milliseconds: math.max(0, target))));
    }
    if (playing && !cam.value.isPlaying) unawaited(cam.play());
    if (!playing && cam.value.isPlaying) unawaited(cam.pause());
  }

  void seek(double ms) {
    final t = ms.clamp(0, durationMs.toDouble()).toDouble();
    timelineMs.value = t;
    unawaited(_seekSource(mapTimelineToSource(t, editor.clipRegions)));
  }

  Future<void> togglePlay() async {
    HapticFeedback.selectionClick();
    if (playing) {
      await pause();
    } else {
      await play();
    }
  }

  Future<void> play() async {
    if (!ready) return;
    if (timelineMs.value >= durationMs - 50) seek(0);
    playing = true;
    _applyClipAudio(force: true);
    await _seekSource(mapTimelineToSource(timelineMs.value, editor.clipRegions));
    await video.play();
    _syncSideVideos(force: true);
    _syncBackground(force: true);
    notifyListeners();
  }

  Future<void> pause() async {
    playing = false;
    await video.pause();
    await webcamVideo?.pause();
    await backgroundVideo?.pause();
    notifyListeners();
  }

  /// Applies the current clip's speed and volume to the player.
  void _applyClipAudio({bool force = false}) {
    final clip = findClipAt(timelineMs.value, editor.clipRegions);
    if (clip == null || (!force && identical(clip, _audioClip))) return;
    _audioClip = clip;
    unawaited(video.setPlaybackSpeed(clip.safeSpeed.clamp(0.25, 4.0)));
    // The player tops out at 100%; boosts above that are applied on export.
    unawaited(video.setVolume(clip.muted ? 0 : clip.volume.clamp(0.0, 1.0)));
    unawaited(webcamVideo?.setPlaybackSpeed(clip.safeSpeed.clamp(0.25, 4.0)));
  }

  /// Called every frame by the editor's ticker.
  void tick(Duration delta) {
    if (!playing || !ready) return;
    final next = timelineMs.value + delta.inMicroseconds / 1000;
    if (next >= durationMs) {
      timelineMs.value = durationMs.toDouble();
      unawaited(pause());
      return;
    }
    timelineMs.value = next;
    _applyClipAudio();
    if (_seeking) return;
    // Skip over cut ranges and correct drift between our clock and the player.
    final expected = mapTimelineToSource(next, editor.clipRegions);
    final actual = video.value.position.inMilliseconds;
    if ((actual - expected).abs() > 350) unawaited(_seekSource(expected));
    if (!video.value.isPlaying && !_seeking) unawaited(video.play());
    _syncSideVideos();
    _syncBackground();
  }
}
