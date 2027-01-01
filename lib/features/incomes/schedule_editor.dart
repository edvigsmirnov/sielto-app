import 'dart:math' as math;

import 'package:easy_localization/easy_localization.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sielto/app/providers.dart';
import 'package:sielto/core/settings/settings_providers.dart';
import 'package:sielto/core/theme/sage_tokens.dart';
import 'package:sielto/core/ui/choice_field.dart';
import 'package:sielto/core/ui/detail_host.dart';
import 'package:sielto/core/ui/layout.dart';
import 'package:sielto/core/ui/sage_widgets.dart';
import 'package:sielto/domain/schedule/income_schedule.dart';
import 'package:sielto/domain/value/enums.dart';
import 'package:sielto/features/dashboard/figure_info.dart';
import 'package:sielto/features/help/help_page.dart';
import 'package:sielto/features/settings/holidays_page.dart';

/// Schedule fields as the form holds them. Keeps every type's fields, so
/// switching type back and forth keeps the answers.
@immutable
class ScheduleDraft {
  const ScheduleDraft({
    this.type = ScheduleType.fixedDate,
    this.fixedDay = 1,
    this.ordinal = WeekdayOrdinal.first,
    this.weekday = Weekday.monday,
    this.rangeStart = 23,
    this.rangeEnd = 25,
    this.boundaryAnchor = BoundaryAnchor.start,
    this.boundaryCount = 3,
  });

  final ScheduleType type;
  final int fixedDay;
  final WeekdayOrdinal ordinal;
  final Weekday weekday;
  final int rangeStart;
  final int rangeEnd;
  final BoundaryAnchor boundaryAnchor;
  final int boundaryCount;

  ScheduleDraft copyWith({
    ScheduleType? type,
    int? fixedDay,
    WeekdayOrdinal? ordinal,
    Weekday? weekday,
    int? rangeStart,
    int? rangeEnd,
    BoundaryAnchor? boundaryAnchor,
    int? boundaryCount,
  }) => ScheduleDraft(
    type: type ?? this.type,
    fixedDay: fixedDay ?? this.fixedDay,
    ordinal: ordinal ?? this.ordinal,
    weekday: weekday ?? this.weekday,
    rangeStart: rangeStart ?? this.rangeStart,
    rangeEnd: rangeEnd ?? this.rangeEnd,
    boundaryAnchor: boundaryAnchor ?? this.boundaryAnchor,
    boundaryCount: boundaryCount ?? this.boundaryCount,
  );

  IncomeSchedule get schedule => switch (type) {
    ScheduleType.fixedDate => FixedDateSchedule(fixedDay),
    ScheduleType.weekdayRule => WeekdayRuleSchedule(ordinal, weekday),
    ScheduleType.dateRange => DateRangeSchedule(rangeStart, rangeEnd),
    ScheduleType.boundaryDays => BoundaryDaysSchedule(
      boundaryAnchor,
      boundaryCount,
    ),
  };

  /// A range must not end before it starts.
  bool get isValid => type != ScheduleType.dateRange || rangeEnd >= rangeStart;

  /// Compares only the fields the chosen [type] uses.
  @override
  bool operator ==(Object other) {
    if (other is! ScheduleDraft || other.type != type) return false;
    return switch (type) {
      ScheduleType.fixedDate => other.fixedDay == fixedDay,
      ScheduleType.weekdayRule =>
        other.ordinal == ordinal && other.weekday == weekday,
      ScheduleType.dateRange =>
        other.rangeStart == rangeStart && other.rangeEnd == rangeEnd,
      ScheduleType.boundaryDays =>
        other.boundaryAnchor == boundaryAnchor &&
            other.boundaryCount == boundaryCount,
    };
  }

  @override
  int get hashCode => switch (type) {
    ScheduleType.fixedDate => Object.hash(type, fixedDay),
    ScheduleType.weekdayRule => Object.hash(type, ordinal, weekday),
    ScheduleType.dateRange => Object.hash(type, rangeStart, rangeEnd),
    ScheduleType.boundaryDays => Object.hash(
      type,
      boundaryAnchor,
      boundaryCount,
    ),
  };
}

/// Picks one of the four schedule types and its fields.
class ScheduleEditor extends StatelessWidget {
  const ScheduleEditor({
    required this.draft,
    required this.onChanged,
    super.key,
  });

  final ScheduleDraft draft;
  final ValueChanged<ScheduleDraft> onChanged;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        FieldLabel(tr('schedule.type')),
        for (final (ScheduleType left, ScheduleType right)
            in const <(ScheduleType, ScheduleType)>[
              (ScheduleType.fixedDate, ScheduleType.weekdayRule),
              (ScheduleType.dateRange, ScheduleType.boundaryDays),
            ]) ...<Widget>[
          _Pair(
            minWidth: 300,
            gap: SageSpace.sm,
            first: _chip(left),
            second: _chip(right),
          ),
          const SizedBox(height: SageSpace.sm),
        ],
        const SizedBox(height: SageSpace.sm),
        _fieldsFor(context),
        const SizedBox(height: SageSpace.md),
        UncertaintyNote(followsWeekday: draft.type == ScheduleType.weekdayRule),
      ],
    );
  }

  Widget _chip(ScheduleType type) => _TypeChip(
    type: type,
    selected: draft.type == type,
    onTap: () => onChanged(draft.copyWith(type: type)),
  );

  Widget _fieldsFor(BuildContext context) => switch (draft.type) {
    ScheduleType.fixedDate => _FixedDateFields(
      draft: draft,
      onChanged: onChanged,
    ),
    ScheduleType.weekdayRule => _WeekdayFields(
      draft: draft,
      onChanged: onChanged,
    ),
    ScheduleType.dateRange => _RangeFields(draft: draft, onChanged: onChanged),
    ScheduleType.boundaryDays => _BoundaryFields(
      draft: draft,
      onChanged: onChanged,
    ),
  };
}

