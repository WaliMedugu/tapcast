import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// Design tokens: warm ivory and charcoal
/// neutrals, hairline borders instead of heavy shadows, a single red accent
/// used sparingly, bold display type over a quiet sans for UI text.
@immutable
class TapColors extends ThemeExtension<TapColors> {
  const TapColors({
    required this.canvas,
    required this.surface,
    required this.sheet,
    required this.raised,
    required this.outline,
    required this.text,
    required this.textMuted,
    required this.faint,
    required this.accent,
    required this.accentSoft,
    required this.onAccent,
    required this.pill,
    required this.onPill,
    required this.track,
    required this.zoomTrack,
    required this.danger,
    required this.stage,
  });

  /// Page background.
  final Color canvas;

  /// Cards and grouped lists.
  final Color surface;

  /// Bottom sheets and docked panels.
  final Color sheet;

  /// Inputs, segmented tracks, chips.
  final Color raised;

  /// Hairline borders and dividers.
  final Color outline;
  final Color text;
  final Color textMuted;
  final Color faint;

  /// Brand red: selection, active controls, the main call to action.
  final Color accent;
  final Color accentSoft;
  final Color onAccent;

  /// Strong neutral buttons (ink on light, ivory on dark).
  final Color pill;
  final Color onPill;
  final Color track;
  final Color zoomTrack;
  final Color danger;

  /// Backdrop behind the video preview.
  final Color stage;

  // Warm neutrals tinted toward the brand red.
  static const light = TapColors(
    canvas: Color(0xFFFAF7F5),
    surface: Color(0xFFFFFFFF),
    sheet: Color(0xFFFFFFFF),
    raised: Color(0xFFF0EAE6),
    outline: Color(0xFFE6DED9),
    text: Color(0xFF141413),
    textMuted: Color(0xFF6B6763),
    faint: Color(0xFFA39D99),
    accent: Color(0xFFE60023),
    accentSoft: Color(0xFFF6DADC),
    onAccent: Color(0xFFFFFFFF),
    pill: Color(0xFF141413),
    onPill: Color(0xFFFAF7F5),
    track: Color(0xFFEDE7E3),
    zoomTrack: Color(0xFFE60023),
    danger: Color(0xFFB3261E),
    stage: Color(0xFFF0EAE6),
  );

  static const dark = TapColors(
    canvas: Color(0xFF262524),
    surface: Color(0xFF302F2E),
    sheet: Color(0xFF302F2E),
    raised: Color(0xFF3A3937),
    outline: Color(0xFF45423F),
    text: Color(0xFFF5F1EE),
    textMuted: Color(0xFFB4AEA9),
    faint: Color(0xFF857F7B),
    accent: Color(0xFFF0284A),
    accentSoft: Color(0xFF4A292C),
    onAccent: Color(0xFFFFFFFF),
    pill: Color(0xFFF5F1EE),
    onPill: Color(0xFF1F1D1D),
    track: Color(0xFF34322F),
    zoomTrack: Color(0xFFF0284A),
    danger: Color(0xFFFF6B5E),
    stage: Color(0xFF1F1D1D),
  );

  @override
  TapColors copyWith() => this;

  @override
  TapColors lerp(TapColors? other, double t) {
    if (other == null) return this;
    Color l(Color a, Color b) => Color.lerp(a, b, t)!;
    return TapColors(
      canvas: l(canvas, other.canvas),
      surface: l(surface, other.surface),
      sheet: l(sheet, other.sheet),
      raised: l(raised, other.raised),
      outline: l(outline, other.outline),
      text: l(text, other.text),
      textMuted: l(textMuted, other.textMuted),
      faint: l(faint, other.faint),
      accent: l(accent, other.accent),
      accentSoft: l(accentSoft, other.accentSoft),
      onAccent: l(onAccent, other.onAccent),
      pill: l(pill, other.pill),
      onPill: l(onPill, other.onPill),
      track: l(track, other.track),
      zoomTrack: l(zoomTrack, other.zoomTrack),
      danger: l(danger, other.danger),
      stage: l(stage, other.stage),
    );
  }
}

