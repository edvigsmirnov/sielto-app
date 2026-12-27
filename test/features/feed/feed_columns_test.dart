import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sielto/core/settings/settings_providers.dart';
import 'package:sielto/features/feed/feed_columns.dart';

import '../../support/test_app.dart';

void main() {
  test('every move of a dragged edge counts, also within one frame', () async {
    final ProviderContainer container = ProviderContainer(
      overrides: [
        localSettingsProvider.overrideWithValue(await freshSettings()),
      ],
    );
    addTearDown(container.dispose);
    final FeedColumnsController columns = container.read(
      feedColumnsProvider.notifier,
    );

    for (int i = 0; i < 4; i++) {
      columns.widen(FeedColumn.note, 20);
    }

    expect(
      container.read(feedColumnsProvider).widthOf(FeedColumn.note),
      FeedColumn.note.initialWidth + 80,
    );
  });

  test('widths and hidden columns survive a round trip', () {
    final FeedColumnLayout layout = const FeedColumnLayout()
        .withWidth(FeedColumn.note, 260)
        .toggled(FeedColumn.kind);
    final FeedColumnLayout back = FeedColumnLayout.decode(layout.encode());
    expect(back, layout);
    expect(back.widthOf(FeedColumn.note), 260);
    expect(back.widthOf(FeedColumn.date), FeedColumn.date.initialWidth);
    expect(back.shown, isNot(contains(FeedColumn.kind)));
  });

  test('widths stay within bounds', () {
    final FeedColumnLayout layout = const FeedColumnLayout()
        .withWidth(FeedColumn.note, 4)
        .withWidth(FeedColumn.amount, 9000);
    expect(layout.widthOf(FeedColumn.note), FeedColumn.minWidth);
    expect(layout.widthOf(FeedColumn.amount), FeedColumn.maxWidth);
  });

  test('a damaged setting falls back to the defaults', () {
    expect(FeedColumnLayout.decode('{"widths": 3'), const FeedColumnLayout());
    expect(FeedColumnLayout.decode('[1]'), const FeedColumnLayout());
  });

  test('fitting gives every column its contents when there is room', () {
    final FeedColumnLayout fitted = const FeedColumnLayout().fitted(
      2000,
      (FeedColumn c) => switch (c) {
        FeedColumn.note => 9000,
        FeedColumn.date => 10,
        _ => 200,
      },
    );
    expect(fitted.widths, <FeedColumn, double>{
      FeedColumn.date: FeedColumn.minWidth,
      FeedColumn.category: 200,
      FeedColumn.kind: 200,
      FeedColumn.note: FeedColumn.maxWidth,
      FeedColumn.amount: 200,
      FeedColumn.left: 200,
    });
  });

  test('fitting without room narrows the note and drops no column', () {
    const FeedColumnLayout layout = FeedColumnLayout();
    const double width = 1000;
    expect(layout.shownIn(width), FeedColumn.values);

    final FeedColumnLayout fitted = layout.fitted(width, (_) => 150);

    expect(fitted.shownIn(width), FeedColumn.values);
    expect(fitted.widths, <FeedColumn, double>{
      FeedColumn.date: 150,
      FeedColumn.category: 150,
      FeedColumn.kind: 150,
      // What five columns of 150 leave beside the title.
      FeedColumn.note: width - FeedColumnLayout.titleMin - 5 * 150,
      FeedColumn.amount: 150,
      FeedColumn.left: 150,
    });
  });

  test('fitting also fits a column that comes back into view', () {
    const double width = 850;
    const FeedColumnLayout layout = FeedColumnLayout();
    expect(layout.shownIn(width), isNot(contains(FeedColumn.note)));

    final FeedColumnLayout fitted = layout.fitted(width, (_) => 80);

    expect(fitted.shownIn(width), contains(FeedColumn.note));
    expect(fitted.widthOf(FeedColumn.note), 80);
  });

  test('fitting never cuts the amount in a table too narrow for it', () {
    const double width = 200;
    const FeedColumnLayout layout = FeedColumnLayout();
    expect(layout.shownIn(width), <FeedColumn>[FeedColumn.amount]);

    expect(layout.fitted(width, (_) => 90).widthOf(FeedColumn.amount), 90);
  });

  test('fitting leaves a hidden column hidden at its width', () {
    final FeedColumnLayout fitted = const FeedColumnLayout()
        .toggled(FeedColumn.note)
        .fitted(2000, (_) => 200);
    expect(fitted.shown, isNot(contains(FeedColumn.note)));
    expect(fitted.widthOf(FeedColumn.note), FeedColumn.note.initialWidth);
  });

  test('a column fits only the room beside the others', () {
    const FeedColumnLayout layout = FeedColumnLayout();
    const double width = 1000;
    final double room = layout.roomFor(FeedColumn.note, width);
    final FeedColumnLayout wider = layout.withWidth(FeedColumn.note, room);
    expect(wider.shownIn(width), layout.shownIn(width));
    expect(
      layout
          .withWidth(FeedColumn.note, room + 1)
          .shownIn(width)
          .contains(FeedColumn.note),
      isFalse,
    );
  });
}
