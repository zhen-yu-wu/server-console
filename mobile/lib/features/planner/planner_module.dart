import 'dart:collection';

import 'package:material_ui/material_ui.dart';

import '../../app/app_module.dart';
import '../../core/storage/record_controller.dart';
import '../../core/storage/record_store.dart';
import '../../core/ui/console_ui.dart';
import 'calendar_filters.dart';
import 'calendar_summary.dart';
import 'plan_calendar.dart';
import 'plan_colors.dart';
import 'plan_date_picker.dart';
import 'plan_editor.dart';
import 'plan_entry.dart';
import 'planner_settings.dart';
import 'planner_settings_page.dart';

AppModule plannerModule(
  RecordController<PlanEntry> planner, {
  RecordStore? calendarStore,
  RecordController<PlannerSettings>? settings,
}) {
  final pageKey = GlobalKey<_PlannerPageState>();
  return AppModule(
    id: 'planner',
    label: '计划',
    icon: Icons.event_note_outlined,
    selectedIcon: Icons.event_note_rounded,
    page: (_) => _PlannerPage(
      key: pageKey,
      planner: planner,
      calendarStore: calendarStore,
    ),
    headerAction: (context) => PopupMenuButton<_PlannerView>(
      tooltip: '切换计划视图',
      icon: const Icon(Icons.filter_list_rounded),
      position: PopupMenuPosition.under,
      offset: const Offset(-8, 4),
      constraints: const BoxConstraints(minWidth: 184, maxWidth: 224),
      menuPadding: const EdgeInsets.symmetric(vertical: 6),
      color: context.paper,
      surfaceTintColor: Colors.transparent,
      elevation: 4,
      shape: RoundedRectangleBorder(
        side: BorderSide(color: context.rule),
        borderRadius: BorderRadius.circular(14),
      ),
      onSelected: (view) => pageKey.currentState?.selectView(view),
      itemBuilder: (_) => [
        for (final view in _PlannerView.values) ...[
          PopupMenuItem(
            value: view,
            height: 44,
            padding: const EdgeInsets.symmetric(horizontal: 6),
            child: _PlannerMenuRow(
              view: view,
              selected: pageKey.currentState?._view == view,
            ),
          ),
          if (view == _PlannerView.summary ||
              view == _PlannerView.ideas ||
              view == _PlannerView.ongoing)
            const PopupMenuDivider(height: 9),
        ],
      ],
    ),
    homeCard: (_, open) =>
        _TodayPanel(planner: planner, settings: settings, open: open),
    settingsPage: settings == null
        ? null
        : (_) => PlannerSettingsPage(settings: settings, planner: planner),
  );
}

class _PlannerPage extends StatefulWidget {
  const _PlannerPage({super.key, required this.planner, this.calendarStore});

  final RecordController<PlanEntry> planner;
  final RecordStore? calendarStore;

  @override
  State<_PlannerPage> createState() => _PlannerPageState();
}

enum _PlannerView {
  calendar('日历', Icons.calendar_month_outlined),
  summary('汇总', Icons.insights_outlined),
  tasks('任务', Icons.checklist_rounded),
  ideas('想法', Icons.lightbulb_outline_rounded),
  daily('日任务', Icons.today_outlined),
  weekly('周任务', Icons.date_range_outlined),
  ongoing('长期任务', Icons.timelapse_rounded),
  completed('已完成', Icons.check_circle_outline_rounded),
  trash('最近删除', Icons.delete_outline_rounded);

  const _PlannerView(this.label, this.icon);

  final String label;
  final IconData icon;

  Color color(BuildContext context) => switch (this) {
    daily => PlanSchedule.day.color(context),
    weekly => PlanSchedule.week.color(context),
    ongoing => PlanSchedule.ongoing.color(context),
    ideas => PlanLabelColor.orange.color(context),
    completed => PlanLabelColor.green.color(context),
    trash => context.muted,
    calendar || summary || tasks => context.accent,
  };
}

class _PlannerMenuRow extends StatelessWidget {
  const _PlannerMenuRow({required this.view, required this.selected});

  final _PlannerView view;
  final bool selected;

  @override
  Widget build(BuildContext context) => Semantics(
    selected: selected,
    child: DecoratedBox(
      decoration: BoxDecoration(
        color: selected ? context.tint(view.color(context)) : null,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 7),
        child: Row(
          children: [
            Icon(view.icon, size: 19, color: view.color(context)),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                view.label,
                style: TextStyle(
                  color: selected ? view.color(context) : context.ink,
                  fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                ),
              ),
            ),
            if (selected)
              Icon(Icons.check_rounded, size: 17, color: view.color(context)),
          ],
        ),
      ),
    ),
  );
}

