import 'package:material_ui/material_ui.dart';
import 'package:storize_app/l10n/app_localizations.dart';
import 'package:storize_app/ui/ui.dart';
import 'package:storize_domain/storize_domain.dart';
import 'package:storize_model/storize_model.dart';

/// How many items were saved on one day (FR-87). Highlights count as stories.
@immutable
class DayCounts {
  /// Creates counts.
  const DayCounts({this.stories = 0, this.posts = 0});

  /// Stories and highlight items.
  final int stories;

  /// Posts and reels.
  final int posts;

  /// Everything.
  int get total => stories + posts;

  @override
  bool operator ==(Object other) =>
      other is DayCounts && other.stories == stories && other.posts == posts;

  @override
  int get hashCode => Object.hash(stories, posts);

  @override
  String toString() => 'DayCounts($stories, $posts)';
}

DateTime _deviceLocal(DateTime t) => t.toLocal();

/// The key of a calendar day: a UTC date at midnight that stands for the
/// local calendar day [y]-[m]-[d]. (A UTC key has no DST gaps.)
DateTime calendarDayKey(int y, int m, int d) => DateTime.utc(y, m, d);

/// Counts [items] per local calendar day of `postedAt`. `toLocal` converts an
/// instant to local time; the default uses the device zone (tests pass a
/// fixed-offset function to cover DST changes).
Map<DateTime, DayCounts> countByLocalDay(
  Iterable<ContentWithMedia> items, {
  DateTime Function(DateTime) toLocal = _deviceLocal,
}) {
  final stories = <DateTime, int>{};
  final posts = <DateTime, int>{};
  for (final item in items) {
    final l = toLocal(item.content.postedAt);
    final key = calendarDayKey(l.year, l.month, l.day);
    final map = item.content.kind == ContentKind.post ? posts : stories;
    map[key] = (map[key] ?? 0) + 1;
  }
  return {
    for (final k in {...stories.keys, ...posts.keys})
      k: DayCounts(stories: stories[k] ?? 0, posts: posts[k] ?? 0),
  };
}

/// The Library calendar: one month at a time, days with saved items show a
/// filled dot (stories) and a ring (posts). Tapping such a day calls
/// [onDayTap].
class LibraryCalendar extends StatefulWidget {
  /// Creates the calendar showing the month of [today].
  const LibraryCalendar({
    required this.counts,
    required this.today,
    required this.onDayTap,
    super.key,
  });

  /// Counts per [calendarDayKey].
  final Map<DateTime, DayCounts> counts;

  /// The local date of today (only year, month and day are used).
  final DateTime today;

  /// A day with items was tapped. `day` is the local date at midnight.
  final void Function(DateTime day, DayCounts counts) onDayTap;

  @override
  State<LibraryCalendar> createState() => _LibraryCalendarState();
}

class _LibraryCalendarState extends State<LibraryCalendar> {
  late DateTime _month = DateTime(widget.today.year, widget.today.month);

  void _move(int delta) =>
      setState(() => _month = DateTime(_month.year, _month.month + delta));

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final loc = MaterialLocalizations.of(context);
    final scheme = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    final first = loc.firstDayOfWeekIndex;
    final daysInMonth = DateTime(_month.year, _month.month + 1, 0).day;
    // DateTime.weekday is Monday=1..Sunday=7; the locale index is Sunday=0.
    final lead =
        (DateTime(_month.year, _month.month).weekday % 7 - first + 7) % 7;
    var monthTotal = 0;
    for (var d = 1; d <= daysInMonth; d++) {
      monthTotal +=
          widget.counts[calendarDayKey(_month.year, _month.month, d)]?.total ??
          0;
    }

