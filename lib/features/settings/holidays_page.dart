import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:sielto/app/providers.dart';
import 'package:sielto/core/db/app_database.dart';
import 'package:sielto/core/db/repositories/holiday_repository.dart';
import 'package:sielto/core/format/context_format.dart';
import 'package:sielto/core/format/date_format.dart';
import 'package:sielto/core/holidays/countries.dart';
import 'package:sielto/core/holidays/holiday_source.dart';
import 'package:sielto/core/settings/settings_providers.dart';
import 'package:sielto/core/theme/sage_tokens.dart';
import 'package:sielto/core/ui/choice_field.dart';
import 'package:sielto/core/ui/detail_host.dart';
import 'package:sielto/core/ui/dialogs.dart';
import 'package:sielto/core/ui/form_fields.dart';
import 'package:sielto/core/ui/layout.dart';
import 'package:sielto/core/ui/leaf_loader.dart';
import 'package:sielto/core/ui/popover.dart';
import 'package:sielto/core/ui/sage_widgets.dart';
import 'package:sielto/domain/value/calendar_date.dart';
import 'package:sielto/features/periods/holiday_service.dart';

/// Settings → Weekends and holidays: the country's public holidays, read-only,
/// and the user's own days.
class HolidaysPage extends ConsumerWidget {
  const HolidaysPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final String? country = ref.watch(defaultCountryProvider);
    final bool offline = ref.watch(offlineModeProvider);
    final bool? consent = ref.watch(holidayConsentProvider);

    return Scaffold(
      backgroundColor: context.sage.surface,
      appBar: sageAppBar(context, title: Text(tr('holidays.title'))),
      body: ListView(
        padding: scrollPadding(
          context,
          const EdgeInsets.only(bottom: SageSpace.xl),
        ),
        children: <Widget>[
          SectionLabel(tr('holidays.country')),
          LinkTile(
            icon: Icons.public,
            title: _countryLabel(ref, country, context.locale.languageCode),
            subtitle: tr('holidays.countryHint'),
            onTap: () => _pickCountry(context, ref),
          ),
          if (country != null) _RegionTile(country: country),
          SwitchListTile.adaptive(
            secondary: const Icon(Icons.cloud_download_outlined),
            title: Text(tr('holidays.download')),
            subtitle: Text(
              offline ? tr('common.blockedByOffline') : tr('holidays.source'),
            ),
            value: !offline && (consent ?? false),
            // Inactive while offline mode is on.
            onChanged: offline
                ? null
                : (bool value) => ref
                      .read(holidayConsentProvider.notifier)
                      .set(allowed: value),
          ),

          const SizedBox(height: SageSpace.md),
          SectionLabel(tr('holidays.publicTitle')),
          _PublicHolidays(country: country),

          const SizedBox(height: SageSpace.md),
          SectionLabel(tr('holidays.customTitle')),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: SageSpace.gutter),
            child: Text(
              tr('holidays.customWarning'),
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ),
          const SizedBox(height: SageSpace.sm),
          const _CustomDays(),
          Padding(
            padding: const EdgeInsets.all(SageSpace.gutter),
            child: DashedButton(
              label: '+ ${tr('holidays.addDay')}',
              onTap: () => markNonWorkingDay(context, ref),
            ),
          ),
        ],
      ),
    );
  }

  String _countryLabel(WidgetRef ref, String? code, String language) {
    if (code == null) return tr('holidays.noCountry');
    final List<HolidayCountry> all =
        ref.watch(holidayCountriesProvider(language)).value ??
        const <HolidayCountry>[];
    final String name = all.nameOf(code);
    return name == code ? code : '$name ($code)';
  }

  Future<void> _pickCountry(BuildContext context, WidgetRef ref) async {
    final String? previous = ref.read(defaultCountryProvider);
    final (String?,)? picked = await showAdaptiveSheet<(String?,)>(
      context,
      dragHandle: true,
      builder: (BuildContext _) => const _CountryPicker(),
    );
    if (picked == null) return;

    final String? code = picked.$1;
    await ref.read(defaultCountryProvider.notifier).set(code);
    // The first country choice asks for download consent.
    if (code != null &&
        previous == null &&
        ref.read(holidayConsentProvider) == null &&
        context.mounted) {
      await askHolidayConsent(context, ref);
    }
  }
}

/// Asked once, when a country is first chosen.
Future<void> askHolidayConsent(BuildContext context, WidgetRef ref) async {
  final bool allowed = await confirmDialog(
    context,
    title: tr('holidays.consentTitle'),
    body: tr('holidays.consentBody'),
    confirmLabel: tr('holidays.consentAllow'),
  );
  await ref.read(holidayConsentProvider.notifier).set(allowed: allowed);
}