class _PlannerPageState extends State<_PlannerPage> {
  _PlannerView _view = _PlannerView.calendar;
  CalendarFilters _calendarFilters = const CalendarFilters();
  bool _loadingCalendarFilters = false;
  bool _savingCalendarFilters = false;
  DateTime? _calendarSelection;
  DateTime get _calendarDay =>
      _calendarSelection ?? DateUtils.dateOnly(DateTime.now());
  bool _editorOpen = false;
  PlanPeriod? _newPeriod;
  final _periodDates = <PlanSchedule, DateTime>{};

  PlanPeriod? get _period {
    final schedule = switch (_view) {
      _PlannerView.daily => PlanSchedule.day,
      _PlannerView.weekly => PlanSchedule.week,
      _ => null,
    };
    if (schedule == null) return null;
    final date = _periodDates[schedule] ?? DateUtils.dateOnly(DateTime.now());
    return (
      schedule: schedule,
      date: schedule == PlanSchedule.week ? planWeekStart(date) : date,
    );
  }

  RecordController<PlanEntry> get planner => widget.planner;

  @override
  void initState() {
    super.initState();
    if (widget.calendarStore case final store?) {
      _loadingCalendarFilters = true;
      _loadCalendarFilters(store);
    }
  }

  Future<void> _loadCalendarFilters(RecordStore store) async {
    try {
      final filters = await CalendarFilters.load(store);
      if (mounted) setState(() => _calendarFilters = filters);
    } on Exception {
      // The calendar remains usable with its default filters.
    } finally {
      if (mounted) setState(() => _loadingCalendarFilters = false);
    }
  }