/// Two widgets beside each other, or one under the other in less than
/// [minWidth], which grows with the text.
class _Pair extends StatelessWidget {
  const _Pair({
    required this.minWidth,
    required this.gap,
    required this.first,
    required this.second,
  });

  final double minWidth;
  final double gap;
  final Widget first;
  final Widget second;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (BuildContext context, BoxConstraints box) {
      final bool isNarrow = box.maxWidth < minWidth * textGrowth(context);
      return Flex(
        direction: isNarrow ? Axis.vertical : Axis.horizontal,
        mainAxisSize: isNarrow ? MainAxisSize.min : MainAxisSize.max,
        crossAxisAlignment: isNarrow
            ? CrossAxisAlignment.stretch
            : CrossAxisAlignment.center,
        spacing: gap,
        children: <Widget>[
          for (final Widget child in <Widget>[first, second])
            if (isNarrow) child else Expanded(child: child),
        ],
      );
    },
  );
}

class _TypeChip extends StatelessWidget {
  const _TypeChip({
    required this.type,
    required this.selected,
    required this.onTap,
  });

  final ScheduleType type;
  final bool selected;
  final VoidCallback onTap;

  static const double _minHeight = 58;

  /// Two lines of the label with the border.
  static const double _twoLines = 44;

  @override
  Widget build(BuildContext context) {
    final SageColors sage = context.sage;
    return Semantics(
      button: true,
      selected: selected,
      inMutuallyExclusiveGroup: true,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(SageRadius.button),
        child: Container(
          // The same for all chips.
          height: math.max(_minHeight, _twoLines * textGrowth(context)),
          padding: const EdgeInsets.symmetric(horizontal: 10),
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: selected ? sage.accent : sage.card,
            borderRadius: BorderRadius.circular(SageRadius.button),
            border: Border.all(color: selected ? sage.accent : sage.border),
          ),
          child: Text(
            tr('schedule.${type.name}.name'),
            textAlign: TextAlign.center,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: Theme.of(context).textTheme.labelLarge
                ?.copyWith(color: selected ? sage.accentOn : sage.inkSecondary),
          ),
        ),
      ),
    );
  }
}

/// How a date on a weekend or holiday resolves, with the way to the country
/// until one is chosen: no public holiday counts before.
class UncertaintyNote extends ConsumerWidget {
  const UncertaintyNote({this.followsWeekday = false, super.key});

  /// The chosen weekday counts as worked; only days off move it.
  final bool followsWeekday;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final String? country =
        ref.watch(currentSpaceProvider)?.countryCode ??
        ref.watch(defaultCountryProvider);
    return TintBox(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          NoteWithInfo(
            tr(
              followsWeekday
                  ? 'schedule.weekdayNote'
                  : 'schedule.uncertaintyNote',
            ),
            info: FigureInfo(
              title: tr('holidays.title'),
              what: tr(
                followsWeekday
                    ? 'schedule.weekdayInfo'
                    : 'schedule.uncertaintyInfo',
              ),
              topic: HelpTopic.periods,
            ),
          ),
          if (country == null)
            TextButton(
              onPressed: () => pushPage<void>(context, const HolidaysPage()),
              child: Text(tr('schedule.chooseCountry')),
            ),
        ],
      ),
    );
  }
}

/// "The 26th of every month."
class _FixedDateFields extends StatelessWidget {
  const _FixedDateFields({required this.draft, required this.onChanged});

  final ScheduleDraft draft;
  final ValueChanged<ScheduleDraft> onChanged;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: <Widget>[
      LabelledField(
        label: tr('schedule.dayOfMonth'),
        child: _DayPicker(
          title: tr('schedule.dayOfMonth'),
          value: draft.fixedDay,
          onChanged: (int day) => onChanged(draft.copyWith(fixedDay: day)),
        ),
      ),
      // Explains clamping in short months.
      if (draft.fixedDay >= 29)
        Padding(
          padding: const EdgeInsets.only(top: SageSpace.xs),
          child: Text(
            tr('schedule.shortMonthHint'),
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ),
    ],
  );
}

/// "The last Friday."
class _WeekdayFields extends StatelessWidget {
  const _WeekdayFields({required this.draft, required this.onChanged});

  final ScheduleDraft draft;
  final ValueChanged<ScheduleDraft> onChanged;