extension TapThemeX on BuildContext {
  TapColors get tap => Theme.of(this).extension<TapColors>()!;
  TextTheme get type => Theme.of(this).textTheme;
}

/// Motion: short, soft and decelerating. Nothing bounces except celebrations.
abstract final class Motion {
  static const fast = Duration(milliseconds: 150);
  static const medium = Duration(milliseconds: 240);
  static const slow = Duration(milliseconds: 380);
  static const emphasized = Cubic(0.2, 0.0, 0.0, 1.0);
  static const standard = Cubic(0.4, 0.0, 0.2, 1.0);
  static const spring = Cubic(0.16, 1, 0.3, 1); // the editor's zoom curve
}

/// Corner radii and spacing used everywhere.
abstract final class Shape {
  static const sm = 8.0;
  static const md = 12.0;
  static const lg = 16.0;
  static const xl = 20.0;
  static const sheet = 24.0;
}

/// Haptics, kept light and consistent.
abstract final class Haptics {
  static void tap() => HapticFeedback.selectionClick();
  static void confirm() => HapticFeedback.lightImpact();
  static void heavy() => HapticFeedback.mediumImpact();
}

/// Figtree (SIL Open Font Licence): the closest free match to Edits' rounded geometric type.
const String appFont = 'Figtree';