  Future<void> _applyCalendarFilters(CalendarFilters filters) async {
    final store = widget.calendarStore;
    if (store == null) {
      setState(() => _calendarFilters = filters);
      return;
    }
    setState(() => _savingCalendarFilters = true);
    try {
      await filters.save(store);
      if (mounted) setState(() => _calendarFilters = filters);
    } on Exception {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('筛选设置保存失败，请重试。')));
      }
    } finally {
      if (mounted) setState(() => _savingCalendarFilters = false);
    }
  }

  Future<void> _selectCalendarTypes() async {
    final draft = _calendarFilters.types.toSet();
    final activeTypes = {
      for (final entry in planner.items)
        if (!entry.deleted && !entry.done) CalendarEntryType.of(entry),
    };
    final selected = await showDialog<Set<CalendarEntryType>>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, update) => AlertDialog(
          backgroundColor: context.paper,
          surfaceTintColor: Colors.transparent,
          title: Row(
            children: [
              Icon(Icons.tune_rounded, color: context.accent),
              SizedBox(width: 10),
              Expanded(child: Text('记录类型')),
            ],
          ),
          contentPadding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(18),
          ),
          scrollable: true,
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (final type in CalendarEntryType.values.where(
                (type) => !type.legacyOnly || activeTypes.contains(type),
              ))
                Padding(
                  padding: const EdgeInsets.only(bottom: 4),
                  child: CheckboxListTile(
                    title: Text(
                      type.label,
                      style: TextStyle(
                        color: draft.contains(type)
                            ? type.color(context)
                            : context.ink,
                        fontWeight: draft.contains(type)
                            ? FontWeight.w600
                            : FontWeight.w400,
                      ),
                    ),
                    secondary: Icon(
                      type.icon,
                      size: 19,
                      color: type.color(context),
                    ),
                    dense: true,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(9),
                    ),
                    tileColor: draft.contains(type)
                        ? context.tint(type.color(context))
                        : null,
                    activeColor: type.color(context),
                    contentPadding: const EdgeInsets.symmetric(horizontal: 10),
                    value: draft.contains(type),
                    onChanged: (checked) => update(() {
                      if (checked == true) {
                        draft.add(type);
                      } else {
                        draft.remove(type);
                      }
                    }),
                  ),
                ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, draft),
              child: const Text('确定'),
            ),
          ],
        ),
      ),
    );
    if (mounted && selected != null) {
      await _applyCalendarFilters(CalendarFilters(types: selected));
    }
  }

  void selectView(_PlannerView view) {
    if (view == _PlannerView.summary || view == _PlannerView.trash) {
      FocusScope.of(context).unfocus();
    }
    setState(() => _view = view);
  }

  void _openEditor({PlanPeriod? period}) => setState(() {
    _newPeriod = period;
    _editorOpen = true;
  });

  void closeEditor() {
    FocusScope.of(context).unfocus();
    setState(() {
      _newPeriod = null;
      _editorOpen = false;
    });
  }

  (Map<String, PlanLabelColor?>, Map<String, PlanLabelColor?>)
  _editorChoices() {
    final tags = SplayTreeMap<String, PlanLabelColor?>();
    final categories = SplayTreeMap<String, PlanLabelColor?>();
    for (final entry in planner.items.where((entry) => !entry.deleted)) {
      for (final tag in entry.tags) {
        tags[tag] ??= entry.tagColors[tag];
      }
      if (entry.category.isNotEmpty) {
        categories[entry.category] ??= entry.categoryColor;
      }
    }
    return (tags, categories);
  }

  Future<bool> _storeEntry(BuildContext context, PlanEntry result) async {
    if (planner.busy) return false;
    await planner.save(result);
    if (planner.items.contains(result)) return true;
    if (context.mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('保存失败，请重试。')));
    }
    return false;
  }

  Future<void> _editExisting(PlanEntry entry) async {
    final (tags, categories) = _editorChoices();
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (context) => Scaffold(
          appBar: AppBar(title: Text('编辑${entry.kind.label}')),
          body: SafeArea(
            child: PlanEditor.edit(
              entry: entry,
              availableTags: tags,
              availableCategories: categories,
              onAutoSave: (result) => _storeEntry(context, result),
            ),
          ),
        ),
      ),
    );
  }

  Future<void> save(PlanEntry result) async {
    if (!await _storeEntry(context, result) || !mounted) return;
    if (!_visible(result, _period, _calendarDay)) {
      _view = result.kind == PlanKind.idea
          ? _PlannerView.ideas
          : _PlannerView.tasks;
    }
    closeEditor();
  }

  bool _visible(PlanEntry entry, PlanPeriod? period, DateTime calendarDay) {
    if (entry.deleted || _view == _PlannerView.trash) {
      return entry.deleted && _view == _PlannerView.trash;
    }
    if (entry.done && _view != _PlannerView.calendar) {
      return _view == _PlannerView.completed;
    }
    return switch (_view) {
      _PlannerView.calendar =>
        _calendarFilters.shows(entry) &&
            CalendarFilters.occursOn(entry, calendarDay),
      _PlannerView.summary => false,
      _PlannerView.trash => false,
      _PlannerView.tasks => entry.kind != PlanKind.idea,
      _PlannerView.daily || _PlannerView.weekly =>
        period != null && entry.inPeriod(period.schedule, period.date),
      _PlannerView.ongoing =>
        entry.kind == PlanKind.task && entry.schedule == PlanSchedule.ongoing,
      _PlannerView.ideas => entry.kind == PlanKind.idea,
      _PlannerView.completed => false,
    };
  }

  Widget _calendarFilterControls() {
    final enabled =
        !_editorOpen && !_loadingCalendarFilters && !_savingCalendarFilters;
    return Wrap(
      spacing: 6,
      children: [
        ActionChip(
          avatar: const Icon(Icons.tune_rounded, size: 16),
          label: const Text('记录类型'),
          visualDensity: VisualDensity.compact,
          onPressed: enabled ? _selectCalendarTypes : null,
        ),
      ],
    );
  }

  Future<void> _pickPeriodDate(PlanPeriod period) async {
    final picked = await pickPlanDate(
      context,
      initial: period.date,
      schedule: period.schedule,
    );
    if (mounted && picked != null) {
      setState(() => _periodDates[period.schedule] = picked);
    }
  }

  void _shiftPeriod(PlanPeriod period, int direction) {
    final days = period.schedule == PlanSchedule.week ? 7 : 1;
    setState(
      () => _periodDates[period.schedule] = DateTime(
        period.date.year,
        period.date.month,
        period.date.day + days * direction,
      ),
    );
  }

  Future<void> _addToPeriod(PlanPeriod period) async {
    final candidates =
        planner.items
            .where(
              (entry) =>
                  entry.kind == PlanKind.task &&
                  !entry.done &&
                  !entry.deleted &&
                  !entry.inPeriod(period.schedule, period.date),
            )
            .toList()
          ..sort(_entryOrder);
    final selected = await showModalBottomSheet<({PlanEntry? entry})>(
      context: context,
      showDragHandle: true,
      useSafeArea: true,
      isScrollControlled: true,
      constraints: BoxConstraints(
        maxWidth: 560,
        maxHeight: MediaQuery.sizeOf(context).height * .65,
      ),
      builder: (context) => SafeArea(
        top: false,
        child: ListView(
          shrinkWrap: true,
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
          children: [
            SectionTitle(
              '添加${period.schedule.label}',
              trailing: Text(_periodLabel(period)),
            ),
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: Icon(
                Icons.add_circle_outline,
                color: period.schedule.color(context),
              ),
              title: Text('新建${period.schedule.label}'),
              onTap: () => Navigator.pop(context, (entry: null)),
            ),
            Divider(height: 1, color: context.rule),
            Padding(
              padding: EdgeInsets.only(top: 12),
              child: Text(
                '从已有任务添加',
                style: TextStyle(color: context.muted, fontSize: 12),
              ),
            ),
            if (candidates.isEmpty)
              Padding(
                padding: EdgeInsets.symmetric(vertical: 12),
                child: Text(
                  '没有可添加的待办任务。',
                  style: TextStyle(color: context.muted),
                ),
              ),
            for (final entry in candidates)
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(entry.title),
                subtitle: Text(entry.schedule.label),
                trailing: const Icon(Icons.add),
                onTap: () => Navigator.pop(context, (entry: entry)),
              ),
          ],
        ),
      ),
    );
    if (!mounted || selected == null || planner.busy) return;
    final entry = selected.entry;
    if (entry == null) {
      _openEditor(period: period);
    } else if (planner.items.contains(entry)) {
      await planner.save(
        entry.withAssignment(period.schedule, period.date, include: true),
      );
    }
  }

  String _periodLabel(PlanPeriod period) {
    final date = period.date;
    return period.schedule == PlanSchedule.week
        ? '${localDate(planWeekStart(date))}–${localDate(planWeekEnd(date))}'
        : '${date.year}年${localDate(date)}';
  }

  Widget _periodNavigation(PlanPeriod period) {
    final weekly = period.schedule == PlanSchedule.week;
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        IconButton(
          tooltip: weekly ? '上一周' : '前一天',
          onPressed: _editorOpen ? null : () => _shiftPeriod(period, -1),
          icon: const Icon(Icons.chevron_left_rounded),
        ),
        Flexible(
          child: TextButton.icon(
            onPressed: _editorOpen ? null : () => _pickPeriodDate(period),
            icon: Icon(
              weekly ? Icons.date_range_outlined : Icons.today_outlined,
              size: 17,
            ),
            label: Text(_periodLabel(period)),
          ),
        ),
        IconButton(
          tooltip: weekly ? '下一周' : '后一天',
          onPressed: _editorOpen ? null : () => _shiftPeriod(period, 1),
          icon: const Icon(Icons.chevron_right_rounded),
        ),
      ],
    );
  }

  Future<void> remove(PlanEntry entry) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) {
        final error = Theme.of(context).colorScheme.error;
        return AlertDialog(
          backgroundColor: context.paper,
          surfaceTintColor: Colors.transparent,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(18),
          ),
          title: Row(
            children: [
              CircleAvatar(
                radius: 18,
                backgroundColor: context.tint(error),
                child: Icon(
                  Icons.delete_outline_rounded,
                  color: error,
                  size: 20,
                ),
              ),
              const SizedBox(width: 10),
              const Expanded(child: Text('移到最近删除？')),
            ],
          ),
          scrollable: true,
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                entry.title,
                style: const TextStyle(fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: 8),
              Text('可以在「最近删除」中恢复这条记录。', style: TextStyle(color: context.muted)),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('取消'),
            ),
            FilledButton(
              style: FilledButton.styleFrom(
                backgroundColor: error,
                foregroundColor: context.paper,
              ),
              onPressed: () => Navigator.pop(context, true),
              child: const Text('移到最近删除'),
            ),
          ],
        );
      },
    );
    if (mounted && confirmed == true && planner.items.contains(entry)) {
      await _storeEntry(context, entry.withDeletion(DateTime.now()));
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: planner,
    builder: (context, _) {
      final today = DateUtils.dateOnly(DateTime.now());
      final period = _period;
      final calendar = _view == _PlannerView.calendar;
      final summary = _view == _PlannerView.summary;
      final trash = _view == _PlannerView.trash;
      final calendarDay = _calendarDay;
      final entries =
          planner.items
              .where((entry) => _visible(entry, period, calendarDay))
              .toList()
            ..sort(
              trash
                  ? (a, b) => b.deletedAt!.compareTo(a.deletedAt!)
                  : _entryOrder,
            );
      final list = summary
          ? ConsolePage(
              children: [
                StorageStatus(
                  busy: planner.busy,
                  failed: planner.failed,
                  retry: planner.load,
                ),
                if (planner.loaded)
                  CalendarSummary(
                    entries:
                        planner.items.where((entry) => !entry.deleted).toList()
                          ..sort(_entryOrder),
                    onOpen: planner.busy ? null : _editExisting,
                    buildEntry: (entry) => _EntryTile(
                      entry: entry,
                      showRemove: false,
                      open: planner.busy ? null : () => _editExisting(entry),
                      toggle: planner.busy
                          ? null
                          : (done) =>
                                _setCompletion(context, planner, entry, done),
                    ),
                  ),
              ],
            )
          : ConsolePage(
              children: [
                if (trash) ...[
                  const SectionTitle(
                    '最近删除',
                    icon: Icons.delete_outline_rounded,
                  ),
                  const SizedBox(height: 6),
                ],
                if (calendar) ...[
                  PlanCalendar(
                    selected: calendarDay,
                    today: today,
                    entries:
                        planner.items.where(_calendarFilters.shows).toList()
                          ..sort(_entryOrder),
                    filters: _calendarFilterControls(),
                    onSelected: _editorOpen
                        ? null
                        : (date) => setState(() => _calendarSelection = date),
                  ),
                  const SizedBox(height: 12),
                ],
                Panel(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 4,
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (calendar) ...[
                        SectionTitle('${localDate(calendarDay)}的记录'),
                        Divider(height: 1, color: context.rule),
                      ],
                      if (period != null) ...[
                        _periodNavigation(period),
                        Divider(height: 1, color: context.rule),
                      ],
                      StorageStatus(
                        busy: planner.busy,
                        failed: planner.failed,
                        retry: planner.load,
                      ),
                      if (planner.loaded && entries.isEmpty)
                        Padding(
                          padding: const EdgeInsets.symmetric(vertical: 12),
                          child: Text(
                            switch (_view) {
                              _PlannerView.daily => '所选日期还没有日任务。',
                              _PlannerView.weekly => '还没有周任务',
                              _PlannerView.ongoing => '还没有长期任务',
                              _PlannerView.completed => '还没有已完成的记录',
                              _PlannerView.ideas => '还没有想法',
                              _PlannerView.tasks => '还没有任务',
                              _PlannerView.calendar => '这一天没有符合筛选条件的记录。',
                              _PlannerView.summary => '',
                              _PlannerView.trash => '最近删除中没有记录。',
                            },
                            style: TextStyle(color: context.muted),
                            textAlign: TextAlign.center,
                          ),
                        ),
                      for (final (index, entry) in entries.indexed) ...[
                        if (index > 0) Divider(height: 1, color: context.rule),
                        if (trash)
                          _TrashTile(
                            entry: entry,
                            onRestore: planner.busy
                                ? null
                                : () async {
                                    if (!planner.items.contains(entry)) return;
                                    await _storeEntry(
                                      context,
                                      entry.withDeletion(null),
                                    );
                                  },
                          )
                        else
                          _EntryTile(
                            key: ValueKey(entry.id),
                            entry: entry,
                            addedToday:
                                entry.kind == PlanKind.task &&
                                entry.addedToDaily(today),
                            removeFromPeriod: period == null ? null : '移出所选日程',
                            assignedWeek:
                                entry.schedule != PlanSchedule.week &&
                                period != null &&
                                period.schedule == PlanSchedule.week &&
                                entry.isAssigned(
                                  PlanSchedule.week,
                                  period.date,
                                ),
                            open: planner.busy || _editorOpen
                                ? null
                                : () => _editExisting(entry),
                            toggle: planner.busy || _editorOpen
                                ? null
                                : (done) => _setCompletion(
                                    context,
                                    planner,
                                    entry,
                                    done,
                                  ),
                            remove: planner.busy || _editorOpen
                                ? null
                                : period == null
                                ? () => remove(entry)
                                : entry.isAssigned(
                                        period.schedule,
                                        period.date,
                                      ) &&
                                      !entry.originallyScheduledFor(
                                        period.schedule,
                                        period.date,
                                      )
                                ? () => planner.save(
                                    entry.withAssignment(
                                      period.schedule,
                                      period.date,
                                      include: false,
                                    ),
                                  )
                                : null,
                          ),
                      ],
                    ],
                  ),
                ),
                if (!_editorOpen) const SizedBox(height: 64),
              ],
            );
      final (availableTags, availableCategories) = _editorOpen
          ? _editorChoices()
          : (
              const <String, PlanLabelColor?>{},
              const <String, PlanLabelColor?>{},
            );
      final editor = _editorOpen
          ? PlanEditor(
              initialPeriod: _newPeriod,
              availableTags: availableTags,
              availableCategories: availableCategories,
              busy: planner.busy,
              onSave: save,
              onClose: closeEditor,
            )
          : null;
      return LayoutBuilder(
        builder: (context, constraints) => Column(
          children: [
            Expanded(
              child: Stack(
                children: [
                  Positioned.fill(child: list),
                  if (!_editorOpen && !summary && !trash)
                    PositionedDirectional(
                      bottom: 16,
                      end: 16,
                      child: FloatingActionButton(
                        tooltip: period == null
                            ? '添加记录'
                            : '添加${period.schedule.label}',
                        shape: const CircleBorder(),
                        onPressed: planner.busy || !planner.loaded
                            ? null
                            : period != null
                            ? () => _addToPeriod(period)
                            : _openEditor,
                        child: const Icon(Icons.add),
                      ),
                    ),
                ],
              ),
            ),
            if (editor != null)
              Offstage(
                offstage: summary || trash,
                child: ConstrainedBox(
                  constraints: BoxConstraints(
                    maxHeight: constraints.maxHeight * .8,
                  ),
                  child: editor,
                ),
              ),
          ],
        ),
      );
    },
  );
}

