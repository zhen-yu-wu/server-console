import 'package:material_ui/material_ui.dart';

import '../../core/storage/record_store.dart';
import 'plan_entry.dart';

enum CalendarEntryType {
  day('日任务'),
  week('周任务'),
  ongoing('长期任务'),
  idea('想法'),
  note('注意事项'),
  goal('目标');

  const CalendarEntryType(this.label);

  final String label;
  bool get legacyOnly => this == note || this == goal;

  static CalendarEntryType of(PlanEntry entry) => switch (entry.kind) {
    PlanKind.idea => idea,
    PlanKind.note => note,
    PlanKind.goal => goal,
    PlanKind.task => switch (entry.schedule) {
      PlanSchedule.day => day,
      PlanSchedule.week => week,
      PlanSchedule.ongoing => ongoing,
    },
  };
}

class CalendarFilters {
  const CalendarFilters({
    this.types = const {
      CalendarEntryType.day,
      CalendarEntryType.week,
      CalendarEntryType.ongoing,
      CalendarEntryType.note,
    },
  });

  static const _collection = 'planner_calendar_preferences';

  final Set<CalendarEntryType> types;

  static Future<CalendarFilters> load(RecordStore store) async {
    final records = await store.readAll(_collection);
    if (records.isEmpty) return const CalendarFilters();
    final record = records.first;
    final storedTypes = record['types'];
    return CalendarFilters(
      types: storedTypes is List
          ? {
              for (final type in CalendarEntryType.values)
                if (storedTypes.contains(type.name)) type,
            }
          : const CalendarFilters().types,
    );
  }

  Future<void> save(RecordStore store) => store.put(_collection, 'display', {
    'types': types.map((type) => type.name).toList(),
  });

  bool shows(PlanEntry entry) =>
      !entry.done &&
      !entry.deleted &&
      types.contains(CalendarEntryType.of(entry));

  static bool occursOn(PlanEntry entry, DateTime day) {
    if (entry.kind.isPlan) return entry.appearsToday(day);
    return DateUtils.isSameDay(entry.plannedDate, day);
  }
}