    return ListView(
      padding: const EdgeInsetsDirectional.symmetric(
        horizontal: StorizeSpacing.s8,
        vertical: StorizeSpacing.s8,
      ),
      children: [
        Row(
          children: [
            IconButton(
              constraints: const BoxConstraints(
                minWidth: StorizeSpacing.minTouchTarget,
                minHeight: StorizeSpacing.minTouchTarget,
              ),
              tooltip: l10n.calPreviousMonth,
              icon: const Icon(Icons.chevron_left_rounded),
              onPressed: () => _move(-1),
            ),
            Expanded(
              child: Semantics(
                header: true,
                child: Text(
                  loc.formatMonthYear(_month),
                  textAlign: TextAlign.center,
                  style: text.titleMedium,
                ),
              ),
            ),
            IconButton(
              constraints: const BoxConstraints(
                minWidth: StorizeSpacing.minTouchTarget,
                minHeight: StorizeSpacing.minTouchTarget,
              ),
              tooltip: l10n.calNextMonth,
              icon: const Icon(Icons.chevron_right_rounded),
              onPressed: () => _move(1),
            ),
          ],
        ),
        Row(
          children: [
            for (var i = 0; i < 7; i++)
              Expanded(
                child: ExcludeSemantics(
                  child: Center(
                    child: Text(
                      loc.narrowWeekdays[(first + i) % 7],
                      style: text.labelMedium?.copyWith(
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
        GridView.count(
          key: const ValueKey('calendar-grid'),
          crossAxisCount: 7,
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          children: [
            for (var i = 0; i < lead; i++) const SizedBox.shrink(),
            for (var d = 1; d <= daysInMonth; d++)
              _DayCell(
                date: DateTime(_month.year, _month.month, d),
                counts:
                    widget.counts[calendarDayKey(
                      _month.year,
                      _month.month,
                      d,
                    )] ??
                    const DayCounts(),
                isToday:
                    widget.today.year == _month.year &&
                    widget.today.month == _month.month &&
                    widget.today.day == d,
                onTap: widget.onDayTap,
              ),
          ],
        ),
        const SizedBox(height: StorizeSpacing.s12),
        if (monthTotal == 0)
          Padding(
            padding: const EdgeInsetsDirectional.all(StorizeSpacing.s16),
            child: Text(
              l10n.calEmptyMonth,
              key: const ValueKey('calendar-empty'),
              textAlign: TextAlign.center,
              style: text.bodyMedium?.copyWith(color: scheme.onSurfaceVariant),
            ),
          ),
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            _Dot(color: scheme.primary, filled: true),
            const SizedBox(width: StorizeSpacing.s8),
            Text(l10n.calLegendStories, style: text.labelMedium),
            const SizedBox(width: StorizeSpacing.s16),
            _Dot(color: scheme.tertiary, filled: false),
            const SizedBox(width: StorizeSpacing.s8),
            Text(l10n.calLegendPosts, style: text.labelMedium),
          ],
        ),
      ],
    );
  }
}

class _Dot extends StatelessWidget {
  const _Dot({required this.color, required this.filled});

  final Color color;
  final bool filled;

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
    child: DecoratedBox(
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: filled ? color : null,
        border: Border.all(color: color, width: 1.5),
      ),
      child: const SizedBox.square(dimension: 8),
    ),
  );
}

class _DayCell extends StatelessWidget {
  const _DayCell({
    required this.date,
    required this.counts,
    required this.isToday,
    required this.onTap,
  });

  final DateTime date;
  final DayCounts counts;
  final bool isToday;
  final void Function(DateTime day, DayCounts counts) onTap;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final loc = MaterialLocalizations.of(context);
    final scheme = Theme.of(context).colorScheme;
    final has = counts.total > 0;
    final label = has
        ? l10n.calDayLabel(
            loc.formatFullDate(date),
            counts.stories,
            counts.posts,
          )
        : l10n.calDayNothing(loc.formatFullDate(date));
    return Semantics(
      container: true,
      button: has,
      label: label,
      excludeSemantics: true,
      child: InkWell(
        key: ValueKey('calendar-day-${date.day}'),
        borderRadius: StorizeRadii.chipRadius,
        onTap: has ? () => onTap(date, counts) : null,
        child: DecoratedBox(
          decoration: BoxDecoration(
            borderRadius: StorizeRadii.chipRadius,
            border: isToday
                ? Border.all(color: scheme.primary, width: 1.5)
                : null,
          ),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Text(
                loc.formatDecimal(date.day),
                style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                  color: has ? scheme.onSurface : scheme.onSurfaceVariant,
                  fontWeight: has ? FontWeight.w600 : null,
                ),
              ),
              const SizedBox(height: StorizeSpacing.s4),
              SizedBox(
                height: 8,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (counts.stories > 0)
                      _Dot(color: scheme.primary, filled: true),
                    if (counts.stories > 0 && counts.posts > 0)
                      const SizedBox(width: StorizeSpacing.s4),
                    if (counts.posts > 0)
                      _Dot(color: scheme.tertiary, filled: false),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