class _TodayPanel extends StatelessWidget {
  const _TodayPanel({
    required this.planner,
    required this.settings,
    required this.open,
  });

  final RecordController<PlanEntry> planner;
  final RecordController<PlannerSettings>? settings;
  final VoidCallback open;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([planner, settings]),
    builder: (context, _) {
      final value = settings?.items.firstOrNull ?? const PlannerSettings();
      final today = DateTime.now();
      final eligible = planner.items
          .where((entry) => value.includes(entry, today))
          .toList();
      final entries = eligible
          .where((entry) => entry.appearsToday(today))
          .toList();
      final urgent = entries
          .where((entry) => entry.urgency == PlanUrgency.urgent)
          .length;
      final title = switch (value.layout) {
        PlannerHomeLayout.list => '今日计划与事项',
        PlannerHomeLayout.overview => '计划进度',
        PlannerHomeLayout.compact => '今日计划',
      };
      if (value.layout == PlannerHomeLayout.list) {
        entries.sort((a, b) {
          final daily =
              (b.inDailyList(today) ? 1 : 0) - (a.inDailyList(today) ? 1 : 0);
          return daily == 0 ? _entryOrder(a, b) : daily;
        });
      }
      return Panel(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SectionTitle(
              title,
              trailing: TextButton(onPressed: open, child: const Text('查看计划')),
            ),
            StorageStatus(
              busy: planner.busy,
              failed: planner.failed,
              retry: planner.load,
            ),
            Divider(height: 1, color: context.rule),
            if (planner.loaded)
              switch (value.layout) {
                PlannerHomeLayout.list => Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (entries.isEmpty)
                      Padding(
                        padding: EdgeInsets.only(top: 12, bottom: 4),
                        child: Text(
                          '今天暂无待处理事项',
                          style: TextStyle(color: context.muted),
                        ),
                      ),
                    for (final (index, entry)
                        in entries.take(value.listLimit).indexed) ...[
                      if (index > 0)
                        Divider(height: 1, indent: 44, color: context.rule),
                      _EntryTile(
                        key: ValueKey(entry.id),
                        entry: entry,
                        compact: true,
                        addedToday:
                            entry.kind == PlanKind.task &&
                            entry.addedToDaily(today),
                        open: open,
                        toggle: planner.busy
                            ? null
                            : (done) =>
                                  _setCompletion(context, planner, entry, done),
                      ),
                    ],
                    if (entries.length > value.listLimit)
                      Padding(
                        padding: const EdgeInsets.fromLTRB(4, 6, 4, 3),
                        child: Text(
                          '还有 ${entries.length - value.listLimit} 项待办',
                          style: TextStyle(color: context.muted, fontSize: 12),
                        ),
                      ),
                  ],
                ),
                PlannerHomeLayout.overview => Padding(
                  padding: const EdgeInsets.symmetric(vertical: 10),
                  child: Wrap(
                    spacing: 18,
                    runSpacing: 8,
                    children: [
                      _HomePlanMetric('今日待办', entries.length, context.accent),
                      _HomePlanMetric(
                        '今日完成',
                        eligible
                            .where(
                              (entry) =>
                                  entry.done &&
                                  DateUtils.isSameDay(entry.completedAt, today),
                            )
                            .length,
                        PlanLabelColor.green.color(context),
                      ),
                      _HomePlanMetric(
                        '今日紧急',
                        urgent,
                        PlanUrgency.normal.color(context),
                      ),
                      _HomePlanMetric(
                        '已逾期',
                        eligible
                            .where(
                              (entry) =>
                                  !entry.done &&
                                  (entry.daysUntilDeadline(today) ?? 0) < 0,
                            )
                            .length,
                        PlanUrgency.urgent.color(context),
                      ),
                    ],
                  ),
                ),
                PlannerHomeLayout.compact => Padding(
                  padding: const EdgeInsets.symmetric(vertical: 10),
                  child: Text(
                    entries.isEmpty
                        ? '今天暂无待处理事项'
                        : '${entries.length} 项待办${urgent == 0 ? '' : ' · $urgent 项紧急'}',
                    style: TextStyle(color: context.muted),
                  ),
                ),
              },
          ],
        ),
      );
    },
  );
}