/// Adds a non-working day: a date, then an optional name. Shared with the Feed
/// and Calendar menus.
Future<void> markNonWorkingDay(
  BuildContext context,
  WidgetRef ref, {
  CalendarDate? initial,
  bool askDate = true,
}) async {
  final CalendarDate today = ref.read(spaceClockProvider).today();
  CalendarDate date = initial ?? today;

  if (askDate) {
    final CalendarDate? picked = await pickDate(context, date);
    if (picked == null || !context.mounted) return;
    date = picked;
  }

  final String? title = await _askDayTitle(context);
  if (title == null) return;

  await ref
      .read(repositoriesProvider)
      .customDays
      .add(
        date: date,
        title: title.isEmpty ? null : title,
        // Same country as the resolved calendar.
        countryCode:
            ref.read(currentSpaceProvider)?.countryCode ??
            ref.read(defaultCountryProvider),
      );
  ref.invalidate(periodRefreshProvider);
}

/// Empty string: no name. Null: cancelled.
Future<String?> _askDayTitle(BuildContext context) => textDialog(
  context,
  title: tr('holidays.dayTitle'),
  hint: tr('holidays.dayTitleHint'),
  maxLength: TextLimits.dayTitle,
  maxLines: 5,
  capitalization: TextCapitalization.sentences,
);

typedef _YearHolidays = ({
  List<CalendarDate>? days,
  Map<CalendarDate, List<String>> names,
});

/// Names are bundled; fetched years have none. Reruns after a fetch.
final _yearHolidaysProvider = FutureProvider.autoDispose
    .family<_YearHolidays, ({String country, String language, int year})>((
      Ref ref,
      ({String country, String language, int year}) key,
    ) async {
      ref.watch(resolvedCalendarProvider);
      return (
        days: await ref
            .read(repositoriesProvider)
            .holidays
            .cached(
              cacheKey(key.country, ref.watch(holidayRegionProvider)),
              key.year,
            ),
        names: await const HolidayBundle().namesFor(
          key.country,
          language: key.language,
        ),
      );
    });

/// Shown only for a country with regional holidays.
class _RegionTile extends ConsumerWidget {
  const _RegionTile({required this.country});

  final String country;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final List<HolidayCountry> regions =
        ref
            .watch(
              holidayRegionsProvider((
                country: country,
                language: context.locale.languageCode,
              )),
            )
            .value ??
        const <HolidayCountry>[];
    if (regions.isEmpty) return const SizedBox.shrink();

    final String? region = ref.watch(holidayRegionProvider);
    String labelOf(String? code) =>
        code == null ? tr('holidays.wholeCountry') : regions.nameOf(code);

    return LinkTile(
      icon: Icons.map_outlined,
      title: labelOf(region),
      subtitle: tr('holidays.region'),
      onTap: () async {
        final (String?,)? picked = await pickChoice<String?>(
          context,
          title: tr('holidays.region'),
          options: <String?>[
            null,
            for (final HolidayCountry r in regions) r.code,
          ],
          value: region,
          labelOf: labelOf,
        );
        if (picked == null) return;
        await ref.read(holidayRegionProvider.notifier).set(picked.$1);
      },
    );
  }
}

/// This year's public holidays for the default country.
class _PublicHolidays extends ConsumerWidget {
  const _PublicHolidays({required this.country});

  final String? country;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (country == null) {
      return _Note(tr('holidays.noCountryBody'));
    }

    final int year = ref.watch(spaceClockProvider).today().year;
    final AsyncValue<ResolvedCalendar> refresh = ref.watch(
      resolvedCalendarProvider,
    );

    final AsyncValue<_YearHolidays> loaded = ref.watch(
      _yearHolidaysProvider((
        country: country!,
        language: context.locale.languageCode,
        year: year,
      )),
    );
    if (refresh.isLoading || !loaded.hasValue) {
      return const Padding(
        padding: EdgeInsets.all(SageSpace.md),
        child: Center(child: LeafLoader(size: 40)),
      );
    }

    final List<CalendarDate>? days = loaded.value!.days;
    final Map<CalendarDate, List<String>> names = loaded.value!.names;
    if (days == null || days.isEmpty) {
      // Empty: a year beyond the bundle, not downloaded.
      final ResolvedCalendar? resolved = refresh.value;
      final bool blocked =
          resolved != null &&
          resolved.missingYears.contains(year) &&
          !(ref.watch(holidayConsentProvider) ?? false);
      return _Note(
        tr(blocked ? 'holidays.needsDownload' : 'holidays.notLoaded'),
      );
    }
    return Column(
      children: <Widget>[
        for (final CalendarDate day in days)
          ListTile(
            dense: true,
            leading: Icon(
              Icons.event_busy_outlined,
              size: 20,
              color: context.sage.inkLabel,
            ),
            title: Text(names[day]?.firstOrNull ?? tr('calendar.holiday')),
            subtitle: Text(
              <String>[
                ...?names[day]?.skip(1),
                context.dates.weekdayAndDate(day),
              ].join('\n'),
            ),
          ),
      ],
    );
  }
}

/// User-marked days, each with a delete.
class _CustomDays extends ConsumerWidget {
  const _CustomDays();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final List<CustomNonWorkingDay> days =
        ref.watch(customNonWorkingDaysProvider).value ??
        const <CustomNonWorkingDay>[];
    if (days.isEmpty) return _Note(tr('holidays.noCustomDays'));

