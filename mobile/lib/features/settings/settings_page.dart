import 'package:material_ui/material_ui.dart';

import '../../app/app_module.dart';
import '../../app/appearance_controller.dart';
import '../../app/menu_controller.dart';
import '../../core/ui/console_ui.dart';

class SettingsPage extends StatelessWidget {
  const SettingsPage({
    super.key,
    required this.menu,
    required this.modules,
    required this.connections,
    this.appearance,
  });

  final AppMenuController menu;
  final List<AppModule> modules;
  final Widget connections;
  final AppearanceController? appearance;

  @override
  Widget build(BuildContext context) {
    final homeCards = menu.value.arrange(
      modules.where((module) => module.homeCard != null).toList(),
    );
    final ordered = [
      ...homeCards,
      ...modules.where((module) => module.homeCard == null),
    ];
    final navigation = menu.value.arrange(
      modules,
      sortBy: ModuleOrder.navigation,
    );
    final editable = menu.loaded && !menu.busy;
    return ConsolePage(
      children: [
        if (appearance case final preference?) ...[
          _AppearanceCard(preference: preference),
          const SizedBox(height: 14),
        ],
        connections,
        const SizedBox(height: 14),
        for (final module in modules)
          if (module.settingsPage case final buildSettings?) ...[
            Panel(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
              child: ListTile(
                contentPadding: EdgeInsets.zero,
                leading: IconBadge(module.icon, size: 34),
                title: Text('${module.label}设置'),
                trailing: Icon(
                  Icons.chevron_right_rounded,
                  color: context.muted,
                ),
                onTap: () =>
                    Navigator.of(context)
                        .push<void>(MaterialPageRoute(builder: buildSettings)),
              ),
            ),
            const SizedBox(height: 14),
          ],
        Panel(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const SectionTitle('模块与菜单', icon: Icons.tune_rounded),
              const SizedBox(height: 6),
              Text(
                '开关控制模块显示，上下箭头调整首页卡片顺序。',
                style: TextStyle(color: context.muted),
              ),
              StorageStatus(
                busy: menu.busy,
                failed: menu.failed,
                retry: menu.load,
              ),
              for (final (index, module) in ordered.indexed)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: IconBadge(module.icon, size: 34),
                  title: Text(module.label),
                  trailing: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (index < homeCards.length)
                        _OrderButtons(
                          label: '首页${module.label}',
                          up: editable && index > 0
                              ? () => menu.move(homeCards, index, -1)
                              : null,
                          down: editable && index < homeCards.length - 1
                              ? () => menu.move(homeCards, index, 1)
                              : null,
                        ),
                      Switch(
                        value: !menu.value.hidden.contains(module.id),
                        onChanged: editable
                            ? (visible) => menu.setVisible(module.id, visible)
                            : null,
                      ),
                    ],
                  ),
                ),
              if (ordered.isEmpty)
                Padding(
                  padding: EdgeInsets.only(top: 12),
                  child: Text(
                    '暂无可配置的功能模块',
                    style: TextStyle(color: context.muted),
                  ),
                ),
            ],
          ),
        ),
        if (navigation.isNotEmpty) ...[
          const SizedBox(height: 12),
          Panel(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const SectionTitle('底部菜单顺序', icon: Icons.view_week_outlined),
                const SizedBox(height: 6),
                Text('首页和设置固定在两端。', style: TextStyle(color: context.muted)),
                for (final (index, module) in navigation.indexed)
                  ListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    leading: IconBadge(module.icon, size: 32),
                    title: Text(module.label),
                    trailing: _OrderButtons(
                      label: '底部菜单${module.label}',
                      up: editable && index > 0
                          ? () => menu.move(
                              navigation,
                              index,
                              -1,
                              sortBy: ModuleOrder.navigation,
                            )
                          : null,
                      down: editable && index < navigation.length - 1
                          ? () => menu.move(
                              navigation,
                              index,
                              1,
                              sortBy: ModuleOrder.navigation,
                            )
                          : null,
                    ),
                  ),
              ],
            ),
          ),
        ],
      ],
    );
  }
}

