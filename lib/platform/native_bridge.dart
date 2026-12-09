import 'dart:async';

import 'package:flutter/services.dart';

enum RecorderState { idle, countdown, recording, paused }

class RecorderEvent {
  const RecorderEvent(this.event, this.state, this.output, this.message);
  final String event; // state | finished | cancelled | error
  final RecorderState state;
  final String? output;
  final String? message;
}

class VideoInfo {
  const VideoInfo({
    required this.durationMs,
    required this.width,
    required this.height,
    required this.rotation,
    required this.hasAudio,
  });

  final int durationMs;

  /// Display-oriented size.
  final int width;
  final int height;
  final int rotation;
  final bool hasAudio;
}

/// Thin wrapper around the Kotlin side (MainActivity.kt).
class NativeBridge {
  NativeBridge._() {
    _channel.setMethodCallHandler(_onCall);
  }

  static final NativeBridge instance = NativeBridge._();
  static const _channel = MethodChannel('tapcast/native');

  final _recorderEvents = StreamController<RecorderEvent>.broadcast();
  final _exportProgress = StreamController<double>.broadcast();

  Stream<RecorderEvent> get recorderEvents => _recorderEvents.stream;
  Stream<double> get exportProgress => _exportProgress.stream;

  static RecorderState parseState(Object? s) =>
      RecorderState.values.asNameMap()[s] ?? RecorderState.idle;

  Future<void> _onCall(MethodCall call) async {
    switch (call.method) {
      case 'recorderEvent':
        final m = Map<String, Object?>.from(call.arguments as Map);
        _recorderEvents.add(RecorderEvent(
          m['event'] as String? ?? 'state',
          parseState(m['state']),
          m['output'] as String?,
          m['message'] as String?,
        ));
      case 'exportProgress':
        _exportProgress.add((call.arguments as num).toDouble());
    }
  }

  /// Shows the system capture prompt. Returns false if the user declined.
  Future<bool> startRecording({
    required String output,
    required bool mic,
    required int fps,
    required int maxEdge,
    required int countdown,
    bool webcam = false,
  }) async =>
      await _channel.invokeMethod<bool>('startRecording', {
        'output': output,
        'mic': mic,
        'fps': fps,
        'maxEdge': maxEdge,
        'countdown': countdown,
        'webcam': webcam,
      }) ??
      false;

  /// Opens a saved video (content URI or file path) in the phone's player.
  Future<void> openVideo(String uriOrPath) => _channel.invokeMethod('openVideo', {'uri': uriOrPath});

  /// Evenly spaced thumbnails for the timeline, cached in [outDir].
  Future<List<String>> filmstrip(String path, String outDir, int count) async {
    try {
      final list = await _channel.invokeListMethod<String>('filmstrip', {'path': path, 'outDir': outDir, 'count': count});
      return list ?? const [];
    } on MissingPluginException {
      return const [];
    } on PlatformException {
      return const [];
    }
  }

  Future<void> stopRecording() => _channel.invokeMethod('stopRecording');
  Future<void> pauseRecording() => _channel.invokeMethod('pauseRecording');
  Future<void> resumeRecording() => _channel.invokeMethod('resumeRecording');

  Future<(RecorderState, String?)> recorderState() async {
    final m = await _channel.invokeMapMethod<String, Object?>('recorderState') ?? {};
    return (parseState(m['state']), m['output'] as String?);
  }

  Future<bool> isTapTrackingEnabled() async =>
      await _channel.invokeMethod<bool>('isTapTrackingEnabled') ?? false;

  /// True when Google Play installed this copy (GitHub/F-Droid builds return false).
  Future<bool> installedFromPlay() async =>
      await _channel.invokeMethod<bool>('installedFromPlay') ?? false;

  /// Opens Tapcast's Play Store page.
  Future<void> openStoreListing() => _channel.invokeMethod('openStoreListing');

  /// Opens a web page in the user's browser (the app itself has no internet access).
  Future<void> openUrl(String url) => _channel.invokeMethod('openUrl', {'url': url});

  Future<void> openAccessibilitySettings() =>
      _channel.invokeMethod('openAccessibilitySettings');

  Future<VideoInfo> probeVideo(String path) async {
    final m = await _channel.invokeMapMethod<String, Object?>('probeVideo', {'path': path}) ?? {};
    return VideoInfo(
      durationMs: (m['durationMs'] as num? ?? 0).toInt(),
      width: (m['width'] as num? ?? 0).toInt(),
      height: (m['height'] as num? ?? 0).toInt(),
      rotation: (m['rotation'] as num? ?? 0).toInt(),
      hasAudio: m['hasAudio'] == true,
    );
  }

  Future<void> writeThumbnail(String path, String out) =>
      _channel.invokeMethod('thumbnail', {'path': path, 'out': out});

  Future<String> saveToGallery(String path, String name) async =>
      await _channel.invokeMethod<String>('saveToGallery', {'path': path, 'name': name}) ?? '';

  Future<bool> encoderSupports(int width, int height, int fps) async =>
      await _channel.invokeMethod<bool>(
              'encoderSupports', {'width': width, 'height': height, 'fps': fps}) ??
          false;

  /// Runs in a foreground service (progress in the notification shade); the
  /// finished video is saved to the gallery natively.
  Future<({String path, String uri})> export(Map<String, Object?> args) async {
    final m = await _channel.invokeMapMethod<String, Object?>('export', args) ?? const {};
    return (path: m['path'] as String? ?? '', uri: m['uri'] as String? ?? '');
  }

  Future<void> cancelExport() => _channel.invokeMethod('cancelExport');
}