class _HomePlanMetric extends StatelessWidget {
  const _HomePlanMetric(this.label, this.count, this.color);

  final String label;
  final int count;
  final Color color;

  @override
  Widget build(BuildContext context) => Column(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(
        '$count',
        style: TextStyle(
          color: color,
          fontSize: 20,
          fontWeight: FontWeight.w700,
        ),
      ),
      Text(label, style: TextStyle(color: context.muted, fontSize: 12)),
    ],
  );
}

Future<void> _setCompletion(
  BuildContext context,
  RecordController<PlanEntry> planner,
  PlanEntry entry,
  bool done,
) async {
  String? reflection;
  if (done) {
    var draft = entry.completionNote;
    reflection = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('完成${entry.kind.label}？'),
        scrollable: true,
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(entry.title),
            const SizedBox(height: 10),
            TextFormField(
              initialValue: draft,
              minLines: 2,
              maxLines: 5,
              decoration: const InputDecoration(labelText: '完成感想（选填）'),
              onChanged: (value) => draft = value,
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, draft.trim()),
            child: const Text('确认完成'),
          ),
        ],
      ),
    );
    if (reflection == null) return;
  }
  if (!context.mounted || planner.busy || !planner.items.contains(entry)) {
    return;
  }
  final updated = entry.withDone(done, reflection: reflection);
  await planner.save(updated);
  if (!done || !context.mounted || !planner.items.contains(updated)) return;

  final reduceMotion = MediaQuery.disableAnimationsOf(context);
  final success = PlanLabelColor.green.color(context);
  ScaffoldMessenger.of(context).showSnackBar(
    SnackBar(
      behavior: SnackBarBehavior.floating,
      duration: const Duration(milliseconds: 1400),
      backgroundColor: context.tint(success),
      elevation: 2,
      shape: RoundedRectangleBorder(
        side: BorderSide(color: context.rule),
        borderRadius: BorderRadius.circular(12),
      ),
      content: Row(
        children: [
          TweenAnimationBuilder<double>(
            tween: Tween(begin: reduceMotion ? 1 : .55, end: 1),
            duration: reduceMotion
                ? Duration.zero
                : const Duration(milliseconds: 360),
            curve: Curves.easeOutBack,
            builder: (context, scale, child) =>
                Transform.scale(scale: scale, child: child),
            child: CircleAvatar(
              radius: 14,
              backgroundColor: success,
              child: Icon(Icons.check_rounded, color: context.paper, size: 18),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              '${entry.kind.label}已完成',
              style: TextStyle(color: success, fontWeight: FontWeight.w600),
            ),
          ),
        ],
      ),
    ),
    snackBarAnimationStyle: reduceMotion ? AnimationStyle.noAnimation : null,
  );
}

