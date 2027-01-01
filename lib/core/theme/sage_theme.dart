import 'package:material_ui/material_ui.dart';
import 'package:sielto/core/theme/sage_tokens.dart';
import 'package:sielto/core/ui/layout.dart';

/// Light and dark [ThemeData] from [SageColors].
abstract final class SageTheme {
  static final ThemeData light = _build(SageColors.light, Brightness.light);

  static final ThemeData dark = _build(SageColors.dark, Brightness.dark);

  static ThemeData _build(SageColors c, Brightness brightness) {
    final ColorScheme scheme = ColorScheme(
      brightness: brightness,
      // Switches, cursor and selection use the filled-button pair.
      primary: c.accent,
      onPrimary: c.accentOn,
      primaryContainer: c.accentTint,
      onPrimaryContainer: c.inkHeading,
      secondary: c.accent,
      onSecondary: c.accentOn,
      secondaryContainer: c.accentTintAlt,
      onSecondaryContainer: c.inkHeading,
      tertiary: c.sand,
      onTertiary: c.ink,
      error: c.danger,
      onError: c.card,
      errorContainer: c.dangerTint,
      onErrorContainer: c.ink,
      surface: c.card,
      onSurface: c.ink,
      surfaceContainerLowest: c.canvas,
      surfaceContainerLow: c.surface,
      surfaceContainer: c.card,
      surfaceContainerHigh: c.cardRaised,
      surfaceContainerHighest: c.cardRaised,
      onSurfaceVariant: c.inkSecondary,
      outline: c.border,
      outlineVariant: c.hairline,
    );

    // System font. Sizes are the design mock scaled by ~1.2.
    final TextTheme text = TextTheme(
      // Dashboard hero figure.
      displaySmall: TextStyle(
        fontSize: 40,
        fontWeight: FontWeight.w700,
        height: 1.1,
        letterSpacing: -0.5,
        color: c.ink,
      ),
      // Screen and section headings.
      titleLarge: TextStyle(
        fontSize: 24,
        fontWeight: FontWeight.w700,
        height: 1.2,
        color: c.inkHeading,
      ),
      titleMedium: TextStyle(
        fontSize: 20,
        fontWeight: FontWeight.w700,
        height: 1.25,
        color: c.inkHeading,
      ),
      titleSmall: TextStyle(
        fontSize: 16,
        fontWeight: FontWeight.w700,
        height: 1.3,
        color: c.ink,
      ),
      // List rows, form values.
      bodyLarge: TextStyle(
        fontSize: 16,
        fontWeight: FontWeight.w500,
        color: c.ink,
      ),
      bodyMedium: TextStyle(
        fontSize: 14,
        fontWeight: FontWeight.w400,
        color: c.inkSecondary,
      ),
      bodySmall: TextStyle(
        fontSize: 13,
        fontWeight: FontWeight.w400,
        height: 1.4,
        color: c.inkSecondary,
      ),
      // Uppercase field labels.
      labelSmall: TextStyle(
        fontSize: 11,
        fontWeight: FontWeight.w600,
        letterSpacing: 0.4,
        color: c.inkLabel,
      ),
      labelMedium: TextStyle(
        fontSize: 13,
        fontWeight: FontWeight.w600,
        color: c.inkLabel,
      ),
      labelLarge: TextStyle(
        fontSize: 14,
        fontWeight: FontWeight.w600,
        color: c.ink,
      ),
    );

    return ThemeData(
      useMaterial3: true,
      brightness: brightness,
      colorScheme: scheme,
      scaffoldBackgroundColor: c.surface,
      canvasColor: c.canvas,
      dividerColor: c.hairline,
      // FocusRing is the one focus indicator.
      focusColor: Colors.transparent,
      textTheme: text,
      extensions: <ThemeExtension<dynamic>>[c],
      pageTransitionsTheme: const PageTransitionsTheme(
        builders: <TargetPlatform, PageTransitionsBuilder>{
          TargetPlatform.android: _SnappyZoom(),
          TargetPlatform.linux: _SnappyZoom(desktop: true),
          TargetPlatform.windows: _SnappyZoom(desktop: true),
        },
      ),
      dividerTheme: DividerThemeData(color: c.hairline, thickness: 1, space: 1),
      cardTheme: CardThemeData(
        color: c.card,
        // Shadow on light, lighter ground on dark.
        elevation: brightness == Brightness.light ? 1 : 0,
        shadowColor: brightness == Brightness.light
            ? const Color(0x14000000)
            : Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(SageRadius.card),
          side: brightness == Brightness.dark
              ? BorderSide(color: c.hairline)
              : BorderSide.none,
        ),
        margin: EdgeInsets.zero,
      ),
      appBarTheme: AppBarTheme(
        backgroundColor: c.surface,
        foregroundColor: c.inkHeading,
        elevation: 0,
        scrolledUnderElevation: 0,
        centerTitle: false,
        titleTextStyle: text.titleLarge,
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          backgroundColor: c.accent,
          foregroundColor: c.accentOn,
          textStyle: text.labelLarge,
          padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 20),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(SageRadius.button),
          ),
        ).copyWith(overlayColor: _noFocusWash),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          foregroundColor: c.accentStrong,
          textStyle: text.labelLarge,
          side: BorderSide(color: c.border),
          padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 20),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(SageRadius.button),
          ),
        ).copyWith(overlayColor: _noFocusWash),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(
          foregroundColor: c.accentStrong,
          textStyle: text.labelLarge,
        ).copyWith(overlayColor: _noFocusWash),
      ),
      iconButtonTheme: const IconButtonThemeData(
        style: ButtonStyle(overlayColor: _noFocusWash),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: c.card,
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 14,
          vertical: 12,
        ),
        labelStyle: text.labelSmall,
        errorMaxLines: 3,
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(SageRadius.input),
          borderSide: BorderSide(color: c.border),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(SageRadius.input),
          borderSide: BorderSide(color: c.border),
        ),
        disabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(SageRadius.input),
          borderSide: BorderSide(color: c.border),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(SageRadius.input),
          borderSide: BorderSide(color: c.accent, width: 1.5),
        ),
        errorBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(SageRadius.input),
          borderSide: BorderSide(color: c.danger),
        ),
      ),
      chipTheme: ChipThemeData(
        backgroundColor: c.accentTintAlt,
        labelStyle: text.labelMedium,
        side: BorderSide.none,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(SageRadius.pill),
        ),
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: c.card,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(SageRadius.card),
        ),
      ),
      bottomSheetTheme: BottomSheetThemeData(
        backgroundColor: c.surface,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(
            top: Radius.circular(SageRadius.sheet),
          ),
        ),
      ),
      snackBarTheme: SnackBarThemeData(
        backgroundColor: c.cardRaised,
        contentTextStyle: text.bodyLarge,
        actionTextColor: c.accentStrong,
        behavior: SnackBarBehavior.floating,
        elevation: 6,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(SageRadius.button),
          side: BorderSide(color: c.border),
        ),
      ),
      navigationBarTheme: NavigationBarThemeData(
        backgroundColor: c.surface,
        indicatorColor: c.accentTint,
        elevation: 0,
        labelTextStyle: WidgetStatePropertyAll<TextStyle?>(text.labelMedium),
      ),
      navigationRailTheme: NavigationRailThemeData(
        backgroundColor: c.surface,
        indicatorColor: c.accentTint,
        elevation: 0,
        selectedLabelTextStyle: text.labelMedium,
        unselectedLabelTextStyle: text.labelMedium,
      ),
      listTileTheme: ListTileThemeData(
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(SageRadius.button),
        ),
        titleTextStyle: text.bodyLarge,
        subtitleTextStyle: text.bodySmall,
        contentPadding: const EdgeInsets.symmetric(
          horizontal: SageSpace.gutter,
        ),
      ),
    );
  }
}

