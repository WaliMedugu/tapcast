// App state, held in Riverpod providers so every screen reads one source of
// truth and rebuilds only what changed. Loading is modelled as AsyncValue, so
// screens can show quiet placeholders instead of blocking spinners.
import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';

import '../core/model/export_settings.dart';
import '../data/library.dart';
import '../platform/native_bridge.dart';
import '../render/export_job.dart';
import '../settings/app_settings.dart';
import '../ui/editor/editor_controller.dart';

// --------------------------------------------------------------- settings

final settingsProvider = ChangeNotifierProvider<AppSettings>((ref) => AppSettings.instance);

// ---------------------------------------------------------------- library

/// Finished recordings and imports, newest first. Refreshing keeps showing the
/// current list until the new one is ready.
class LibraryNotifier extends AsyncNotifier<List<LibraryItem>> {
  @override
  Future<List<LibraryItem>> build() => Library.instance.list();

  Future<void> refresh() async {
    final next = await AsyncValue.guard(Library.instance.list);
    if (ref.mounted) state = next;
  }

  /// Moves recordings to the trash (kept 30 days). Optimistic: the grid updates at once.
  Future<void> trash(Iterable<LibraryItem> items) async {
    final ids = items.map((i) => i.id).toSet();
    state = AsyncData([...?state.value?.where((i) => !ids.contains(i.id))]);
    await Library.instance.moveToTrash(items);
    await refresh();
    ref.invalidate(trashProvider);
  }

  Future<LibraryItem> import(String path) async {
    final item = await Library.instance.importVideo(path);
    await refresh();
    return item;
  }
}

final libraryProvider = AsyncNotifierProvider<LibraryNotifier, List<LibraryItem>>(LibraryNotifier.new);

class TrashNotifier extends AsyncNotifier<List<LibraryItem>> {
  @override
  Future<List<LibraryItem>> build() => Library.instance.listTrash();

  void _drop(Iterable<LibraryItem> items) {
    final ids = items.map((i) => i.id).toSet();
    state = AsyncData([...?state.value?.where((i) => !ids.contains(i.id))]);
  }

  Future<void> restore(Iterable<LibraryItem> items) async {
    _drop(items);
    await Library.instance.restore(items);
    await ref.read(libraryProvider.notifier).refresh();
  }

  Future<void> deleteForever(Iterable<LibraryItem> items) async {
    _drop(items);
    await Library.instance.deleteForever(items);
  }
}

final trashProvider = AsyncNotifierProvider<TrashNotifier, List<LibraryItem>>(TrashNotifier.new);

// --------------------------------------------------------------- recorder

class RecorderStatus {
  const RecorderStatus(this.state, {this.output, this.finishedPath, this.startedAt, this.pausedAt, this.pausedTotal = Duration.zero});
  final RecorderState state;
  final String? output;

  /// For the live timer: when recording began, and paused time to leave out.
  final DateTime? startedAt;
  final DateTime? pausedAt;
  final Duration pausedTotal;

  Duration get elapsed {
    if (startedAt == null) return Duration.zero;
    final end = pausedAt ?? DateTime.now();
    final d = end.difference(startedAt!) - pausedTotal;
    return d.isNegative ? Duration.zero : d;
  }

  /// Set once when a recording completes, so the UI can open it.
  final String? finishedPath;

  bool get busy => state != RecorderState.idle;
}

class RecorderNotifier extends Notifier<RecorderStatus> {
  StreamSubscription<RecorderEvent>? _sub;
  final _messages = StreamController<String>.broadcast();

  /// One-off messages (errors, warnings) for snack bars.
  Stream<String> get messages => _messages.stream;

  @override
  RecorderStatus build() {
    _sub = NativeBridge.instance.recorderEvents.listen(_onEvent);
    ref.onDispose(() {
      _sub?.cancel();
      _messages.close();
    });
    unawaited(sync());
    return const RecorderStatus(RecorderState.idle);
  }

  Future<void> sync() async {
    final (s, output) = await NativeBridge.instance.recorderState();
    if (!ref.mounted) return;
    final prev = state;
    final busy = s != RecorderState.idle;
    state = RecorderStatus(
      s,
      output: output,
      finishedPath: prev.finishedPath,
      startedAt: busy ? (prev.startedAt ?? (s == RecorderState.countdown ? null : DateTime.now())) : null,
      pausedAt: s == RecorderState.paused ? (prev.pausedAt ?? DateTime.now()) : null,
      pausedTotal: busy ? prev.pausedTotal : Duration.zero,
    );
  }

