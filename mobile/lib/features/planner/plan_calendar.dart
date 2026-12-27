import 'package:material_ui/material_ui.dart';

import '../../core/ui/console_ui.dart';
import 'calendar_filters.dart';
import 'plan_colors.dart';
import 'plan_entry.dart';

class PlanCalendar extends StatelessWidget {
  const PlanCalendar({
    super.key,
    required this.selected,
    required this.today,
    required this.entries,
    required this.onSelected,
    required this.filters,
  });

  final DateTime selected;
  final DateTime today;
  final List<PlanEntry> entries;
  final ValueChanged<DateTime>? onSelected;
  final Widget filters;

  void _navigate(int months) {
    final month = DateTime(selected.year, selected.month + months);
    final days = DateUtils.getDaysInMonth(month.year, month.month);
    onSelected?.call(
      DateTime(
        month.year,
        month.month,
        selected.day > days ? days : selected.day,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final year = selected.year;
    final month = selected.month;
    final offset = DateTime(year, month).weekday - DateTime.monday;
    final days = DateUtils.getDaysInMonth(year, month);
    final rows = (offset + days + 6) ~/ 7;
    final extraTextHeight = (MediaQuery.textScalerOf(context).scale(13) - 13)
        .clamp(0, 52);
    final cellHeight = 66.0 + extraTextHeight * 4;
    return Panel(
      padding: const EdgeInsets.fromLTRB(10, 6, 10, 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.only(left: 6),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    '$year年$month月',
                    style: text.titleMedium?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                if (!DateUtils.isSameDay(selected, today))
                  TextButton(
                    onPressed: onSelected == null
                        ? null
                        : () => onSelected!(today),
                    child: const Text('今天'),
                  ),
                IconButton(
                  tooltip: '上个月',
                  onPressed: onSelected == null ? null : () => _navigate(-1),
                  icon: const Icon(Icons.chevron_left_rounded),
                ),
                IconButton(
                  tooltip: '下个月',
                  onPressed: onSelected == null ? null : () => _navigate(1),
                  icon: const Icon(Icons.chevron_right_rounded),
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(6, 0, 6, 6),
            child: filters,
          ),
          Row(
            children: [
              for (final label in ['一', '二', '三', '四', '五', '六', '日'])
                Expanded(
                  child: Center(
                    child: Text(
                      label,
                      style: text.labelSmall?.copyWith(color: context.muted),
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 6),
          for (var row = 0; row < rows; row++)
            Row(
              children: [
                for (var column = 0; column < 7; column++)
                  Expanded(
                    child: _cell(
                      row * 7 + column - offset + 1,
                      days,
                      cellHeight,
                    ),
                  ),
              ],
            ),
        ],
      ),
    );
  }

  Widget _cell(int day, int days, double height) {
    if (day < 1 || day > days) return SizedBox(height: height);
    final date = DateTime(selected.year, selected.month, day);
    final tasks = entries
        .where((entry) => CalendarFilters.occursOn(entry, date))
        .toList();
    return _CalendarDay(
      date: date,
      selected: DateUtils.isSameDay(date, selected),
      today: DateUtils.isSameDay(date, today),
      tasks: tasks,
      height: height - 2,
      onTap: onSelected == null ? null : () => onSelected!(date),
    );
  }
}

class _CalendarDay extends StatelessWidget {
  const _CalendarDay({
    required this.date,
    required this.selected,
    required this.today,
    required this.tasks,
    required this.height,
    required this.onTap,
  });

  final DateTime date;
  final bool selected;
  final bool today;
  final List<PlanEntry> tasks;
  final double height;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.all(1),
    child: Semantics(
      button: true,
      selected: selected,
      label: '${localDate(date)}，${tasks.length} 项任务',
      excludeSemantics: true,
      onTap: onTap,
      child: Material(
        color: selected
            ? context.tint(context.accent)
            : context.colors.surfaceContainerLow,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(7),
          side: BorderSide(
            color: selected ? context.accent : Colors.transparent,
          ),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: SizedBox(
            height: height,
            child: ClipRect(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 3),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Center(
                      child: Text(
                        '${date.day}',
                        maxLines: 1,
                        style: TextStyle(
                          color: selected || today
                              ? context.accent
                              : context.ink,
                          fontSize: 13,
                          fontWeight: selected || today
                              ? FontWeight.w800
                              : FontWeight.w500,
                        ),
                      ),
                    ),
                    for (final task in tasks.take(2)) _TaskPreview(task: task),
                    if (tasks.length > 2)
                      Text(
                        '+${tasks.length - 2}',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          color: context.muted,
                          fontSize: 9,
                          height: 1,
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    ),
  );
}

class _TaskPreview extends StatelessWidget {
  const _TaskPreview({required this.task});

  final PlanEntry task;

  @override
  Widget build(BuildContext context) {
    final color = task.urgency == PlanUrgency.none
        ? task.schedule.color(context)
        : task.urgency.color(context);
    return Container(
      margin: const EdgeInsets.only(bottom: 2),
      padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 1),
      decoration: BoxDecoration(
        color: context.tint(color),
        borderRadius: BorderRadius.circular(3),
      ),
      child: Text(
        task.title,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(
          color: color,
          fontSize: 9,
          height: 1.15,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }
}