ThemeData buildTheme(Brightness brightness) {
  final c = brightness == Brightness.dark ? TapColors.dark : TapColors.light;
  final scheme = ColorScheme(
    brightness: brightness,
    primary: c.accent,
    onPrimary: c.onAccent,
    secondary: c.pill,
    onSecondary: c.onPill,
    error: c.danger,
    onError: Colors.white,
    surface: c.canvas,
    onSurface: c.text,
    surfaceContainerLowest: c.surface,
    surfaceContainerLow: c.surface,
    surfaceContainer: c.surface,
    surfaceContainerHigh: c.sheet,
    surfaceContainerHighest: c.raised,
    onSurfaceVariant: c.textMuted,
    outline: c.outline,
    outlineVariant: c.outline,
  );
  final base = ThemeData(brightness: brightness, colorScheme: scheme, useMaterial3: true, fontFamily: appFont);
  final sans = base.textTheme.apply(bodyColor: c.text, displayColor: c.text);
  TextStyle? serif(TextStyle? s, double size, {FontWeight weight = FontWeight.w700}) =>
      s?.copyWith(fontFamily: appFont, fontSize: size, fontWeight: weight, letterSpacing: -0.5, height: 1.15);
  final text = sans.copyWith(
    displaySmall: serif(sans.displaySmall, 34),
    headlineMedium: serif(sans.headlineMedium, 28),
    headlineSmall: serif(sans.headlineSmall, 24),
    titleLarge: serif(sans.titleLarge, 21),
    titleMedium: sans.titleMedium?.copyWith(fontWeight: FontWeight.w600, fontSize: 16, letterSpacing: -0.1),
    titleSmall: sans.titleSmall?.copyWith(fontWeight: FontWeight.w600, fontSize: 14),
    bodyLarge: sans.bodyLarge?.copyWith(fontSize: 16, height: 1.4),
    bodyMedium: sans.bodyMedium?.copyWith(fontSize: 14, height: 1.4),
    bodySmall: sans.bodySmall?.copyWith(fontSize: 12.5, height: 1.4, color: c.textMuted),
    labelLarge: sans.labelLarge?.copyWith(fontWeight: FontWeight.w600, fontSize: 14, letterSpacing: 0),
    labelMedium: sans.labelMedium?.copyWith(fontWeight: FontWeight.w500, fontSize: 12.5),
    labelSmall: sans.labelSmall?.copyWith(fontSize: 11, fontWeight: FontWeight.w500, letterSpacing: 0.1),
  );
  final buttonShape = RoundedRectangleBorder(borderRadius: BorderRadius.circular(Shape.md));

  return base.copyWith(
    extensions: [c],
    scaffoldBackgroundColor: c.canvas,
    canvasColor: c.canvas,
    textTheme: text,
    splashFactory: InkSparkle.splashFactory,
    appBarTheme: AppBarTheme(
      backgroundColor: c.canvas,
      foregroundColor: c.text,
      elevation: 0,
      scrolledUnderElevation: 0,
      centerTitle: false,
      systemOverlayStyle: brightness == Brightness.dark
          ? SystemUiOverlayStyle.light.copyWith(statusBarColor: Colors.transparent, systemNavigationBarColor: c.canvas)
          : SystemUiOverlayStyle.dark.copyWith(statusBarColor: Colors.transparent, systemNavigationBarColor: c.canvas),
      titleTextStyle: text.titleLarge,
    ),
    iconTheme: IconThemeData(color: c.text, size: 22),
    sliderTheme: SliderThemeData(
      activeTrackColor: c.accent,
      inactiveTrackColor: c.track,
      thumbColor: c.surface,
      overlayColor: c.accent.withValues(alpha: 0.10),
      trackHeight: 4,
      thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 10, elevation: 2, pressedElevation: 3),
      showValueIndicator: ShowValueIndicator.never,
      activeTickMarkColor: c.onAccent.withValues(alpha: 0.6),
      inactiveTickMarkColor: c.faint,
    ),
    switchTheme: SwitchThemeData(
      thumbColor: WidgetStateProperty.all(Colors.white),
      trackColor: WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.selected) ? c.accent : c.track),
      trackOutlineColor: WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.selected) ? c.accent : c.outline),
      thumbIcon: WidgetStateProperty.all(null),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        backgroundColor: c.pill,
        foregroundColor: c.onPill,
        disabledBackgroundColor: c.raised,
        shape: buttonShape,
        minimumSize: const Size(0, 46),
        textStyle: text.labelLarge,
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
        elevation: 0,
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        foregroundColor: c.text,
        backgroundColor: c.surface,
        side: BorderSide(color: c.outline),
        shape: buttonShape,
        minimumSize: const Size(0, 46),
        textStyle: text.labelLarge,
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(foregroundColor: c.text, textStyle: text.labelLarge, shape: buttonShape),
    ),
    iconButtonTheme: IconButtonThemeData(
      style: IconButton.styleFrom(foregroundColor: c.text, shape: buttonShape),
    ),
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      backgroundColor: c.pill,
      contentTextStyle: text.bodyMedium?.copyWith(color: c.onPill),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(Shape.md)),
      elevation: 0,
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: c.sheet,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(Shape.xl), side: BorderSide(color: c.outline)),
      titleTextStyle: text.titleLarge,
      contentTextStyle: text.bodyMedium?.copyWith(color: c.textMuted),
    ),
    bottomSheetTheme: const BottomSheetThemeData(
      backgroundColor: Colors.transparent,
      modalBackgroundColor: Colors.transparent,
      elevation: 0,
    ),
    dividerTheme: DividerThemeData(color: c.outline, thickness: 1, space: 1),
    listTileTheme: ListTileThemeData(
      iconColor: c.textMuted,
      titleTextStyle: text.bodyLarge,
      subtitleTextStyle: text.bodySmall,
      contentPadding: EdgeInsets.zero,
    ),
    progressIndicatorTheme: ProgressIndicatorThemeData(color: c.accent, linearTrackColor: c.track, circularTrackColor: c.track),
    textSelectionTheme: TextSelectionThemeData(cursorColor: c.accent, selectionHandleColor: c.accent),
    pageTransitionsTheme: const PageTransitionsTheme(builders: {
      TargetPlatform.android: PredictiveBackPageTransitionsBuilder(),
    }),
  );
}