  void _onEvent(RecorderEvent e) {
    switch (e.event) {
      case 'finished':
        HapticFeedback.mediumImpact();
        state = RecorderStatus(RecorderState.idle, finishedPath: e.output);
        ref.read(libraryProvider.notifier).refresh();
      case 'cancelled':
        if (e.output != null) unawaited(Library.instance.discardEmpty(e.output!));
        state = const RecorderStatus(RecorderState.idle);
      case 'error':
      case 'warning':
        if (e.message != null) _messages.add(e.message!);
        state = RecorderStatus(e.state, output: e.output);
      default:
        final now = DateTime.now();
        final prev = state;
        switch (e.state) {
          case RecorderState.recording:
            state = RecorderStatus(
              e.state,
              output: e.output,
              startedAt: prev.startedAt ?? now,
              pausedTotal: prev.pausedAt != null ? prev.pausedTotal + now.difference(prev.pausedAt!) : prev.pausedTotal,
            );
          case RecorderState.paused:
            state = RecorderStatus(e.state, output: e.output, startedAt: prev.startedAt, pausedAt: now, pausedTotal: prev.pausedTotal);
          default:
            state = RecorderStatus(e.state, output: e.output);
        }
    }
  }

  /// Clears the "just finished" marker once the editor has opened it.
  String? takeFinished() {
    final path = state.finishedPath;
    if (path != null) state = RecorderStatus(state.state, output: state.output);
    return path;
  }

  Future<void> start() async {
    final s = ref.read(settingsProvider);
    final item = await Library.instance.allocate();
    try {
      final started = await NativeBridge.instance.startRecording(
        output: item.videoPath,
        mic: s.mic,
        fps: s.fps,
        maxEdge: s.maxEdge,
        countdown: s.countdown,
        webcam: s.webcam,
      );
      if (!started) await Library.instance.delete(item);
    } on PlatformException catch (e) {
      await Library.instance.delete(item);
      _messages.add(e.message ?? 'Could not start recording.');
    }
    await sync();
  }

  Future<void> stop() => NativeBridge.instance.stopRecording();
  Future<void> pause() => NativeBridge.instance.pauseRecording();
  Future<void> resume() => NativeBridge.instance.resumeRecording();
}

final recorderProvider = NotifierProvider<RecorderNotifier, RecorderStatus>(RecorderNotifier.new);

/// Whether the tap-tracking accessibility service is on (re-read on resume).
final tapTrackingProvider = FutureProvider<bool>((ref) => NativeBridge.instance.isTapTrackingEnabled());

// ----------------------------------------------------------------- export

enum ExportPhase { idle, running, done, failed }

class ExportStatus {
  const ExportStatus({
    this.phase = ExportPhase.idle,
    this.progress = 0,
    this.projectId,
    this.path,
    this.uri,
    this.error,
  });

  final ExportPhase phase;
  final double progress;
  final String? projectId;
  final String? path;
  final String? uri;
  final String? error;

  bool get running => phase == ExportPhase.running;
}

/// Exports run in the background (with a notification); the editor stays usable.
class ExportNotifier extends Notifier<ExportStatus> {
  @override
  ExportStatus build() => const ExportStatus();

  Future<void> start(EditorController c, ExportSettings settings) async {
    if (state.running) return;
    state = ExportStatus(phase: ExportPhase.running, projectId: c.item.id);
    try {
      final result = await runExport(
        item: c.item,
        project: c.project,
        info: c.info,
        webcamInfo: c.webcamInfo,
        telemetry: c.telemetry,
        settings: settings,
        autoStatusLight: c.autoStatusLight,
        onProgress: (p) {
          if (ref.mounted && state.running) {
            state = ExportStatus(phase: ExportPhase.running, progress: p, projectId: c.item.id);
          }
        },
      );
      HapticFeedback.heavyImpact();
      unawaited(AppSettings.instance.update((s) => s.exportsDone += 1));
      state = ExportStatus(phase: ExportPhase.done, progress: 1, projectId: c.item.id, path: result.path, uri: result.uri);
    } on PlatformException catch (e) {
      state = e.code == 'cancelled'
          ? const ExportStatus()
          : ExportStatus(phase: ExportPhase.failed, projectId: c.item.id, error: e.message);
    } catch (e) {
      state = ExportStatus(phase: ExportPhase.failed, projectId: c.item.id, error: '$e');
    }
  }

  Future<void> cancel() => NativeBridge.instance.cancelExport();

  void dismiss() => state = const ExportStatus();
}

final exportProvider = NotifierProvider<ExportNotifier, ExportStatus>(ExportNotifier.new);

// ----------------------------------------------------------------- editor

/// The editor for one recording; opening happens in the background and the
/// controller is released when the editor closes.
final editorProvider = FutureProvider.autoDispose.family<EditorController, LibraryItem>((ref, item) async {
  final controller = await EditorController.open(item);
  ref.onDispose(controller.dispose);
  return controller;
});
