import 'package:material_ui/material_ui.dart';

import '../../core/storage/record_controller.dart';
import '../../core/ui/console_ui.dart';
import 'plan_colors.dart';
import 'plan_entry.dart';
import 'planner_settings.dart';

class PlannerSettingsPage extends StatelessWidget {
  const PlannerSettingsPage({
    super.key,
    required this.settings,
    required this.planner,
  });

  final RecordController<PlannerSettings> settings;
  final RecordController<PlanEntry> planner;

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('计划设置')),
    body: SafeArea(
      child: ListenableBuilder(
        listenable: Listenable.merge([settings, planner]),
        builder: (context, _) {
          final value = settings.items.firstOrNull ?? const PlannerSettings();
          final editable = settings.loaded && !settings.busy;
          final hasLegacyNotes = planner.items.any(
            (entry) =>
                entry.kind == PlanKind.note && !entry.done && !entry.deleted,
          );
          return ConsolePage(
            children: [
              StorageStatus(
                busy: settings.busy,
                failed: settings.failed,
                retry: settings.load,
              ),
              Panel(
                padding: const EdgeInsets.all(12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const SectionTitle('首页计划卡片'),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 6,
                      children: [
                        for (final layout in PlannerHomeLayout.values)
                          ChoiceChip(
                            visualDensity: VisualDensity.compact,
                            showCheckmark: false,
                            label: Text(layout.label),
                            tooltip: layout.description,
                            selected: value.layout == layout,
                            onSelected: editable
                                ? (_) => settings.save(
                                    value.copyWith(layout: layout),
                                  )
                                : null,
                          ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    _HomeCardPreview(
                      settings: value,
                      hasLegacyNotes: hasLegacyNotes,
                    ),
                    if (value.layout == PlannerHomeLayout.list) ...[
                      Divider(height: 14, color: context.rule),
                      Text(
                        '清单显示条数',
                        style: TextStyle(fontSize: 12, color: context.muted),
                      ),
                      const SizedBox(height: 4),
                      Wrap(
                        spacing: 8,
                        children: [
                          for (final count in PlannerSettings.listLimits)
                            ChoiceChip(
                              label: Text('$count 条'),
                              visualDensity: VisualDensity.compact,
                              selected: value.listLimit == count,
                              onSelected: editable
                                  ? (_) => settings.save(
                                      value.copyWith(listLimit: count),
                                    )
                                  : null,
                            ),
                        ],
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(height: 10),
              Panel(
                padding: const EdgeInsets.all(12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const SectionTitle('首页展示范围'),
                    SwitchListTile(
                      dense: true,
                      visualDensity: VisualDensity.compact,
                      contentPadding: EdgeInsets.zero,
                      title: const Text('纳入周任务'),
                      value: value.includeWeeks,
                      onChanged: editable
                          ? (enabled) => settings.save(
                              value.copyWith(includeWeeks: enabled),
                            )
                          : null,
                    ),
                    SwitchListTile(
                      dense: true,
                      visualDensity: VisualDensity.compact,
                      contentPadding: EdgeInsets.zero,
                      title: const Text('纳入长期任务'),
                      value: value.includeOngoing,
                      onChanged: editable
                          ? (enabled) => settings.save(
                              value.copyWith(includeOngoing: enabled),
                            )
                          : null,
                    ),
                    if (hasLegacyNotes)
                      SwitchListTile(
                        dense: true,
                        visualDensity: VisualDensity.compact,
                        contentPadding: EdgeInsets.zero,
                        title: const Text('展示注意事项'),
                        value: value.includeNotes,
                        onChanged: editable
                            ? (enabled) => settings.save(
                                value.copyWith(includeNotes: enabled),
                              )
                            : null,
                      ),
                    Text(
                      '手动加入今日清单的任务会始终显示。',
                      style: TextStyle(color: context.muted, fontSize: 12),
                    ),
                  ],
                ),
              ),
            ],
          );
        },
      ),
    ),
  );
}

class _HomeCardPreview extends StatelessWidget {
  const _HomeCardPreview({
    required this.settings,
    required this.hasLegacyNotes,
  });

  final PlannerSettings settings;
  final bool hasLegacyNotes;

  @override
  Widget build(BuildContext context) {
    final (secondTitle, secondTag, secondColor) = settings.includeWeeks
        ? ('准备周会材料', '周任务', PlanSchedule.week.color(context))
        : settings.includeOngoing
        ? ('补充阅读笔记', '长期任务', PlanSchedule.ongoing.color(context))
        : hasLegacyNotes && settings.includeNotes
        ? ('带上实验记录', '注意事项', context.muted)
        : ('核对实验数据', '日任务', PlanSchedule.day.color(context));
    final pending =
        2 + (settings.includeWeeks ? 1 : 0) + (settings.includeOngoing ? 1 : 0);
    final displayTitle = switch (settings.layout) {
      PlannerHomeLayout.list => '今日计划与事项',
      PlannerHomeLayout.overview => '计划进度',
      PlannerHomeLayout.compact => '今日计划',
    };
    return Align(
      alignment: Alignment.centerLeft,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 256),
        child: Panel(
          padding: const EdgeInsets.fromLTRB(9, 7, 9, 8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      displayTitle,
                      style: const TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  Text(
                    '示例预览',
                    style: TextStyle(color: context.muted, fontSize: 10),
                  ),
                ],
              ),
              Divider(height: 10, color: context.rule),
              switch (settings.layout) {
                PlannerHomeLayout.list => Column(
                  children: [
                    _PreviewTask(
                      '整理实验数据',
                      '日任务',
                      PlanSchedule.day.color(context),
                    ),
                    const SizedBox(height: 4),
                    _PreviewTask(secondTitle, secondTag, secondColor),
                  ],
                ),
                PlannerHomeLayout.overview => Wrap(
                  spacing: 12,
                  runSpacing: 4,
                  children: [
                    for (final (label, count, color) in [
                      ('待办', pending, context.accent),
                      ('完成', 2, PlanLabelColor.green.color(context)),
                      ('紧急', 1, PlanUrgency.normal.color(context)),
                      ('逾期', 1, PlanUrgency.urgent.color(context)),
                    ])
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '$count',
                            style: TextStyle(
                              color: color,
                              fontWeight: FontWeight.w700,
                              fontSize: 15,
                            ),
                          ),
                          Text(
                            label,
                            style: TextStyle(
                              color: context.muted,
                              fontSize: 10,
                            ),
                          ),
                        ],
                      ),
                  ],
                ),
                PlannerHomeLayout.compact => Text(
                  '$pending 项待办 · 1 项紧急',
                  style: TextStyle(color: context.muted, fontSize: 11),
                ),
              },
            ],
          ),
        ),
      ),
    );
  }
}

class _PreviewTask extends StatelessWidget {
  const _PreviewTask(this.title, this.label, this.color);

  final String title;
  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) => Row(
    children: [
      Icon(
        Icons.check_box_outline_blank_rounded,
        color: context.muted,
        size: 15,
      ),
      const SizedBox(width: 6),
      Expanded(
        child: Text(
          title,
          style: const TextStyle(fontSize: 11),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
      ),
      DecoratedBox(
        decoration: BoxDecoration(
          color: context.tint(color),
          borderRadius: BorderRadius.circular(4),
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
          child: Text(label, style: TextStyle(color: color, fontSize: 9)),
        ),
      ),
    ],
  );
}
