import '../../core/storage/record_controller.dart';
import '../../core/storage/record_store.dart';

enum PlanKind {
  task('任务'),
  note('注意事项'),
  idea('想法'),
  goal('目标');

  const PlanKind(this.label);

  final String label;

  bool get isPlan => this == task || this == note;
  bool get canComplete => this != note;
}

enum PlanSchedule {
  day('日任务'),
  ongoing('长期任务'),
  week('周任务');

  const PlanSchedule(this.label);

  final String label;
}

typedef PlanPeriod = ({PlanSchedule schedule, DateTime date});

DateTime planWeekStart(DateTime date) =>
    DateTime(date.year, date.month, date.day - date.weekday + DateTime.monday);

DateTime planWeekEnd(DateTime date) {
  final start = planWeekStart(date);
  return DateTime(start.year, start.month, start.day + 6);
}

enum PlanUrgency {
  none('无'),
  low('低'),
  normal('普通'),
  urgent('紧急');

  const PlanUrgency(this.label);

  final String label;
}

enum PlanLabelColor {
  blue('蓝色'),
  teal('青色'),
  green('绿色'),
  orange('橙色'),
  rose('玫红色'),
  purple('紫色');

  const PlanLabelColor(this.label);

  final String label;
}

class PlanEntry {
  const PlanEntry({
    required this.id,
    required this.title,
    this.kind = PlanKind.task,
    this.details = '',
    this.content = '',
    this.urgency = PlanUrgency.normal,
    this.tags = const [],
    this.tagColors = const {},
    this.category = '',
    this.categoryColor,
    this.date,
    this.schedule = PlanSchedule.day,
    this.scheduledAt,
    this.assignedDays = const [],
    this.assignedWeeks = const [],
    this.done = false,
    this.completionNote = '',
    this.completedAt,
    this.deletedAt,
  });

  factory PlanEntry.fromJson(RecordJson json) => PlanEntry(
    id: json['id'] as String,
    title: json['title'] as String,
    kind:
        _getEnum(PlanKind.values, json['kind']) ??
        (json['isNote'] == true ? PlanKind.note : PlanKind.task),
    details: (json['details'] as String?) ?? '',
    content: (json['content'] as String?) ?? '',
    urgency:
        _getEnum(PlanUrgency.values, json['urgency']) ?? PlanUrgency.normal,
    date: _parseDate(json['date']),
    schedule:
        _getEnum(PlanSchedule.values, json['schedule']) ?? PlanSchedule.day,
    tags: List.unmodifiable(
      (json['tags'] as List? ?? const []).whereType<String>(),
    ),
    category: (json['category'] as String?) ?? '',
    tagColors: _parseTagColors(json['tagColors']),
    categoryColor: _getEnum(PlanLabelColor.values, json['categoryColor']),
    scheduledAt: _parseDate(json['scheduledAt'])?.toLocal(),
    assignedDays: _parseDates(json['assignedDays'], legacy: json['dailyDate']),
    assignedWeeks: _parseDates(json['assignedWeeks']),
    done: json['done'] == true,
    completionNote: (json['completionNote'] as String?) ?? '',
    completedAt: _parseDate(json['completedAt'])?.toLocal(),
    deletedAt: _parseDate(json['deletedAt'])?.toLocal(),
  );

  final String id;
  final String title;
  final PlanKind kind;
  final String details;
  final String content;
  final PlanUrgency urgency;
  final List<String> tags;
  final Map<String, PlanLabelColor> tagColors;
  final String category;
  final PlanLabelColor? categoryColor;
  final DateTime? date;
  final PlanSchedule schedule;
  final DateTime? scheduledAt;
  final List<DateTime> assignedDays;
  final List<DateTime> assignedWeeks;
  final bool done;
  final String completionNote;
  final DateTime? completedAt;
  final DateTime? deletedAt;
  bool get deleted => deletedAt != null;

  DateTime? get plannedDate => date ?? scheduledAt;

  int? daysUntilDeadline(DateTime day) {
    final date = plannedDate;
    if (date == null) return null;
    final deadline = switch ((kind, schedule)) {
      (PlanKind.goal, _) || (PlanKind.task, PlanSchedule.day) => date,
      (PlanKind.task, PlanSchedule.week) => planWeekEnd(date),
      _ => null,
    };
    if (deadline == null) return null;
    return DateTime.utc(
      deadline.year,
      deadline.month,
      deadline.day,
    ).difference(DateTime.utc(day.year, day.month, day.day)).inDays;
  }

  bool addedToDaily(DateTime day) => isAssigned(PlanSchedule.day, day);

  bool isAssigned(PlanSchedule period, DateTime day) {
    final (dates, target) = switch (period) {
      PlanSchedule.day => (assignedDays, day),
      PlanSchedule.week => (assignedWeeks, planWeekStart(day)),
      PlanSchedule.ongoing => (const <DateTime>[], day),
    };
    return dates.any((date) => _sameDay(date, target));
  }

  bool originallyScheduledFor(PlanSchedule period, DateTime day) {
    final date = plannedDate;
    if (date == null || schedule != period) return false;
    return period == PlanSchedule.week
        ? _sameDay(planWeekStart(date), planWeekStart(day))
        : _sameDay(date, day);
  }

