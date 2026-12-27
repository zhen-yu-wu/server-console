import 'package:material_ui/material_ui.dart';

import '../../core/ui/console_ui.dart';
import 'calendar_filters.dart';
import 'plan_colors.dart';
import 'plan_entry.dart';

class CalendarSummary extends StatelessWidget {
  const CalendarSummary({
    super.key,
    required this.entries,
    required this.buildEntry,
    this.onOpen,
  });

  final List<PlanEntry> entries;
  final Widget Function(PlanEntry) buildEntry;
  final ValueChanged<PlanEntry>? onOpen;

  static const _soon = 7;

  @override
  Widget build(BuildContext context) {
    final today = DateTime.now();
    final groups = <CalendarEntryType, List<PlanEntry>>{
      for (final type in CalendarEntryType.values) type: [],
    };
    final recommended = <({PlanEntry entry, int? days})>[];
    var pending = 0;
    var done = 0;
    var overdue = 0;
    var dueSoon = 0;
    for (final entry in entries) {
      groups[CalendarEntryType.of(entry)]!.add(entry);
      if (entry.done) {
        done++;
        continue;
      }
      if (!entry.kind.canComplete) continue;
      pending++;
      if (entry.kind != PlanKind.task && entry.kind != PlanKind.goal) continue;
      final days = entry.daysUntilDeadline(today);
      if (days != null && days < 0) {
        overdue++;
      } else if (days != null && days <= _soon) {
        dueSoon++;
      }
      if ((days != null && days <= _soon) ||
          entry.urgency == PlanUrgency.urgent) {
        recommended.add((entry: entry, days: days));
      }
    }
    recommended.sort((a, b) {
      if (a.days != b.days) {
        if (a.days == null) return 1;
        if (b.days == null) return -1;
        return a.days!.compareTo(b.days!);
      }
      return b.entry.urgency.index.compareTo(a.entry.urgency.index);
    });

    final completion = pending + done == 0
        ? '—'
        : '${(100 * done / (pending + done)).round()}%';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Panel(
          padding: const EdgeInsets.all(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const SectionTitle('全部记录汇总'),
              const SizedBox(height: 10),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  _SummaryMetric('总记录', '${entries.length}', context.accent),
                  _SummaryMetric(
                    '待完成',
                    '$pending',
                    PlanSchedule.day.color(context),
                  ),
                  _SummaryMetric(
                    '已完成',
                    '$done',
                    PlanLabelColor.green.color(context),
                  ),
                  _SummaryMetric('完成率', completion, context.accent),
                  _SummaryMetric(
                    '已逾期',
                    '$overdue',
                    PlanUrgency.urgent.color(context),
                  ),
                  _SummaryMetric(
                    '7天内到期',
                    '$dueSoon',
                    PlanUrgency.normal.color(context),
                  ),
                ],
              ),
              Divider(height: 18, color: context.rule),
              Wrap(
                spacing: 6,
                runSpacing: 5,
                children: [
                  for (final group in groups.entries.where(
                    (group) => !group.key.legacyOnly || group.value.isNotEmpty,
                  ))
                    _SummaryLabel(
                      '${group.key.label} ${group.value.length}',
                      group.key.color(context),
                    ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        Panel(
          padding: const EdgeInsets.all(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const SectionTitle('建议优先完成'),
              if (recommended.isEmpty)
                Padding(
                  padding: EdgeInsets.only(top: 10),
                  child: Text(
                    '没有临近截止或紧急的待办任务。',
                    style: TextStyle(color: context.muted),
                  ),
                ),
              for (final (index, recommendation)
                  in recommended.take(5).indexed) ...[
                if (index > 0) Divider(height: 1, color: context.rule),
                _Recommendation(
                  entry: recommendation.entry,
                  days: recommendation.days,
                  onTap: onOpen == null
                      ? null
                      : () => onOpen!(recommendation.entry),
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: 16),
        SectionTitle(
          '按类型查看全部',
          trailing: Text(
            '${entries.length} 条',
            style: TextStyle(color: context.muted),
          ),
        ),
        if (entries.isEmpty)
          Padding(
            padding: EdgeInsets.symmetric(vertical: 12),
            child: Text('还没有计划记录。', style: TextStyle(color: context.muted)),
          ),
        for (final group in groups.entries)
          if (group.value.isNotEmpty) ...[
            const SizedBox(height: 8),
            Panel(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Icon(
                        group.key.icon,
                        size: 18,
                        color: group.key.color(context),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          group.key.label,
                          style: TextStyle(
                            color: group.key.color(context),
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                      Text(
                        '${group.value.length} 条',
                        style: TextStyle(color: context.muted, fontSize: 12),
                      ),
                    ],
                  ),
                  const SizedBox(height: 5),
                  for (final entry in group.value) ...[
                    Divider(height: 1, color: context.rule),
                    buildEntry(entry),
                  ],
                ],
              ),
            ),
          ],
      ],
    );
  }
}

class _Recommendation extends StatelessWidget {
  const _Recommendation({required this.entry, required this.days, this.onTap});

  final PlanEntry entry;
  final int? days;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final days = this.days;
    final color =
        (days != null && days <= 0) || entry.urgency == PlanUrgency.urgent
        ? PlanUrgency.urgent.color(context)
        : PlanUrgency.normal.color(context);
    final label = switch (days) {
      null => '紧急 · 无截止日期',
      < 0 => '已逾期 ${-days} 天',
      0 => '今天截止',
      _ => '还有 $days 天截止',
    };
    return ListTile(
      contentPadding: EdgeInsets.zero,
      dense: true,
      title: Text(
        entry.title,
        style: const TextStyle(fontWeight: FontWeight.w600),
      ),
      subtitle: Align(
        alignment: Alignment.centerLeft,
        child: _SummaryLabel(label, color),
      ),
      trailing: onTap == null
          ? null
          : Icon(Icons.chevron_right_rounded, size: 18, color: context.muted),
      onTap: onTap,
    );
  }
}

class _SummaryMetric extends StatelessWidget {
  const _SummaryMetric(this.label, this.value, this.color);

  final String label;
  final String value;
  final Color color;

  @override
  Widget build(BuildContext context) => Container(
    width: 94,
    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 7),
    decoration: BoxDecoration(
      color: context.tint(color),
      borderRadius: BorderRadius.circular(8),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: TextStyle(color: color, fontSize: 11)),
        Text(
          value,
          style: TextStyle(
            color: color,
            fontSize: 21,
            fontWeight: FontWeight.w700,
          ),
        ),
      ],
    ),
  );
}

class _SummaryLabel extends StatelessWidget {
  const _SummaryLabel(this.label, this.color);

  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(
      color: context.tint(color),
      borderRadius: BorderRadius.circular(6),
    ),
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 4),
      child: Text(
        label,
        style: TextStyle(
          color: color,
          fontSize: 11,
          fontWeight: FontWeight.w600,
        ),
      ),
    ),
  );
}