class _TrashTile extends StatelessWidget {
  const _TrashTile({required this.entry, required this.onRestore});

  final PlanEntry entry;
  final VoidCallback? onRestore;

  @override
  Widget build(BuildContext context) {
    final removed = entry.deletedAt!;
    final type = CalendarEntryType.of(entry);
    return ListTile(
      contentPadding: EdgeInsets.zero,
      leading: CircleAvatar(
        radius: 16,
        backgroundColor: context.tint(type.color(context)),
        child: Icon(type.icon, size: 17, color: type.color(context)),
      ),
      title: Text(
        entry.title,
        style: const TextStyle(fontWeight: FontWeight.w600),
      ),
      subtitle: Text(
        '${type.label} · ${localDate(removed)} ${localTime(removed)} 删除',
        style: TextStyle(color: context.muted, fontSize: 11),
      ),
      trailing: TextButton.icon(
        onPressed: onRestore,
        icon: const Icon(Icons.restore_rounded, size: 17),
        label: const Text('恢复'),
      ),
    );
  }
}

class _EntryTile extends StatelessWidget {
  const _EntryTile({
    super.key,
    required this.entry,
    required this.open,
    required this.toggle,
    this.remove,
    this.showRemove = true,
    this.compact = false,
    this.addedToday = false,
    this.removeFromPeriod,
    this.assignedWeek = false,
  });

