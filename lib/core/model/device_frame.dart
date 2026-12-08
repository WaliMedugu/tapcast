// Phone mock-ups the recording can be framed in. Original vector drawings with
// each model's published screen proportions; no manufacturer artwork is used.

enum CutoutKind { punchHole, island }

class DeviceFrameSpec {
  const DeviceFrameSpec({
    required this.id,
    required this.name,
    required this.screenWidth,
    required this.screenHeight,
    required this.bezel,
    required this.bodyRadius,
    required this.screenRadius,
    required this.cutout,
    required this.cutoutWidth,
    required this.cutoutHeight,
    required this.cutoutTop,
    required this.bodyColor,
    required this.edgeColor,
    this.flatEdges = false,
  });

  final String id;
  final String name;

  /// Native screen pixels, portrait.
  final int screenWidth;
  final int screenHeight;

  /// All lengths below are fractions of the screen width.
  final double bezel;
  final double bodyRadius;
  final double screenRadius;
  final CutoutKind cutout;
  final double cutoutWidth;
  final double cutoutHeight;
  final double cutoutTop;

  /// ARGB colours of the body and its outer metal band.
  final int bodyColor;
  final int edgeColor;
  final bool flatEdges;

  double get screenAspect => screenWidth / screenHeight;

  /// iPhones draw the iOS status bar and home indicator; Galaxies the One UI ones.
  bool get isIos => cutout == CutoutKind.island;

  /// Status bar height as a fraction of the screen height (portrait).
  double get statusBarFraction => isIos ? 54 / 852 : 0.043;

  /// Home indicator / gesture handle size, as fractions of the screen width.
  double get homeIndicatorWidth => isIos ? 0.34 : 0.27;
  double get homeIndicatorHeight => isIos ? 0.0128 : 0.009;
  double get homeIndicatorBottom => isIos ? 0.02 : 0.016;
}

const List<DeviceFrameSpec> deviceFrames = [
  DeviceFrameSpec(
    id: 'galaxy-s24-ultra',
    name: 'Galaxy S24 Ultra',
    screenWidth: 1440,
    screenHeight: 3120,
    bezel: 0.024,
    bodyRadius: 0.045,
    screenRadius: 0.03,
    cutout: CutoutKind.punchHole,
    cutoutWidth: 0.036,
    cutoutHeight: 0.036,
    cutoutTop: 0.026,
    bodyColor: 0xFF101012,
    edgeColor: 0xFF6E6E73,
    flatEdges: true,
  ),
  DeviceFrameSpec(
    id: 'galaxy-s25-ultra',
    name: 'Galaxy S25 Ultra',
    screenWidth: 1440,
    screenHeight: 3120,
    bezel: 0.02,
    bodyRadius: 0.1,
    screenRadius: 0.085,
    cutout: CutoutKind.punchHole,
    cutoutWidth: 0.034,
    cutoutHeight: 0.034,
    cutoutTop: 0.025,
    bodyColor: 0xFF0E0F11,
    edgeColor: 0xFF8A8F98,
    flatEdges: true,
  ),
  DeviceFrameSpec(
    id: 'galaxy-s25',
    name: 'Galaxy S25',
    screenWidth: 1080,
    screenHeight: 2340,
    bezel: 0.026,
    bodyRadius: 0.13,
    screenRadius: 0.11,
    cutout: CutoutKind.punchHole,
    cutoutWidth: 0.04,
    cutoutHeight: 0.04,
    cutoutTop: 0.028,
    bodyColor: 0xFF0F1013,
    edgeColor: 0xFF5A5E68,
  ),
  DeviceFrameSpec(
    id: 'iphone-18',
    name: 'iPhone 18',
    screenWidth: 1206,
    screenHeight: 2622,
    bezel: 0.03,
    bodyRadius: 0.17,
    screenRadius: 0.148,
    cutout: CutoutKind.island,
    cutoutWidth: 0.27,
    cutoutHeight: 0.085,
    cutoutTop: 0.028,
    bodyColor: 0xFF0D0D0F,
    edgeColor: 0xFF9DA3AD,
  ),
  DeviceFrameSpec(
    id: 'iphone-15',
    name: 'iPhone 15',
    screenWidth: 1179,
    screenHeight: 2556,
    bezel: 0.038,
    bodyRadius: 0.175,
    screenRadius: 0.142,
    cutout: CutoutKind.island,
    cutoutWidth: 0.32,
    cutoutHeight: 0.094,
    cutoutTop: 0.028,
    bodyColor: 0xFF0D0D0F,
    edgeColor: 0xFF3E4148,
  ),
];

DeviceFrameSpec? deviceFrameById(String? id) {
  for (final d in deviceFrames) {
    if (d.id == id) return d;
  }
  return null;
}