  bool inPeriod(PlanSchedule period, DateTime day) =>
      kind == PlanKind.task &&
      !done &&
      !deleted &&
      (isAssigned(period, day) || originallyScheduledFor(period, day));

  bool inDailyList(DateTime day) => inPeriod(PlanSchedule.day, day);

  bool appearsToday(DateTime today) {
    if (!kind.isPlan || done || deleted) return false;
    if (kind == PlanKind.task &&
        (addedToDaily(today) || isAssigned(PlanSchedule.week, today))) {
      return true;
    }
    final target = scheduledAt ?? date;
    if (target == null) return true;
    final day = DateTime(today.year, today.month, today.day);
    final start = DateTime(target.year, target.month, target.day);
    return switch (schedule) {
      PlanSchedule.ongoing => !day.isBefore(start),
      PlanSchedule.week =>
        !day.isBefore(planWeekStart(start)) && !day.isAfter(planWeekEnd(start)),
      PlanSchedule.day => day == start,
    };
  }

  PlanEntry withAssignment(
    PlanSchedule period,
    DateTime day, {
    required bool include,
  }) {
    final target = period == PlanSchedule.week
        ? planWeekStart(day)
        : DateTime(day.year, day.month, day.day);
    final dates = period == PlanSchedule.week ? assignedWeeks : assignedDays;
    final updated = List<DateTime>.unmodifiable([
      for (final date in dates)
        if (!_sameDay(date, target)) date,
      if (include) target,
    ]);
    return _copy(
      assignedDays: period == PlanSchedule.day ? updated : assignedDays,
      assignedWeeks: period == PlanSchedule.week ? updated : assignedWeeks,
      done: done,
      completedAt: completedAt,
      deletedAt: deletedAt,
      reflection: completionNote,
    );
  }

  PlanEntry withDone(bool value, {String? reflection}) => _copy(
    assignedDays: assignedDays,
    assignedWeeks: assignedWeeks,
    done: value,
    completedAt: value ? completedAt ?? DateTime.now() : null,
    deletedAt: deletedAt,
    reflection: reflection ?? completionNote,
  );

  PlanEntry withDeletion(DateTime? value) => _copy(
    assignedDays: assignedDays,
    assignedWeeks: assignedWeeks,
    done: done,
    completedAt: completedAt,
    deletedAt: value,
    reflection: completionNote,
  );

  PlanEntry _copy({
    required List<DateTime> assignedDays,
    required List<DateTime> assignedWeeks,
    required bool done,
    required DateTime? completedAt,
    required DateTime? deletedAt,
    required String reflection,
  }) => PlanEntry(
    id: id,
    title: title,
    kind: kind,
    details: details,
    content: content,
    urgency: urgency,
    tags: tags,
    tagColors: tagColors,
    category: category,
    categoryColor: categoryColor,
    date: date,
    schedule: schedule,
    scheduledAt: scheduledAt,
    assignedDays: assignedDays,
    assignedWeeks: assignedWeeks,
    done: done,
    completionNote: reflection,
    completedAt: completedAt,
    deletedAt: deletedAt,
  );

  RecordJson toJson() => {
    'id': id,
    'title': title,
    'kind': kind.name,
    'details': details,
    'content': content,
    'urgency': urgency.name,
    'tags': tags,
    'tagColors': tagColors.map((name, color) => MapEntry(name, color.name)),
    'category': category,
    'categoryColor': categoryColor?.name,
    'date': date?.toIso8601String().split('T').first,
    'schedule': schedule.name,
    'scheduledAt': scheduledAt?.toUtc().toIso8601String(),
    'assignedDays': assignedDays.map(_dateString).toList(),
    'assignedWeeks': assignedWeeks.map(_dateString).toList(),
    'done': done,
    'completionNote': completionNote,
    'completedAt': completedAt?.toUtc().toIso8601String(),
    'deletedAt': deletedAt?.toUtc().toIso8601String(),
  };
}

String _dateString(DateTime date) => date.toIso8601String().split('T').first;

List<DateTime> _parseDates(Object? values, {Object? legacy}) =>
    List.unmodifiable({
      ?_parseDate(legacy),
      if (values is List)
        for (final value in values) ?_parseDate(value),
    });

bool _sameDay(DateTime? date, DateTime day) =>
    date?.year == day.year && date?.month == day.month && date?.day == day.day;

Map<String, PlanLabelColor> _parseTagColors(Object? value) {
  if (value is! Map<String, Object?>) return const {};
  return Map.unmodifiable({
    for (final entry in value.entries)
      entry.key: ?_getEnum(PlanLabelColor.values, entry.value),
  });
}

DateTime? _parseDate(Object? value) =>
    value is String ? DateTime.tryParse(value) : null;

T? _getEnum<T extends Enum>(List<T> values, Object? name) {
  for (final value in values) {
    if (value.name == name) return value;
  }
  return null;
}

RecordController<PlanEntry> createPlanner(RecordStore store) =>
    RecordController(
      store: store,
      collection: 'plan_entries',
      decode: PlanEntry.fromJson,
      encode: (entry) => entry.toJson(),
      idOf: (entry) => entry.id,
    );
