import 'package:flutter_test/flutter_test.dart';
import 'package:tapcast/core/model/clip_region.dart';
import 'package:tapcast/core/model/crop_region.dart';
import 'package:tapcast/core/model/editor_project.dart';
import 'package:tapcast/core/model/export_settings.dart';
import 'package:tapcast/core/model/frame_style.dart';
import 'package:tapcast/core/model/touch_telemetry.dart';
import 'package:tapcast/core/model/zoom_region.dart';
import 'package:tapcast/core/motion/math_utils.dart';
import 'package:tapcast/core/motion/zoom_region_utils.dart';
import 'package:tapcast/core/motion/zoom_suggestions.dart';
import 'package:tapcast/core/motion/zoom_transition.dart';

void main() {
  group('easing and transitions', () {
    test('easeOutZoom hits its endpoints and rises fast', () {
      expect(easeOutZoom(0), closeTo(0, 1e-6));
      expect(easeOutZoom(1), closeTo(1, 1e-6));
      expect(easeOutZoom(0.25), greaterThan(0.6));
    });

    test('transition profile is monotonic and settles past the nominal length', () {
      final duration = getZoomTransitionDurationMs(200);
      expect(duration, greaterThan(200));
      var previous = 0.0;
      for (var p = 0.0; p <= 1.0; p += 0.01) {
        final v = sampleZoomTransition(p, 200);
        expect(v, greaterThanOrEqualTo(previous - 1e-9));
        previous = v;
      }
      expect(sampleZoomTransition(1, 200), 1);
      expect(getZoomTransitionVisibleDurationMs(200), lessThan(duration));
    });
  });

  group('clips', () {
    const clips = [
      ClipRegion(id: 'a', startMs: 0, endMs: 1000),
      ClipRegion(id: 'b', startMs: 1000, endMs: 2000, sourceStartMs: 3000, speed: 2),
    ];

    test('timeline ↔ source mapping honours source offset and speed', () {
      expect(mapTimelineToSource(500, clips), 500);
      expect(mapTimelineToSource(1500, clips), 4000);
      expect(mapSourceToTimeline(4000, clips), 1500);
      expect(getTimelineDurationMs(clips, 9999), 2000);
    });

    test('trims are the uncovered source ranges', () {
      final trims = clipsToTrims(clips, 6000);
      expect(trims.map((t) => [t.startMs, t.endMs]).toList(), [
        [1000, 3000],
        [5000, 6000],
      ]);
    });
  });

  group('tap zoom suggestions', () {
    List<TouchSample> tap(int t, double x, double y) => [
          TouchSample(timeMs: t, cx: x, cy: y, interaction: TouchInteraction.click),
          TouchSample(timeMs: t + 80, cx: x, cy: y, interaction: TouchInteraction.mouseup),
        ];

    test('nearby taps merge; distant taps split', () {
      final result = buildTapZoomSuggestions(
        telemetry: [...tap(3000, 0.2, 0.3), ...tap(4000, 0.25, 0.3), ...tap(15000, 0.8, 0.8)],
        totalMs: 30000,
        motion: const ZoomTimingOptions(zoomInDurationMs: 200, zoomOutDurationMs: 200 / 0.7),
      );
      expect(result.status, SuggestionStatus.ok);
      expect(result.suggestions, hasLength(2));
      // Lead-in is the longer of 1 s and the spring-settled zoom-in.
      final timing = zoomPresentationTiming(
          const ZoomTimingOptions(zoomInDurationMs: 200, zoomOutDurationMs: 200 / 0.7));
      final leadIn = timing.entryMs > 1000 ? timing.entryMs : 1000;
      expect(result.suggestions.first.start, (3000 - leadIn).floor());
      expect(result.suggestions.last.focus, const ZoomFocus(0.8, 0.8));
      expect(result.suggestions.first.end, lessThanOrEqualTo(result.suggestions.last.start));
    });

    test('double tap outranks a plain tap for the cluster focus', () {
      final taps = detectTapCandidates(
          [...tap(1000, 0.5, 0.5), ...tap(1200, 0.51, 0.5), ...tap(2000, 0.1, 0.1)], 5000);
      expect(taps[1].kind, TapKind.doubleTap);
      final result =
          buildTapZoomSuggestions(telemetry: [...tap(1000, 0.5, 0.5), ...tap(1200, 0.51, 0.5), ...tap(2000, 0.1, 0.1)], totalMs: 10000);
      expect(result.suggestions.single.focus, const ZoomFocus(0.51, 0.5));
    });

    test('telemetry round-trips through the file format', () {
      final samples = tap(100, 0.4, 0.6);
      expect(decodeTouchTelemetry(encodeTouchTelemetry(samples)).length, 2);
      expect(decodeTouchTelemetry('[{"timeMs":5,"cx":2,"cy":0.5,"interactionType":"double-click"}]')
          .single.cx, 1);
    });
  });

  group('frame style', () {
    test('padding shrinks the frame by 20% of the canvas per side at 100%', () {
      final layout = computePaddedLayout(
        canvasWidth: 1000,
        canvasHeight: 1000,
        padding: const FramePadding.all(100),
        crop: CropRegion.full,
        videoWidth: 1000,
        videoHeight: 1000,
      );
      expect(layout.frameWidth, closeTo(600, 1e-9));
      expect(layout.frameX, closeTo(200, 1e-9));
    });

    test('gradient strings parse into presets', () {
      final bg = Background.parse(presetGradients.first);
      expect(bg, isA<LinearGradientBackground>());
      expect((bg as LinearGradientBackground).colors.first, 0xFFDBEAFE);
      expect(Background.parse('#fff'), isA<SolidBackground>());
    });

    test('full-bleed video gets square corners', () {
      expect(scaleBorderRadius(1920, 1080, 4, canvasWidth: 1920, canvasHeight: 1080), 0);
      expect(scaleBorderRadius(1000, 500, 4), 20);
    });
  });

  group('export', () {
    test('tiers set the longest edge, keeping portrait orientation', () {
      final d = calculateExportDimensions(1080, 2400, const ExportSettings());
      expect(d.height, 1920);
      expect(d.width, 864);
    });

    test('aspect ratio reshapes the canvas', () {
      final d = calculateSourceDimensions(1080, 2400, '1:1');
      expect(d.width, d.height);
    });

    test('bitrate follows the quality table', () {
      expect(mp4Bitrate(1920, 1080, const ExportSettings()), 6400000);
      expect(mp4Bitrate(640, 360, const ExportSettings(encodingMode: EncodingMode.fast)), 2500000);
    });
  });

  group('project file', () {
    test('round-trips and clamps bad values', () {
      final project = EditorProject.create(
          projectId: 'p1', videoPath: '/v.mp4', durationMs: 10000, width: 1080, height: 2400);
      final edited = project.copyWith(
        editor: project.editor.copyWith(zoomRegions: [
          const ZoomRegion(id: 'z', startMs: 100, endMs: 2000, depth: 4),
        ]),
      );
      final decoded = EditorProject.decode(edited.encode())!;
      expect(decoded.editor.zoomRegions.single.depth, 4);
      expect(decoded.editor.clipRegions.single.endMs, 10000);

      final broken = EditorProject.decode(
          '﻿{"version":2,"videoPath":"/v.mp4","editor":{"borderRadius":99,"zoomRegions":[{"id":"x","startMs":5,"depth":9}]}}')!;
      expect(broken.editor.borderRadius, 50);
      expect(broken.editor.zoomRegions.single.depth, defaultZoomDepth);
      expect(broken.editor.zoomRegions.single.endMs, 1005);
      expect(EditorProject.decode('{"version":2}'), isNull);
    });
  });
}
