import 'package:material_ui/material_ui.dart';

import '../../core/ui/console_ui.dart';
import 'calendar_filters.dart';
import 'plan_entry.dart';

extension CalendarEntryPresentation on CalendarEntryType {
  Color color(BuildContext context) => switch (this) {
    CalendarEntryType.day => PlanSchedule.day.color(context),
    CalendarEntryType.week => PlanSchedule.week.color(context),
    CalendarEntryType.ongoing => PlanSchedule.ongoing.color(context),
    CalendarEntryType.idea => PlanLabelColor.orange.color(context),
    CalendarEntryType.note => context.muted,
    CalendarEntryType.goal => PlanLabelColor.rose.color(context),
  };

  IconData get icon => switch (this) {
    CalendarEntryType.day => Icons.today_outlined,
    CalendarEntryType.week => Icons.date_range_outlined,
    CalendarEntryType.ongoing => Icons.timelapse_rounded,
    CalendarEntryType.idea => Icons.lightbulb_outline_rounded,
    CalendarEntryType.note => Icons.notes_rounded,
    CalendarEntryType.goal => Icons.flag_outlined,
  };
}

extension PlanLabelPalette on PlanLabelColor {
  Color color(BuildContext context) => switch (this) {
    PlanLabelColor.blue => context.tone(const Color(0xFF285D94)),
    PlanLabelColor.teal => context.tone(const Color(0xFF17675E)),
    PlanLabelColor.green => context.tone(const Color(0xFF287141)),
    PlanLabelColor.orange => context.tone(const Color(0xFF9A5B00)),
    PlanLabelColor.rose => context.tone(const Color(0xFF9F315E)),
    PlanLabelColor.purple => context.tone(const Color(0xFF6748A0)),
  };
}

extension PlanScheduleColor on PlanSchedule {
  Color color(BuildContext context) => switch (this) {
    PlanSchedule.ongoing => context.tone(const Color(0xFF285D94)),
    PlanSchedule.week => context.tone(const Color(0xFF6748A0)),
    PlanSchedule.day => context.tone(const Color(0xFF17675E)),
  };
}

extension PlanUrgencyColor on PlanUrgency {
  Color color(BuildContext context) => switch (this) {
    PlanUrgency.none => context.muted,
    PlanUrgency.low => context.tone(const Color(0xFF287141)),
    PlanUrgency.normal => context.tone(const Color(0xFF9A5B00)),
    PlanUrgency.urgent => context.tone(const Color(0xFFB3261E)),
  };
}
