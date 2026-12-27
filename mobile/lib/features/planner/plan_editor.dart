import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../core/ui/console_ui.dart';
import 'plan_colors.dart';
import 'plan_date_picker.dart';
import 'plan_entry.dart';

class PlanEditor extends StatefulWidget {
  const PlanEditor({
    super.key,
    this.initialPeriod,
    required this.busy,
    required this.availableTags,
    required this.availableCategories,
    required this.onSave,
    required this.onClose,
  }) : entry = null,
       onAutoSave = null;

  const PlanEditor.edit({
    super.key,
    required PlanEntry this.entry,
    required this.availableTags,
    required this.availableCategories,
    required this.onAutoSave,
  }) : initialPeriod = null,
       busy = false,
       onSave = null,
       onClose = null;

  final PlanEntry? entry;
  final PlanPeriod? initialPeriod;
  final bool busy;
  final Map<String, PlanLabelColor?> availableTags;
  final Map<String, PlanLabelColor?> availableCategories;
  final ValueChanged<PlanEntry>? onSave;
  final VoidCallback? onClose;
  final Future<bool> Function(PlanEntry)? onAutoSave;

  @override
  State<PlanEditor> createState() => _PlanEditorState();
}

enum _EditorOption { priority, tags, category, schedule }

class _PlanEditorState extends State<PlanEditor> {
  final _form = GlobalKey<FormState>();
  final _optionsKey = GlobalKey();
  final _scroll = ScrollController();
  final _newName = TextEditingController();
  _EditorOption? _option;
  bool _creating = false;
  PlanLabelColor _newColor = PlanLabelColor.blue;
  Timer? _saveTimer;
  Future<bool>? _writing;
  int _revision = 0;
  int _savedRevision = 0;
  bool _saveFailed = false;

  @override
  void dispose() {
    _saveTimer?.cancel();
    _scroll.dispose();
    _newName.dispose();
    super.dispose();
  }

  late PlanKind _kind = widget.entry?.kind ?? PlanKind.task;
  late PlanUrgency _urgency = widget.entry?.urgency ?? PlanUrgency.none;
  late DateTime? _date = widget.entry == null
      ? widget.initialPeriod?.date ?? DateUtils.dateOnly(DateTime.now())
      : widget.entry?.plannedDate;
  late PlanSchedule _schedule =
      widget.entry?.schedule ??
      widget.initialPeriod?.schedule ??
      PlanSchedule.ongoing;
  late String _title = widget.entry?.title ?? '';
  late String _details = widget.entry?.details ?? '';
  late String _content = widget.entry?.content ?? '';
  late List<String> _tags = widget.entry?.tags ?? const [];
  late String _category = widget.entry?.category ?? '';
  late final _tagChoices = <String, PlanLabelColor?>{
    ...widget.availableTags,
    ...?widget.entry?.tagColors,
  };
  late final _categoryChoices = <String, PlanLabelColor?>{
    PlanKind.task.label: null,
    PlanKind.idea.label: null,
    ...widget.availableCategories,
    _category: ?widget.entry?.categoryColor,
  };

  Future<void> pickDate(PlanSchedule schedule) async {
    FocusScope.of(context).unfocus();
    setState(() => _option = null);
    final result = await pickPlanDate(
      context,
      initial: _date ?? DateTime.now(),
      schedule: schedule,
    );
    if (mounted && result != null) {
      setState(() {
        _date = schedule == PlanSchedule.week ? planWeekStart(result) : result;
        _schedule = schedule;
        _option = null;
      });
      _changed();
    }
  }

  void _toggle(_EditorOption option) {
    _newName.clear();
    setState(() {
      _option = _option == option ? null : option;
      _creating = false;
    });
    if (_option != null) _revealOptions();
  }