class _AppearanceCard extends StatelessWidget {
  const _AppearanceCard({required this.preference});

  final AppearanceController preference;

  static const options = [
    (mode: ThemeMode.system, label: '跟随系统'),
    (mode: ThemeMode.light, label: '浅色'),
    (mode: ThemeMode.dark, label: '深色'),
  ];

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: preference,
    builder: (context, _) => Panel(
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const SectionTitle('外观'),
          const SizedBox(height: 12),
          Row(
            children: [
              for (final (index, option) in options.indexed) ...[
                if (index > 0) const SizedBox(width: 8),
                Expanded(
                  child: _AppearanceOption(
                    mode: option.mode,
                    label: option.label,
                    selected: preference.value == option.mode,
                    onTap: preference.busy || preference.value == option.mode
                        ? null
                        : () => preference.save(option.mode),
                  ),
                ),
              ],
            ],
          ),
          StorageStatus(
            busy: false,
            failed: preference.failed,
            retry: preference.load,
          ),
        ],
      ),
    ),
  );
}

class _AppearanceOption extends StatelessWidget {
  const _AppearanceOption({
    required this.mode,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final ThemeMode mode;
  final String label;
  final bool selected;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => Semantics(
    selected: selected,
    button: true,
    child: Material(
      color: selected ? context.tint(context.accent) : Colors.transparent,
      borderRadius: BorderRadius.circular(9),
      child: InkWell(
        borderRadius: BorderRadius.circular(9),
        onTap: onTap,
        child: DecoratedBox(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(9),
            border: Border.all(color: selected ? context.accent : context.rule),
          ),
          child: Padding(
            padding: const EdgeInsets.all(7),
            child: Column(
              children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(5),
                  child: SizedBox(
                    height: 56,
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        if (mode != ThemeMode.dark)
                          const Expanded(
                            child: _AppearancePreview(dark: false),
                          ),
                        if (mode != ThemeMode.light)
                          const Expanded(child: _AppearancePreview(dark: true)),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 7),
                Text(
                  label,
                  maxLines: 1,
                  style: Theme.of(context).textTheme.labelMedium?.copyWith(
                    fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                    color: selected ? context.accent : context.muted,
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

class _AppearancePreview extends StatelessWidget {
  const _AppearancePreview({required this.dark});

  final bool dark;

  @override
  Widget build(BuildContext context) {
    final canvas = dark ? const Color(0xFF202833) : const Color(0xFFF4F6F9);
    final tile = dark ? const Color(0xFF2D3947) : Colors.white;
    final line = dark ? const Color(0xFF607184) : const Color(0xFFD8E0E9);
    final ink = dark ? const Color(0xFFA9B9C9) : const Color(0xFF8192A6);
    return DecoratedBox(
      decoration: BoxDecoration(
        color: canvas,
        border: Border.all(color: line),
      ),
      child: Padding(
        padding: const EdgeInsets.all(4),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            FractionallySizedBox(
              widthFactor: .6,
              child: Container(height: 3, color: ink),
            ),
            const SizedBox(height: 4),
            Expanded(
              child: Container(
                width: double.infinity,
                padding: const EdgeInsets.all(3),
                decoration: BoxDecoration(
                  color: tile,
                  borderRadius: BorderRadius.circular(3),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    FractionallySizedBox(
                      widthFactor: .66,
                      child: Container(height: 2, color: line),
                    ),
                    const SizedBox(height: 4),
                    Container(height: 2, color: line),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 4),
            Container(
              height: 7,
              decoration: BoxDecoration(
                color: tile,
                borderRadius: BorderRadius.circular(3),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _OrderButtons extends StatelessWidget {
  const _OrderButtons({required this.label, this.up, this.down});

  final String label;
  final VoidCallback? up;
  final VoidCallback? down;

  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      IconButton(
        tooltip: '上移$label',
        onPressed: up,
        icon: const Icon(Icons.arrow_upward_rounded, size: 19),
      ),
      IconButton(
        tooltip: '下移$label',
        onPressed: down,
        icon: const Icon(Icons.arrow_downward_rounded, size: 19),
      ),
    ],
  );
}
