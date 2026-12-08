import 'package:flutter_test/flutter_test.dart';
import 'package:tapcast/core/model/clip_region.dart';
import 'package:tapcast/core/model/editor_project.dart';
import 'package:tapcast/core/model/frame_style.dart';
import 'package:tapcast/core/model/overlay_settings.dart';
import 'package:tapcast/core/model/touch_telemetry.dart';
import 'package:tapcast/render/scene.dart';
import 'package:tapcast/render/touch_track.dart';

EditorProject _project(EditorState editor, {int w = 1440, int h = 3120}) => EditorProject(
      projectId: 'p',
      videoPath: '/v.mp4',
      sourceDurationMs: 10000,
      sourceWidth: w,
      sourceHeight: h,
      editor: editor.copyWith(clipRegions: const [ClipRegion(id: 'c', startMs: 0, endMs: 10000)]),
    );

void main() {
  test('phone frame: screen sits inside the body and the video covers it', () {
    final p = _project(EditorState(deviceFrame: 'iphone-15', aspectRatio: '1:1', padding: const FramePadding.all(10)));
    final scene = computeScene(p, 1000, 1000);
    expect(scene.device, isNotNull);
    expect(scene.shadowRect.contains(scene.frameRect.topLeft), isTrue);
    expect(scene.shadowRect.contains(scene.frameRect.bottomRight), isTrue);
    // The whole video rect covers the screen in both directions.
    expect(scene.videoRect.left, lessThanOrEqualTo(scene.frameRect.left + 0.01));
    expect(scene.videoRect.right, greaterThanOrEqualTo(scene.frameRect.right - 0.01));
    expect(scene.videoRect.top, lessThanOrEqualTo(scene.frameRect.top + 0.01));
    expect(scene.videoRect.bottom, greaterThanOrEqualTo(scene.frameRect.bottom - 0.01));
  });

  test('phone frame with Auto ratio hugs the body', () {
    final p = _project(const EditorState(deviceFrame: 'galaxy-s24-ultra'));
    final dims = canvasDimensions(p);
    expect(dims.height, greaterThan(dims.width));
  });

  test('landscape recordings turn the phone sideways', () {
    final p = _project(const EditorState(deviceFrame: 'galaxy-s25'), w: 2340, h: 1080);
    final scene = computeScene(p, 1600, 900);
    expect(scene.landscape, isTrue);
    expect(scene.frameRect.width, greaterThan(scene.frameRect.height));
  });

  test('touch track: ripple pulses once, pointer glides to the next tap', () {
    final samples = [
      const TouchSample(timeMs: 1000, cx: 0.2, cy: 0.2, interaction: TouchInteraction.click),
      const TouchSample(timeMs: 1080, cx: 0.2, cy: 0.2, interaction: TouchInteraction.mouseup),
      const TouchSample(timeMs: 3000, cx: 0.8, cy: 0.8, interaction: TouchInteraction.click),
      const TouchSample(timeMs: 3080, cx: 0.8, cy: 0.8, interaction: TouchInteraction.mouseup),
    ];
    final taps = buildTapEvents(samples, const [ClipRegion(id: 'c', startMs: 0, endMs: 10000)]);
    expect(taps, hasLength(2));
    const s = TouchSettings(showPointer: true, effect: TapEffect.ripple);
    expect(touchFrameAt(taps, s, 1100).effects, hasLength(1));
    expect(touchFrameAt(taps, s, 1500).effects, isEmpty);
    final mid = touchFrameAt(taps, s, 2850);
    expect(mid.pointerX, inExclusiveRange(0.2, 0.8));
    expect(touchFrameAt(taps, s, 3100).pointerX, closeTo(0.8, 1e-9));
  });

  test('webcam sits in the chosen corner and shrinks while zoomed', () {
    final scene = computeScene(_project(const EditorState()), 1080, 1920);
    const w = WebcamSettings(enabled: true, sourcePath: '/w.mp4');
    final normal = webcamRect(scene, w, 1);
    final zoomed = webcamRect(scene, w, 2);
    expect(normal.right, closeTo(1080 - 24 * 1080 / 1920, 0.5));
    expect(zoomed.width, lessThan(normal.width));
  });
}