  final PlanEntry entry;
  final VoidCallback? open;
  final ValueChanged<bool>? toggle;
  final VoidCallback? remove;
  final bool showRemove;
  final bool compact;
  final bool addedToday;
  final String? removeFromPeriod;
  final bool assignedWeek;

  @override
  Widget build(BuildContext context) {
    final date = entry.plannedDate;
    final time = entry.scheduledAt;
    final showSchedule =
        entry.kind == PlanKind.task &&
        (date != null || entry.schedule != PlanSchedule.day);
    final dateLabel = switch ((entry.schedule, date, time)) {
      (PlanSchedule.week, final start?, _) =>
        '${localDate(start)}–${localDate(planWeekEnd(start))}',
      (PlanSchedule.ongoing, final start?, _) => '${localDate(start)}起',
      (_, _, final clock?) => '${localDate(clock)} ${localTime(clock)}',
      (_, final single?, _) =>
        '${entry.kind == PlanKind.goal ? '截止 ' : ''}${localDate(single)}',
      _ => null,
    };
    return ListTile(
      contentPadding: EdgeInsets.zero,
      dense: true,
      minTileHeight: 48,
      minVerticalPadding: 5,
      minLeadingWidth: 38,
      horizontalTitleGap: 4,
      leading: entry.kind.canComplete
          ? Checkbox(
              value: entry.done,
              onChanged: toggle == null ? null : (value) => toggle!(value!),
            )
          : SizedBox(
              width: 38,
              child: Icon(
                Icons.info_outline_rounded,
                color: context.muted,
                size: 18,
              ),
            ),
      title: Text(
        entry.title,
        maxLines: compact ? 1 : 2,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(
          fontSize: 14,
          fontWeight: FontWeight.w600,
          decoration: entry.done ? TextDecoration.lineThrough : null,
        ),
      ),
      subtitle: Padding(
        padding: const EdgeInsets.only(top: 3),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Wrap(
              spacing: 4,
              runSpacing: 3,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                _PlanLabel(
                  label: showSchedule ? entry.schedule.label : entry.kind.label,
                  color: showSchedule
                      ? entry.schedule.color(context)
                      : context.muted,
                ),
                if (addedToday && entry.schedule != PlanSchedule.day)
                  _PlanLabel(
                    label: '今日安排',
                    color: PlanSchedule.day.color(context),
                  ),
                if (entry.urgency != PlanUrgency.none)
                  _PlanLabel(
                    label: entry.urgency.label,
                    color: entry.urgency.color(context),
                  ),
                if (assignedWeek)
                  _PlanLabel(
                    label: '周安排',
                    color: PlanSchedule.week.color(context),
                  ),
                if (entry.category.isNotEmpty &&
                    entry.category != entry.kind.label)
                  _PlanLabel(
                    label: entry.category,
                    color: entry.categoryColor?.color(context) ?? context.muted,
                  ),
                for (final tag in entry.tags)
                  _PlanLabel(
                    label: '#$tag',
                    color:
                        entry.tagColors[tag]?.color(context) ?? context.accent,
                  ),
                if (dateLabel != null)
                  Text(
                    dateLabel,
                    style: TextStyle(color: context.muted, fontSize: 11),
                  ),
              ],
            ),
            if (!compact && entry.details.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text(
                  entry.details,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            if (entry.done && entry.completionNote.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text('完成感想 · ${entry.completionNote}'),
              ),
          ],
        ),
      ),
      onTap: open,
      trailing:
          compact || !showRemove || (removeFromPeriod != null && remove == null)
          ? null
          : IconButton(
              tooltip: removeFromPeriod ?? '删除记录',
              onPressed: remove,
              icon: Icon(
                removeFromPeriod != null
                    ? Icons.event_busy_outlined
                    : Icons.delete_outline,
                size: 20,
              ),
            ),
    );
  }
}

