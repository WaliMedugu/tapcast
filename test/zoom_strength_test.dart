// Checks computeRegionStrength and the dominant-region logic that relies on it.
import 'package:flutter_test/flutter_test.dart';
import 'package:tapcast/core/model/zoom_region.dart';
import 'package:tapcast/core/motion/zoom_region_utils.dart';

void main() {
  const focused = ZoomTimingOptions(zoomInDurationMs: 200, zoomOutDurationMs: 200 / 0.7);

  test('strength is 0 outside the region and 1 in the settled middle', () {
    expect(computeRegionStrength(1000, 4000, 1000, focused), 0);
    expect(computeRegionStrength(1000, 4000, 4000, focused), 0);
    expect(computeRegionStrength(1000, 4000, 500, focused), 0);
    expect(computeRegionStrength(1000, 4000, 2500, focused), closeTo(1, 1e-9));
  });

  test('strength ramps up on entry and down on exit', () {
    final early = computeRegionStrength(1000, 4000, 1050, focused);
    final later = computeRegionStrength(1000, 4000, 1150, focused);
    expect(early, inExclusiveRange(0, 1));
    expect(later, greaterThan(early));

    final leaving = computeRegionStrength(1000, 4000, 3900, focused);
    final almostGone = computeRegionStrength(1000, 4000, 3990, focused);
    expect(leaving, inExclusiveRange(0, 1));
    expect(almostGone, lessThan(leaving));
  });

  test('a block too short to fully zoom never reaches 1', () {
    for (var t = 1001; t < 1100; t += 5) {
      expect(computeRegionStrength(1000, 1100, t.toDouble(), focused), lessThan(1));
    }
  });

  test('dominant region follows the active zoom and resolves its focus', () {
    const regions = [
      ZoomRegion(id: 'a', startMs: 0, endMs: 2000, focus: ZoomFocus(0.0, 0.0), focusSpace: FocusSpace.viewport),
      ZoomRegion(id: 'b', startMs: 6000, endMs: 9000, depth: 5),
    ];
    final a = findDominantRegion(regions, 1000, focused);
    expect(a.region?.id, 'a');
    // Focus clamped so the zoomed window stays inside the frame.
    expect(a.region!.focus.cx, closeTo(1 / (2 * 1.8), 1e-9));
    expect(findDominantRegion(regions, 4000, focused).region, isNull);
    expect(findDominantRegion(regions, 7500, focused).scale, 3.5);
  });

  test('adjacent regions pan between each other when connected', () {
    const regions = [
      ZoomRegion(id: 'a', startMs: 0, endMs: 3000, focus: ZoomFocus(0.3, 0.5), focusSpace: FocusSpace.viewport),
      ZoomRegion(id: 'b', startMs: 3000, endMs: 6000, focus: ZoomFocus(0.7, 0.5), focusSpace: FocusSpace.viewport),
    ];
    final mid = findDominantRegion(regions, 2500, focused);
    expect(mid.blendedScale, isNotNull);
    expect(mid.region!.focus.cx, inExclusiveRange(0.3, 0.7));
    expect(mid.strength, greaterThan(0.99));
  });
}
