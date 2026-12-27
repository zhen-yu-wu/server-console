import '../../core/storage/record_controller.dart';
import '../../core/storage/record_store.dart';
import 'plan_entry.dart';

enum PlannerHomeLayout {
  list('今日清单', '显示待办、日期和标签，可直接勾选完成。'),
  overview('进度概览', '显示今日待办、已完成、紧急和逾期数量。'),
  compact('精简提示', '只显示今日待办和紧急数量。');

  const PlannerHomeLayout(this.label, this.description);

  final String label;
  final String description;
}

class PlannerSettings {
  const PlannerSettings({
    this.layout = PlannerHomeLayout.list,
    this.listLimit = 3,
    this.includeWeeks = true,
    this.includeOngoing = true,
    this.includeNotes = true,
  });

  static const listLimits = [3, 5, 8];

  factory PlannerSettings.fromJson(RecordJson json) => PlannerSettings(
    layout: PlannerHomeLayout.values.firstWhere(
      (layout) => layout.name == json['layout'],
      orElse: () => PlannerHomeLayout.list,
    ),
    listLimit: listLimits.contains(json['listLimit'])
        ? json['listLimit'] as int
        : 3,
    includeWeeks: json['includeWeeks'] != false,
    includeOngoing: json['includeOngoing'] != false,
    includeNotes: json['includeNotes'] != false,
  );

  final PlannerHomeLayout layout;
  final int listLimit;
  final bool includeWeeks;
  final bool includeOngoing;
  final bool includeNotes;

  bool includes(PlanEntry entry, DateTime day) {
    if (entry.deleted) return false;
    if (entry.kind == PlanKind.note) return includeNotes;
    if (entry.kind != PlanKind.task) return false;
    if (entry.addedToDaily(day)) return true;
    return switch (entry.schedule) {
      PlanSchedule.day => true,
      PlanSchedule.week => includeWeeks,
      PlanSchedule.ongoing => includeOngoing,
    };
  }

  PlannerSettings copyWith({
    PlannerHomeLayout? layout,
    int? listLimit,
    bool? includeWeeks,
    bool? includeOngoing,
    bool? includeNotes,
  }) => PlannerSettings(
    layout: layout ?? this.layout,
    listLimit: listLimit ?? this.listLimit,
    includeWeeks: includeWeeks ?? this.includeWeeks,
    includeOngoing: includeOngoing ?? this.includeOngoing,
    includeNotes: includeNotes ?? this.includeNotes,
  );

  RecordJson toJson() => {
    'layout': layout.name,
    'listLimit': listLimit,
    'includeWeeks': includeWeeks,
    'includeOngoing': includeOngoing,
    'includeNotes': includeNotes,
  };
}

RecordController<PlannerSettings> createPlannerSettings(RecordStore store) =>
    RecordController(
      store: store,
      collection: 'planner_settings',
      decode: PlannerSettings.fromJson,
      encode: (settings) => settings.toJson(),
      idOf: (_) => 'preferences',
    );