class _PlanLabel extends StatelessWidget {
  const _PlanLabel({required this.label, required this.color});

  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(
      color: context.tint(color),
      borderRadius: BorderRadius.circular(5),
    ),
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
      child: Text(
        label,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(
          color: color,
          fontSize: 11,
          fontWeight: FontWeight.w600,
        ),
      ),
    ),
  );
}

int _entryOrder(PlanEntry a, PlanEntry b) {
  if (a.done != b.done) return a.done ? 1 : -1;
  if (a.done && b.done) {
    final aTime = a.completedAt;
    final bTime = b.completedAt;
    if (aTime == null || bTime == null) {
      if (aTime != bTime) return aTime == null ? 1 : -1;
    } else {
      final comparison = bTime.compareTo(aTime);
      if (comparison != 0) return comparison;
    }
  }
  final urgency = b.urgency.index.compareTo(a.urgency.index);
  if (urgency != 0) return urgency;
  final first = a.scheduledAt ?? a.plannedDate;
  final second = b.scheduledAt ?? b.plannedDate;
  if (first == null || second == null) {
    if (first == second) return b.id.compareTo(a.id);
    return first == null ? 1 : -1;
  }
  final comparison = first.compareTo(second);
  return comparison == 0 ? b.id.compareTo(a.id) : comparison;
}