/// The zoom transition, shortened to 260/220 ms, 150/120 on desktop. It
/// animates snapshots.
class _SnappyZoom extends ZoomPageTransitionsBuilder {
  const _SnappyZoom({this.desktop = false});

  final bool desktop;

  @override
  Duration get transitionDuration =>
      Duration(milliseconds: desktop ? 150 : 260);

  @override
  Duration get reverseTransitionDuration =>
      Duration(milliseconds: desktop ? 120 : 220);

  /// Wide, a pushed page is a centred column on the canvas.
  @override
  Widget buildTransitions<T>(
    PageRoute<T> route,
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) => super.buildTransitions(
    route,
    context,
    animation,
    secondaryAnimation,
    route.isFirst || route.settings.name == fullWindowRoute || !isWide(context)
        ? child
        : _Column(child: child),
  );
}

class _Column extends StatelessWidget {
  const _Column({required this.child});

  final Widget child;

  static const double _width = readableWidth + 2 * SageSpace.xl;

  @override
  Widget build(BuildContext context) {
    final SageColors sage = context.sage;
    return LayoutBuilder(
      builder: (BuildContext context, BoxConstraints box) =>
          box.maxWidth <= _width
          ? child
          : ColoredBox(
              color: sage.canvas,
              child: Center(
                child: Container(
                  constraints: const BoxConstraints(maxWidth: _width),
                  decoration: BoxDecoration(
                    border: Border.symmetric(
                      vertical: BorderSide(color: sage.hairline),
                    ),
                  ),
                  child: child,
                ),
              ),
            ),
    );
  }
}

// FocusRing is the one focus indicator; hover and press keep their wash.
const WidgetStateProperty<Color?> _noFocusWash =
    WidgetStateProperty<Color?>.fromMap(<WidgetStatesConstraint, Color?>{
      WidgetState.pressed: null,
      WidgetState.hovered: null,
      WidgetState.focused: Colors.transparent,
    });
