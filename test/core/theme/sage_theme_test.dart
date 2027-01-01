import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sielto/core/theme/sage_theme.dart';
import 'package:sielto/core/theme/sage_tokens.dart';

import 'sage_contrast.dart';

/// Token and theme invariants.
void main() {
  group('theme wiring', () {
    test('both themes expose the token set', () {
      expect(SageTheme.light.extension<SageColors>(), same(SageColors.light));
      expect(SageTheme.dark.extension<SageColors>(), same(SageColors.dark));
    });

    test('brightness matches the palette it was built from', () {
      expect(SageTheme.light.brightness, Brightness.light);
      expect(SageTheme.dark.brightness, Brightness.dark);
    });

    test('scaffold sits on the surface token, never a Material default', () {
      expect(SageTheme.light.scaffoldBackgroundColor, SageColors.light.surface);
      expect(SageTheme.dark.scaffoldBackgroundColor, SageColors.dark.surface);
    });
  });

  group('the brand pair', () {
    test('accent and accentOn swap', () {
      expect(SageColors.light.accent, SageBrand.night);
      expect(SageColors.light.accentOn, SageBrand.leaf);
      expect(SageColors.dark.accent, SageBrand.leaf);
      expect(SageColors.dark.accentOn, SageBrand.night);
    });

    test('the filled button and the switch use that pair', () {
      for (final (ThemeData theme, SageColors c) in <(ThemeData, SageColors)>[
        (SageTheme.light, SageColors.light),
        (SageTheme.dark, SageColors.dark),
      ]) {
        final ButtonStyle? style = theme.filledButtonTheme.style;
        expect(style?.backgroundColor?.resolve(<WidgetState>{}), c.accent);
        expect(style?.foregroundColor?.resolve(<WidgetState>{}), c.accentOn);
        expect(theme.colorScheme.primary, c.accent);
      }
    });
  });

  group('roles swap, hues do not', () {
    test('accentStrong moves to the opposite end of the ramp', () {
      expect(
        SageColors.dark.accentStrong.computeLuminance(),
        greaterThan(SageColors.light.accentStrong.computeLuminance()),
      );
    });

    test('grounds keep a green bias rather than going neutral grey', () {
      // The green channel leads in every ground.
      for (final Color ground in <Color>[
        SageColors.dark.canvas,
        SageColors.dark.surface,
        SageColors.dark.card,
        SageColors.dark.cardRaised,
      ]) {
        expect(
          ground.g,
          greaterThan(ground.r),
          reason: 'ground lost its green bias',
        );
        expect(
          ground.g,
          greaterThan(ground.b),
          reason: 'ground lost its green bias',
        );
      }
    });
  });

  group('elevation changes mechanism', () {
    test('light lifts with shadow, dark with a lighter ground', () {
      expect(
        SageColors.light.cardRaised,
        SageColors.light.card,
        reason: 'light elevation is carried by shadow, not by a second ground',
      );
      expect(
        SageColors.dark.cardRaised.computeLuminance(),
        greaterThan(SageColors.dark.card.computeLuminance()),
        reason: 'dark elevation needs a genuinely lighter surface, shadows are invisible',
      );
    });
  });

  group('contrast', () {
    // Nothing qualifies as WCAG large text.
    const double aaNormal = 4.5;

    for (final (String label, SageColors c) in <(String, SageColors)>[
      ('light', SageColors.light),
      ('dark', SageColors.dark),
    ]) {
      test('$label — primary text clears AA on every ground', () {
        for (final (String name, Color ground) in <(String, Color)>[
          ('canvas', c.canvas),
          ('surface', c.surface),
          ('card', c.card),
          ('cardRaised', c.cardRaised),
        ]) {
          expect(
            contrastRatio(c.ink, ground),
            greaterThanOrEqualTo(aaNormal),
            reason: 'ink on $name',
          );
          expect(
            contrastRatio(c.inkHeading, ground),
            greaterThanOrEqualTo(aaNormal),
            reason: 'inkHeading on $name',
          );
        }
      });

      test('$label — action and semantic text clears AA on card', () {
        expect(
          contrastRatio(c.accentStrong, c.card),
          greaterThanOrEqualTo(aaNormal),
          reason: 'accentStrong on card',
        );
        expect(
          contrastRatio(c.danger, c.card),
          greaterThanOrEqualTo(aaNormal),
          reason: 'danger on card',
        );
        expect(
          contrastRatio(c.warning, c.card),
          greaterThanOrEqualTo(aaNormal),
          reason: 'warning on card',
        );
      });

      test('$label — secondary and label text clears AA', () {
        for (final (String name, Color ground) in <(String, Color)>[
          ('canvas', c.canvas),
          ('surface', c.surface),
          ('card', c.card),
        ]) {
          expect(
            contrastRatio(c.inkSecondary, ground),
            greaterThanOrEqualTo(aaNormal),
            reason: 'inkSecondary on $name',
          );
          expect(
            contrastRatio(c.inkLabel, ground),
            greaterThanOrEqualTo(aaNormal),
            reason: 'inkLabel on $name',
          );
        }
      });

      test('$label — the ink hierarchy stays ordered', () {
        final double primary = contrastRatio(c.ink, c.card);
        final double secondary = contrastRatio(c.inkSecondary, c.card);
        final double small = contrastRatio(c.inkLabel, c.card);
        expect(primary, greaterThan(secondary), reason: 'ink vs inkSecondary');
        expect(
          secondary,
          greaterThan(small),
          reason: 'inkSecondary vs inkLabel',
        );
      });

      test('$label — text on tinted grounds clears AA', () {
        expect(
          contrastRatio(c.ink, c.accentTint),
          greaterThanOrEqualTo(aaNormal),
          reason: 'ink on accentTint',
        );
        expect(
          contrastRatio(c.ink, c.dangerTint),
          greaterThanOrEqualTo(aaNormal),
          reason: 'ink on dangerTint',
        );
        expect(
          contrastRatio(c.warning, c.dangerTint),
          greaterThanOrEqualTo(aaNormal),
          reason: 'warning on dangerTint, an overdue row',
        );
        expect(
          contrastRatio(c.accentOn, c.accent),
          greaterThanOrEqualTo(aaNormal),
          reason: 'accentOn on a solid accent fill',
        );
      });
    }
  });
}
