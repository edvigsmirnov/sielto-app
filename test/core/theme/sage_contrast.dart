import 'dart:math' as math;
import 'dart:ui';

/// WCAG 2.1 contrast helpers.

/// Composites a translucent [foreground] over an opaque [background].
Color composite(Color foreground, Color background) {
  final double a = foreground.a;
  double mix(double f, double b) => f * a + b * (1 - a);
  return Color.from(
    alpha: 1,
    red: mix(foreground.r, background.r),
    green: mix(foreground.g, background.g),
    blue: mix(foreground.b, background.b),
  );
}

/// [foreground] composited over [background]; 1.0 to 21.0.
double contrastRatio(Color foreground, Color background) {
  final double a = composite(foreground, background).computeLuminance();
  final double b = background.computeLuminance();
  final double lighter = math.max(a, b);
  final double darker = math.min(a, b);
  return (lighter + 0.05) / (darker + 0.05);
}
