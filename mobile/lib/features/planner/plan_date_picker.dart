import 'package:material_ui/material_ui.dart';

import '../../core/ui/console_ui.dart';
import 'plan_colors.dart';
import 'plan_entry.dart';

Future<DateTime?> pickPlanDate(
  BuildContext context, {
  required DateTime initial,
  required PlanSchedule schedule,
}) => showDialog<DateTime>(
  context: context,
  builder: (_) => _PlanDatePicker(initial: initial, schedule: schedule),
);

class _PlanDatePicker extends StatefulWidget {
  const _PlanDatePicker({required this.initial, required this.schedule});

  final DateTime initial;
  final PlanSchedule schedule;

  @override
  State<_PlanDatePicker> createState() => _PlanDatePickerState();
}

class _PlanDatePickerState extends State<_PlanDatePicker> {
  late final _today = DateUtils.dateOnly(DateTime.now());
  late DateTime _selected = DateUtils.dateOnly(widget.initial);
  late DateTime _calendarStart = _selected;
  int _calendarRevision = 0;

  bool get _weekly => widget.schedule == PlanSchedule.week;

  @override
  Widget build(BuildContext context) {
    final color = widget.schedule.color(context);
    final text = Theme.of(context).textTheme;
    final today = _today;
    final year = widget.initial.year;
    final firstYear = year < today.year ? year : today.year;
    final lastYear = year > today.year ? year : today.year;
    final start = _weekly ? planWeekStart(_selected) : _selected;
    final end = planWeekEnd(start);
    final selection = _weekly
        ? '${start.year}年${localDate(start)} – ${end.year == start.year ? '' : '${end.year}年'}${localDate(end)}'
        : MaterialLocalizations.of(context).formatFullDate(start);

    return Dialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 18),
      backgroundColor: context.paper,
      surfaceTintColor: Colors.transparent,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
      child: SizedBox(
        width: 350,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              ColoredBox(
                color: context.tint(color),
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(18, 13, 14, 10),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Icon(
                            _weekly
                                ? Icons.date_range_outlined
                                : Icons.today_outlined,
                            size: 17,
                            color: color,
                          ),
                          const SizedBox(width: 7),
                          Expanded(
                            child: Text(
                              _weekly ? '选择周' : '选择日期',
                              style: text.labelLarge?.copyWith(color: color),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 5),
                      Text(
                        selection,
                        style: text.titleMedium?.copyWith(
                          color: context.ink,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      if (_weekly) ...[
                        const SizedBox(height: 6),
                        Wrap(
                          spacing: 8,
                          children: [
                            for (final (label, date) in [
                              ('本周', planWeekStart(today)),
                              (
                                '下周',
                                DateUtils.addDaysToDate(
                                  planWeekStart(today),
                                  7,
                                ),
                              ),
                            ])
                              ChoiceChip(
                                label: Text(label),
                                selected: DateUtils.isSameDay(start, date),
                                showCheckmark: false,
                                visualDensity: VisualDensity.compact,
                                backgroundColor: context.paper,
                                selectedColor: context.tint(color),
                                labelStyle: TextStyle(color: color),
                                side: BorderSide(
                                  color: color.withValues(alpha: .24),
                                ),
                                onSelected: (_) => setState(() {
                                  _selected = date;
                                  _calendarStart = date;
                                  _calendarRevision++;
                                }),
                              ),
                          ],
                        ),
                      ],
                    ],
                  ),
                ),
              ),
              DatePickerTheme(
                data: DatePickerTheme.of(context).copyWith(
                  dividerColor: context.rule,
                  weekdayStyle: text.labelSmall?.copyWith(color: context.muted),
                  dayShape: WidgetStatePropertyAll(
                    RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(9),
                    ),
                  ),
                  dayBackgroundColor: WidgetStateProperty.resolveWith(
                    (states) =>
                        states.contains(WidgetState.selected) ? color : null,
                  ),
                  dayForegroundColor: WidgetStateProperty.resolveWith(
                    (states) => states.contains(WidgetState.selected)
                        ? context.paper
                        : null,
                  ),
                  todayBorder: BorderSide(color: color),
                  todayForegroundColor: WidgetStateProperty.resolveWith(
                    (states) => states.contains(WidgetState.selected)
                        ? context.paper
                        : color,
                  ),
                  todayBackgroundColor: WidgetStateProperty.resolveWith(
                    (states) =>
                        states.contains(WidgetState.selected) ? color : null,
                  ),
                ),
                child: CalendarDatePicker(
                  key: ValueKey(_calendarRevision),
                  initialDate: _calendarStart,
                  firstDate: DateTime(firstYear - 20),
                  lastDate: DateTime(lastYear + 20, 12, 31),
                  currentDate: today,
                  onDateChanged: (date) => setState(() => _selected = date),
                ),
              ),
              Divider(height: 1, color: context.rule),
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 6, 12, 8),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    TextButton(
                      onPressed: () => Navigator.pop(context),
                      child: const Text('取消'),
                    ),
                    const SizedBox(width: 6),
                    FilledButton(
                      style: FilledButton.styleFrom(backgroundColor: color),
                      onPressed: () => Navigator.pop(context, start),
                      child: const Text('确定'),
                    ),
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
