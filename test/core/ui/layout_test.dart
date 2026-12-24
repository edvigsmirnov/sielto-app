import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sielto/core/ui/layout.dart';

/// Android at 200 %: body text doubles, sizes from 100 up stay as they are.
class _AndroidTextScaler extends TextScaler {
  const _AndroidTextScaler();

  @override
  double scale(double fontSize) => fontSize >= 100 ? fontSize : fontSize * 2;

  @override
  double get textScaleFactor => 2;
}

void main() {
  testWidgets('a size that holds text grows with Android body text', (
    WidgetTester tester,
  ) async {
    late double growth;
    late bool pinned;
    await tester.pumpWidget(
      MediaQuery(
        data: const MediaQueryData(
          size: Size(411, 800),
          textScaler: _AndroidTextScaler(),
        ),
        child: Builder(
          builder: (BuildContext context) {
            growth = textGrowth(context);
            pinned = canPinActions(context);
            return const SizedBox.shrink();
          },
        ),
      ),
    );

    expect(growth, 2);
    expect(pinned, isFalse, reason: '800 is under 2 x 420');
  });
}