    final DateLabels dates = context.dates;
    final CalendarDate today = ref.watch(spaceClockProvider).today();
    String when(CalendarDate date) =>
        dates.weekdayAndDate(date, reference: today);
    return Column(
      children: <Widget>[
        for (final CustomNonWorkingDay day in days)
          ListTile(
            dense: true,
            leading: Icon(
              Icons.event_busy,
              size: 20,
              color: context.sage.accentStrong,
            ),
            title: Text(day.title ?? when(day.date)),
            subtitle: day.title == null ? null : Text(when(day.date)),
            trailing: IconButton(
              icon: const Icon(Icons.close, size: 20),
              tooltip: tr('common.delete'),
              onPressed: () =>
                  _delete(context, day, day.title ?? when(day.date)),
            ),
          ),
      ],
    );
  }

  Future<void> _delete(
    BuildContext context,
    CustomNonWorkingDay day,
    String shownTitle,
  ) async {
    // Undo can be tapped after the page has closed.
    final ProviderContainer container = ProviderScope.containerOf(
      context,
      listen: false,
    );
    final CustomNonWorkingDayRepository days = container
        .read(repositoriesProvider)
        .customDays;
    await days.remove(day.id);
    container.invalidate(periodRefreshProvider);
    if (!context.mounted) return;
    showUndoSnackbar(
      context,
      message: tr(
        'holidays.dayDeleted',
        namedArgs: <String, String>{'title': shownTitle},
      ),
      onUndo: () async {
        await days.add(
          date: day.date,
          title: day.title,
          countryCode: day.countryCode,
        );
        container.invalidate(periodRefreshProvider);
      },
    );
  }
}

class _Note extends StatelessWidget {
  const _Note(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(
      horizontal: SageSpace.gutter,
      vertical: SageSpace.sm,
    ),
    child: Text(text, style: Theme.of(context).textTheme.bodySmall),
  );
}

class _CountryPicker extends ConsumerStatefulWidget {
  const _CountryPicker();

  @override
  ConsumerState<_CountryPicker> createState() => _CountryPickerState();
}

class _CountryPickerState extends ConsumerState<_CountryPicker> {
  String _query = '';

  @override
  Widget build(BuildContext context) {
    final List<HolidayCountry> all =
        ref
            .watch(holidayCountriesProvider(context.locale.languageCode))
            .value ??
        const <HolidayCountry>[];
    final String query = _query.trim().toLowerCase();
    final List<HolidayCountry> shown = query.isEmpty
        ? all
        : all
              .where(
                (HolidayCountry c) =>
                    c.name.toLowerCase().contains(query) ||
                    c.code.toLowerCase().contains(query),
              )
              .toList();

    final String? chosen = ref.watch(defaultCountryProvider);
    final Widget check = Icon(Icons.check, color: context.sage.accentStrong);
    final double keyboard = MediaQuery.viewInsetsOf(context).bottom;
    return SafeArea(
      child: Padding(
        padding: EdgeInsets.fromLTRB(
          SageSpace.gutter,
          0,
          SageSpace.gutter,
          SageSpace.md + keyboard,
        ),
        child: SizedBox(
          height: (MediaQuery.sizeOf(context).height - keyboard) * 0.75,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              SheetTitle(tr('holidays.country')),
              const SizedBox(height: SageSpace.md),
              TextField(
                decoration: InputDecoration(
                  prefixIcon: const Icon(Icons.search, size: 20),
                  hintText: tr('holidays.searchCountry'),
                  isDense: true,
                ),
                onChanged: (String value) => setState(() => _query = value),
              ),
              const SizedBox(height: SageSpace.sm),
              ListTile(
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: SageSpace.sm,
                ),
                title: Text(tr('holidays.noCountry')),
                subtitle: Text(tr('holidays.noCountryBody')),
                selected: chosen == null,
                trailing: chosen == null ? check : null,
                onTap: () => Navigator.of(context).pop(const (null,)),
              ),
              const Hairline(),
              Expanded(
                child: shown.isEmpty && all.isNotEmpty
                    ? EmptyState(message: tr('holidays.noCountryFound'))
                    : ListView.builder(
                        itemCount: shown.length,
                        itemBuilder: (BuildContext context, int index) {
                          final HolidayCountry country = shown[index];
                          final bool selected = country.code == chosen;
                          return ListTile(
                            contentPadding: const EdgeInsets.symmetric(
                              horizontal: SageSpace.sm,
                            ),
                            dense: true,
                            selected: selected,
                            title: Text(country.name),
                            trailing: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: <Widget>[
                                Text(
                                  country.code,
                                  style: Theme.of(context).textTheme.labelSmall,
                                ),
                                if (selected) ...<Widget>[
                                  const SizedBox(width: SageSpace.sm),
                                  check,
                                ],
                              ],
                            ),
                            onTap: () =>
                                Navigator.of(context).pop((country.code,)),
                          );
                        },
                      ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