  @override
  Widget build(BuildContext context) => _Pair(
    minWidth: 340,
    gap: SageSpace.md,
    first: LabelledField(
      label: tr('schedule.ordinal'),
      child: ChoiceField<WeekdayOrdinal>(
        value: draft.ordinal,
        options: WeekdayOrdinal.values,
        labelOf: (WeekdayOrdinal o) => tr('ordinal.${o.name}'),
        title: tr('schedule.ordinal'),
        onChanged: (WeekdayOrdinal o) => onChanged(draft.copyWith(ordinal: o)),
      ),
    ),
    second: LabelledField(
      label: tr('schedule.weekday'),
      child: ChoiceField<Weekday>(
        value: draft.weekday,
        options: Weekday.values,
        labelOf: (Weekday w) => tr('weekday.${w.name}'),
        title: tr('schedule.weekday'),
        onChanged: (Weekday w) => onChanged(draft.copyWith(weekday: w)),
      ),
    ),
  );
}

/// "Between the 23rd and the 25th."
class _RangeFields extends StatelessWidget {
  const _RangeFields({required this.draft, required this.onChanged});

  final ScheduleDraft draft;
  final ValueChanged<ScheduleDraft> onChanged;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: <Widget>[
      Row(
        children: <Widget>[
          Expanded(
            child: LabelledField(
              label: tr('schedule.rangeStart'),
              child: _DayPicker(
                title: tr('schedule.rangeStart'),
                value: draft.rangeStart,
                onChanged: (int day) =>
                    onChanged(draft.copyWith(rangeStart: day)),
              ),
            ),
          ),
          const SizedBox(width: SageSpace.md),
          Expanded(
            child: LabelledField(
              label: tr('schedule.rangeEnd'),
              child: _DayPicker(
                title: tr('schedule.rangeEnd'),
                value: draft.rangeEnd,
                onChanged: (int day) =>
                    onChanged(draft.copyWith(rangeEnd: day)),
              ),
            ),
          ),
        ],
      ),
      const SizedBox(height: SageSpace.xs),
      Text(
        draft.isValid
            ? tr('schedule.latestDayRule')
            : tr('schedule.rangeInverted'),
        style: Theme.of(context).textTheme.bodySmall
            ?.copyWith(color: draft.isValid ? null : context.sage.danger),
      ),
    ],
  );
}

/// "The first three days of the month."
class _BoundaryFields extends StatelessWidget {
  const _BoundaryFields({required this.draft, required this.onChanged});

  final ScheduleDraft draft;
  final ValueChanged<ScheduleDraft> onChanged;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: <Widget>[
      LabelledField(
        label: tr('schedule.boundaryEnd'),
        child: SegmentedChoice<BoundaryAnchor>(
          values: BoundaryAnchor.values,
          selected: draft.boundaryAnchor,
          labelOf: (BoundaryAnchor a) => tr('boundary.${a.name}'),
          onChanged: (BoundaryAnchor a) =>
              onChanged(draft.copyWith(boundaryAnchor: a)),
        ),
      ),
      const SizedBox(height: SageSpace.md),
      LabelledField(
        label: tr('schedule.boundaryCount'),
        child: _Stepper(
          value: draft.boundaryCount,
          min: 1,
          max: BoundaryDaysSchedule.maxCount,
          onChanged: (int n) => onChanged(draft.copyWith(boundaryCount: n)),
        ),
      ),
      const SizedBox(height: SageSpace.xs),
      Text(
        tr('schedule.latestDayRule'),
        style: Theme.of(context).textTheme.bodySmall,
      ),
    ],
  );
}

/// Day of the month, 1 to 31.
class _DayPicker extends StatelessWidget {
  const _DayPicker({
    required this.title,
    required this.value,
    required this.onChanged,
  });

  final String title;
  final int value;
  final ValueChanged<int> onChanged;

  @override
  Widget build(BuildContext context) => ChoiceField<int>(
    value: value,
    options: <int>[for (int day = 1; day <= 31; day++) day],
    labelOf: (int day) => '$day',
    title: title,
    columns: 7,
    onChanged: onChanged,
  );
}

class _Stepper extends StatelessWidget {
  const _Stepper({
    required this.value,
    required this.min,
    required this.max,
    required this.onChanged,
  });

  final int value;
  final int min;
  final int max;
  final ValueChanged<int> onChanged;

  @override
  Widget build(BuildContext context) {
    final SageColors sage = context.sage;
    return Container(
      decoration: BoxDecoration(
        color: sage.card,
        borderRadius: BorderRadius.circular(SageRadius.input),
        border: Border.all(color: sage.border),
      ),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: <Widget>[
          IconButton(
            icon: const Icon(Icons.remove),
            tooltip: tr('schedule.fewerDays'),
            onPressed: value > min ? () => onChanged(value - 1) : null,
          ),
          Semantics(
            liveRegion: true,
            child: Text(
              '$value',
              style: Theme.of(context).textTheme.titleSmall,
            ),
          ),
          IconButton(
            icon: const Icon(Icons.add),
            tooltip: tr('schedule.moreDays'),
            onPressed: value < max ? () => onChanged(value + 1) : null,
          ),
        ],
      ),
    );
  }
}