  void _revealOptions() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final anchor = _optionsKey.currentContext;
      if (widget.entry != null && anchor != null) {
        Scrollable.ensureVisible(
          anchor,
          alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtEnd,
        );
      } else if (_scroll.hasClients) {
        _scroll.jumpTo(_scroll.position.maxScrollExtent);
      }
    });
  }

  IconData _flagIcon(PlanUrgency urgency) =>
      urgency == PlanUrgency.none ? Icons.outlined_flag : Icons.flag_rounded;

  String get _dateTooltip {
    final date = _date;
    if (_kind == PlanKind.task && _schedule == PlanSchedule.ongoing) {
      return '长期任务';
    }
    if (_kind == PlanKind.task &&
        _schedule == PlanSchedule.week &&
        date != null) {
      return '周任务：${localDate(date)} – ${localDate(planWeekEnd(date))}';
    }
    if (date == null) return '日期';
    if (DateUtils.isSameDay(date, DateTime.now())) return '日期：今天';
    return '日期：${date.year}年${localDate(date)}';
  }

  String get _dateLabel {
    final date = _date;
    if (_kind != PlanKind.task) return date == null ? '日期' : localDate(date);
    if (date == null) return _schedule.label;
    final range = switch (_schedule) {
      PlanSchedule.day => localDate(date),
      PlanSchedule.week => '${localDate(date)}–${localDate(planWeekEnd(date))}',
      PlanSchedule.ongoing => '${localDate(date)}起',
    };
    return '${_schedule.label} · $range';
  }

  IconData get _dateIcon => _date == null
      ? Icons.calendar_today_outlined
      : Icons.event_available_outlined;
  String get _priorityTooltip =>
      _urgency == PlanUrgency.none ? '优先级' : '优先级：${_urgency.label}';
  String get _categoryTooltip => _category.isEmpty ? '分类' : '分类：$_category';
  String get _tagsTooltip => _tags.isEmpty ? '标签' : '标签：${_tags.join('、')}';

  void _editDate() {
    if (_kind == PlanKind.task) {
      _toggle(_EditorOption.schedule);
    } else {
      pickDate(PlanSchedule.day);
    }
  }

  Widget _metadata() => Wrap(
    spacing: 6,
    runSpacing: 2,
    children: [
      _EditInfoChip(
        label: _dateLabel,
        tooltip: _dateTooltip,
        icon: _dateIcon,
        color: _kind == PlanKind.task
            ? _schedule.color(context)
            : context.accent,
        onPressed: _editDate,
      ),
      _EditInfoChip(
        label: _urgency == PlanUrgency.none ? '优先级' : _urgency.label,
        tooltip: _priorityTooltip,
        icon: _flagIcon(_urgency),
        color: _urgency.color(context),
        onPressed: () => _toggle(_EditorOption.priority),
      ),
      _EditInfoChip(
        label: _category.isEmpty ? '分类' : _category,
        tooltip: _categoryTooltip,
        icon: Icons.folder_outlined,
        color: _categoryChoices[_category]?.color(context) ?? context.muted,
        onPressed: () => _toggle(_EditorOption.category),
      ),
      _EditInfoChip(
        label: _tags.isEmpty ? '标签' : '标签 ${_tags.length}',
        tooltip: _tagsTooltip,
        icon: Icons.sell_outlined,
        color: context.accent,
        onPressed: () => _toggle(_EditorOption.tags),
      ),
      for (final tag in _tags)
        _EditInfoChip(
          label: '#$tag',
          tooltip: '编辑标签：$tag',
          color: _tagChoices[tag]?.color(context) ?? context.accent,
          onPressed: () => _toggle(_EditorOption.tags),
        ),
    ],
  );

  Widget _options() => switch (_option) {
    null => const SizedBox.shrink(),
    _EditorOption.priority => Align(
      alignment: Alignment.centerLeft,
      child: SizedBox(
        width: 172,
        child: Material(
          color: context.colors.surfaceContainerLow,
          borderRadius: BorderRadius.circular(10),
          clipBehavior: Clip.antiAlias,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (final urgency in PlanUrgency.values)
                ListTile(
                  dense: true,
                  minTileHeight: 40,
                  horizontalTitleGap: 8,
                  leading: Icon(
                    _flagIcon(urgency),
                    color: urgency.color(context),
                    size: 19,
                  ),
                  title: Text(urgency.label),
                  selected: _urgency == urgency,
                  onTap: () {
                    setState(() {
                      _urgency = urgency;
                      _option = null;
                    });
                    _changed();
                  },
                ),
            ],
          ),
        ),
      ),
    ),
    _EditorOption.tags => _names(tags: true),
    _EditorOption.category => _names(tags: false),
    _EditorOption.schedule => Wrap(
      spacing: 6,
      children: [
        for (final schedule in [
          PlanSchedule.ongoing,
          PlanSchedule.week,
          PlanSchedule.day,
        ])
          ChoiceChip(
            label: Text(
              schedule.label,
              style: TextStyle(color: schedule.color(context)),
            ),
            color: WidgetStateProperty.resolveWith(
              (states) => states.contains(WidgetState.selected)
                  ? Color.alphaBlend(
                      schedule.color(context).withValues(alpha: .20),
                      context.paper,
                    )
                  : context.tint(schedule.color(context)),
            ),
            checkmarkColor: schedule.color(context),
            side: BorderSide(
              color: schedule.color(context).withValues(alpha: .30),
            ),
            selected: _schedule == schedule,
            onSelected: (_) {
              if (schedule == PlanSchedule.ongoing) {
                setState(() {
                  if (_schedule != schedule) {
                    _date = DateUtils.dateOnly(DateTime.now());
                  }
                  _schedule = schedule;
                  _option = null;
                });
                _changed();
              } else {
                pickDate(schedule);
              }
            },
          ),
        if ((_schedule, _date) case (PlanSchedule.week, final date?))
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Text('${localDate(date)} – ${localDate(planWeekEnd(date))}'),
          ),
      ],
    ),
  };

  Widget _names({required bool tags}) {
    final choices = tags ? _tagChoices : _categoryChoices;
    void select(String name, {bool toggle = true}) {
      setState(() {
        if (tags) {
          if (_tags.contains(name)) {
            if (toggle) _tags = _tags.where((tag) => tag != name).toList();
          } else {
            _tags = [..._tags, name];
          }
        } else {
          _category = toggle && _category == name ? '' : name;
          if (_kind == PlanKind.task || _kind == PlanKind.idea) {
            _kind = _category == PlanKind.idea.label
                ? PlanKind.idea
                : PlanKind.task;
          }
          _option = null;
        }
      });
      _changed();
    }

    void create() {
      final name = _newName.text.trim();
      if (name.isEmpty) return;
      final existing = choices.keys
          .where((choice) => choice.toLowerCase() == name.toLowerCase())
          .firstOrNull;
      if (existing == null) choices[name] = _newColor;
      select(existing ?? name, toggle: false);
      _newName.clear();
      setState(() => _creating = false);
    }

    final type = tags ? '标签' : '分类';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Wrap(
          spacing: 6,
          children: [
            for (final MapEntry(key: name, value: color) in choices.entries)
              FilterChip(
                label: Text(name, overflow: TextOverflow.ellipsis),
                labelStyle: TextStyle(color: color?.color(context)),
                backgroundColor: color == null
                    ? null
                    : context.tint(color.color(context)),
                selectedColor: color == null
                    ? null
                    : Color.alphaBlend(
                        color.color(context).withValues(alpha: .20),
                        context.paper,
                      ),
                checkmarkColor: color?.color(context),
                selected: tags ? _tags.contains(name) : _category == name,
                onSelected: (_) => select(name),
              ),
            if (!_creating)
              ActionChip(
                avatar: const Icon(Icons.add, size: 16),
                label: Text('新建$type'),
                onPressed: () {
                  setState(() {
                    _newColor = PlanLabelColor.blue;
                    _creating = true;
                  });
                  _revealOptions();
                },
              ),
          ],
        ),
        if (_creating) ...[
          Wrap(
            children: [
              for (final color in PlanLabelColor.values)
                IconButton(
                  tooltip: color.label,
                  isSelected: _newColor == color,
                  onPressed: () => setState(() => _newColor = color),
                  icon: CircleAvatar(
                    radius: 12,
                    backgroundColor: color.color(context),
                    child: _newColor == color
                        ? Icon(Icons.check, color: context.paper, size: 15)
                        : null,
                  ),
                ),
            ],
          ),
          TextField(
            key: ValueKey(_option),
            controller: _newName,
            autofocus: true,
            textInputAction: TextInputAction.done,
            onSubmitted: (_) => create(),
            decoration: InputDecoration(
              isDense: true,
              hintText: '输入$type名称',
              suffixIcon: IconButton(
                tooltip: '确认新建',
                icon: const Icon(Icons.check),
                onPressed: create,
              ),
            ),
          ),
        ],
      ],
    );
  }

  void submit() {
    if (widget.busy) return;
    final form = _form.currentState!;
    if (!form.validate()) return;
    widget.onSave?.call(_draft());
  }

  void _changed() {
    if (widget.entry == null) return;
    setState(() {
      _revision++;
      _saveFailed = false;
    });
    _saveTimer?.cancel();
    if (_title.trim().isNotEmpty) {
      _saveTimer = Timer(const Duration(milliseconds: 350), _flush);
    }
  }

  Future<bool> _flush() async {
    _saveTimer?.cancel();
    if (_writing case final pending?) return pending;
    if (_revision == _savedRevision) return true;
    if (_title.trim().isEmpty) return false;
    final writing = _writeChanges();
    _writing = writing;
    try {
      return await writing;
    } finally {
      _writing = null;
    }
  }

  Future<bool> _writeChanges() async {
    while (mounted && _revision != _savedRevision) {
      if (_title.trim().isEmpty) return false;
      final revision = _revision;
      final saved = await widget.onAutoSave!(_draft());
      if (!mounted) return saved;
      if (!saved) {
        setState(() => _saveFailed = true);
        return false;
      }
      setState(() {
        _savedRevision = revision;
        _saveFailed = false;
      });
    }
    return true;
  }

  Future<void> _leaveEditor() async {
    if (!_form.currentState!.validate()) return;
    if (await _flush() &&
        mounted &&
        ModalRoute.of(context)?.isCurrent == true) {
      Navigator.of(context).pop();
    }
  }

  PlanEntry _draft() {
    final date = _date;
    final time = widget.entry?.scheduledAt;
    final schedule = _kind == PlanKind.task ? _schedule : PlanSchedule.day;
    return PlanEntry(
      id: widget.entry?.id ?? '${DateTime.now().microsecondsSinceEpoch}',
      title: _title.trim(),
      details: _details.trim(),
      content: _content,
      urgency: _urgency,
      kind: _kind,
      tags: _tags,
      tagColors: {for (final tag in _tags) tag: ?_tagChoices[tag]},
      category: _category,
      categoryColor: _categoryChoices[_category],
      assignedDays: _kind == PlanKind.task
          ? widget.entry?.assignedDays ?? const []
          : const [],
      assignedWeeks: _kind == PlanKind.task
          ? widget.entry?.assignedWeeks ?? const []
          : const [],
      date: date,
      schedule: schedule,
      scheduledAt:
          schedule == PlanSchedule.day &&
              _kind.isPlan &&
              date != null &&
              time != null
          ? DateTime(date.year, date.month, date.day, time.hour, time.minute)
          : null,
      done: _kind.canComplete && (widget.entry?.done ?? false),
      completionNote: widget.entry?.completionNote ?? '',
      completedAt: widget.entry?.completedAt,
      deletedAt: widget.entry?.deletedAt,
    );
  }

  @override
  Widget build(BuildContext context) {
    final isEditing = widget.entry != null;
    final text = Theme.of(context).textTheme;
    return PopScope(
      canPop: !isEditing,
      onPopInvokedWithResult: (didPop, _) {
        if (isEditing && !didPop) unawaited(_leaveEditor());
      },
      child: Material(
        color: context.paper,
        shape: isEditing ? null : Border(top: BorderSide(color: context.rule)),
        child: Center(
          heightFactor: isEditing ? null : 1,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 760),
            child: Form(
              key: _form,
              child: Column(
                mainAxisSize: isEditing ? MainAxisSize.max : MainAxisSize.min,
                children: [
                  Flexible(
                    fit: isEditing ? FlexFit.tight : FlexFit.loose,
                    child: SingleChildScrollView(
                      controller: _scroll,
                      padding: EdgeInsets.fromLTRB(
                        16,
                        8,
                        16,
                        isEditing ? 20 : 0,
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          TextFormField(
                            autofocus: !isEditing,
                            initialValue: _title,
                            textInputAction: TextInputAction.next,
                            style: isEditing
                                ? text.headlineSmall?.copyWith(
                                    fontWeight: FontWeight.w700,
                                  )
                                : text.titleLarge,
                            decoration: const InputDecoration(
                              hintText: '准备做什么',
                              border: InputBorder.none,
                              isDense: true,
                            ),
                            validator: (value) =>
                                value == null || value.trim().isEmpty
                                ? '请填写标题'
                                : null,
                            onChanged: (value) {
                              _title = value;
                              _changed();
                            },
                          ),
                          TextFormField(
                            initialValue: _details,
                            style: text.bodySmall?.copyWith(
                              color: context.muted,
                            ),
                            decoration: const InputDecoration(
                              hintText: '描述',
                              border: InputBorder.none,
                              isDense: true,
                            ),
                            minLines: 1,
                            maxLines: isEditing ? null : 3,
                            onChanged: (value) {
                              _details = value;
                              _changed();
                            },
                          ),
                          if (isEditing) _metadata(),
                          if (_option != null) ...[
                            const SizedBox(height: 6),
                            KeyedSubtree(key: _optionsKey, child: _options()),
                          ],
                          if (isEditing) ...[
                            const SizedBox(height: 12),
                            TextFormField(
                              initialValue: _content,
                              keyboardType: TextInputType.multiline,
                              textInputAction: TextInputAction.newline,
                              minLines: 10,
                              maxLines: null,
                              decoration: InputDecoration(
                                hintText: '正文',
                                border: OutlineInputBorder(
                                  borderRadius: BorderRadius.all(
                                    Radius.circular(10),
                                  ),
                                  borderSide: BorderSide.none,
                                ),
                                filled: true,
                                fillColor: context.colors.surfaceContainerLow,
                                alignLabelWithHint: true,
                              ),
                              onChanged: (value) {
                                _content = value;
                                _changed();
                              },
                            ),
                            const SizedBox(height: 8),
                            Align(
                              alignment: Alignment.centerRight,
                              child: _saveFailed
                                  ? TextButton(
                                      onPressed: _flush,
                                      child: const Text('保存失败，重试'),
                                    )
                                  : Text(
                                      _title.trim().isEmpty
                                          ? '填写标题后自动保存'
                                          : _revision != _savedRevision
                                          ? '正在保存…'
                                          : _savedRevision == 0
                                          ? '自动保存'
                                          : '已自动保存',
                                      style: text.bodySmall?.copyWith(
                                        color: context.muted,
                                      ),
                                    ),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
                  if (!isEditing)
                    SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          IconButton(
                            tooltip: _dateTooltip,
                            icon: Icon(_dateIcon),
                            onPressed: _editDate,
                          ),
                          IconButton(
                            tooltip: _priorityTooltip,
                            color: _urgency.color(context),
                            icon: Icon(_flagIcon(_urgency)),
                            onPressed: () => _toggle(_EditorOption.priority),
                          ),
                          IconButton(
                            tooltip: _tagsTooltip,
                            icon: Icon(
                              _tags.isEmpty ? Icons.sell_outlined : Icons.sell,
                            ),
                            onPressed: () => _toggle(_EditorOption.tags),
                          ),
                          IconButton(
                            tooltip: _categoryTooltip,
                            icon: Icon(
                              _category.isEmpty
                                  ? Icons.folder_outlined
                                  : Icons.folder,
                            ),
                            onPressed: () => _toggle(_EditorOption.category),
                          ),
                          IconButton(
                            tooltip: '取消',
                            icon: const Icon(Icons.close),
                            onPressed: widget.busy ? null : widget.onClose,
                          ),
                          IconButton.filled(
                            tooltip: '保存',
                            icon: const Icon(Icons.arrow_upward),
                            onPressed: widget.busy ? null : submit,
                          ),
                        ],
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _EditInfoChip extends StatelessWidget {
  const _EditInfoChip({
    required this.label,
    required this.tooltip,
    required this.color,
    required this.onPressed,
    this.icon,
  });

  final String label;
  final String tooltip;
  final Color color;
  final VoidCallback onPressed;
  final IconData? icon;

  @override
  Widget build(BuildContext context) => ActionChip(
    avatar: icon == null ? null : Icon(icon, size: 15, color: color),
    label: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 210),
      child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis),
    ),
    labelStyle: TextStyle(color: color, fontSize: 12),
    tooltip: tooltip,
    backgroundColor: context.tint(color),
    side: BorderSide(color: color.withValues(alpha: .22)),
    visualDensity: VisualDensity.compact,
    onPressed: onPressed,
  );
}
