import 'package:material_ui/material_ui.dart';

import '../core/ui/console_ui.dart';
import '../features/home/home_page.dart';
import '../features/settings/settings_page.dart';
import 'app_module.dart';
import 'appearance_controller.dart';
import 'menu_controller.dart';

class ConsoleApp extends StatelessWidget {
  const ConsoleApp({
    super.key,
    required this.modules,
    required this.menu,
    required this.connections,
    this.appearance,
  });

  final List<AppModule> modules;
  final AppMenuController menu;
  final Widget connections;
  final AppearanceController? appearance;

  @override
  Widget build(BuildContext context) {
    final preference = appearance;
    if (preference == null) return _buildApp(ThemeMode.system);
    return ListenableBuilder(
      listenable: preference,
      builder: (_, _) => _buildApp(preference.value),
    );
  }

  Widget _buildApp(ThemeMode mode) => MaterialApp(
    debugShowCheckedModeBanner: false,
    title: '服务器控制台',
    locale: const Locale('zh', 'CN'),
    supportedLocales: const [Locale('zh', 'CN')],
    localizationsDelegates: GlobalMaterialLocalizations.delegates,
    themeMode: mode,
    theme: _theme(Brightness.light),
    darkTheme: _theme(Brightness.dark),
    home: _AppShell(
      modules: modules,
      menu: menu,
      connections: connections,
      appearance: appearance,
    ),
  );

  ThemeData _theme(Brightness brightness) {
    final dark = brightness == Brightness.dark;
    final seed = ColorScheme.fromSeed(
      seedColor: consoleSeed,
      brightness: brightness,
    );
    final colors = dark
        ? seed.copyWith(
            surface: const Color(0xFF14181E),
            surfaceContainerLow: const Color(0xFF1B2028),
            outlineVariant: const Color(0xFF343E49),
          )
        : seed.copyWith(
            surface: const Color(0xFFFFFFFF),
            onSurface: const Color(0xFF20262E),
            onSurfaceVariant: const Color(0xFF58616E),
            primary: consoleSeed,
            outlineVariant: const Color(0xFFDDE2E9),
          );
    return ThemeData(
      colorScheme: colors,
      scaffoldBackgroundColor: colors.surface,
      dividerColor: colors.outlineVariant,
      appBarTheme: AppBarTheme(
        backgroundColor: colors.surface,
        foregroundColor: colors.onSurface,
        surfaceTintColor: Colors.transparent,
        centerTitle: false,
      ),
      navigationBarTheme: NavigationBarThemeData(
        height: 64,
        backgroundColor: colors.surface,
        indicatorColor: dark
            ? colors.secondaryContainer
            : const Color(0xFFE9EEF4),
      ),
    );
  }
}

const _home = 'home';
const _settings = 'settings';
const _more = 'more';

class _AppShell extends StatefulWidget {
  const _AppShell({
    required this.modules,
    required this.menu,
    required this.connections,
    this.appearance,
  });

  final List<AppModule> modules;
  final AppMenuController menu;
  final Widget connections;
  final AppearanceController? appearance;

  @override
  State<_AppShell> createState() => _AppShellState();
}

class _AppShellState extends State<_AppShell> {
  String _selected = _home;
  bool _handlingBack = false;

  void select(String id) => setState(() => _selected = id);

  Future<void> goBack(String selected, AppModule? module) async {
    if (_handlingBack || selected == _home) return;
    _handlingBack = true;
    try {
      if (await module?.onBack?.call() == true) return;
      if (mounted && _selected == selected) select(_home);
    } finally {
      _handlingBack = false;
    }
  }

  Future<void> showMore(List<AppModule> modules) async {
    final id = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (context) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          children: [
            for (final module in modules)
              ListTile(
                leading: Icon(module.icon),
                title: Text(module.label),
                selected: module.id == _selected,
                onTap: () => Navigator.pop(context, module.id),
              ),
          ],
        ),
      ),
    );
    if (mounted && id != null) select(id);
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.menu,
    builder: (context, _) {
      final preferences = widget.menu.value;
      final enabled = widget.modules
          .where((module) => !preferences.hidden.contains(module.id))
          .toList();
      final homeOrder = preferences.arrange(enabled);
      final navigationOrder = preferences.arrange(
        enabled,
        sortBy: ModuleOrder.navigation,
      );
      final modulesById = {for (final module in enabled) module.id: module};
      final selected =
          _selected == _settings || modulesById.containsKey(_selected)
          ? _selected
          : _home;
      final directCount = navigationOrder.length <= 3 ? 3 : 2;
      final visible = navigationOrder.take(directCount).toList();
      final overflow = navigationOrder.skip(directCount).toList();
      final destinations = [
        (
          id: _home,
          icon: Icons.space_dashboard_outlined,
          selectedIcon: Icons.space_dashboard_rounded,
          label: '首页',
        ),
        for (final module in visible)
          (
            id: module.id,
            icon: module.icon,
            selectedIcon: module.selectedIcon ?? module.icon,
            label: module.label,
          ),
        if (overflow.isNotEmpty)
          (
            id: _more,
            icon: Icons.more_horiz_rounded,
            selectedIcon: Icons.more_horiz_rounded,
            label: '更多',
          ),
        (
          id: _settings,
          icon: Icons.settings_outlined,
          selectedIcon: Icons.settings_rounded,
          label: '设置',
        ),
      ];
      final barId = overflow.any((module) => module.id == selected)
          ? _more
          : selected;
      final page = switch (selected) {
        _settings => SettingsPage(
          menu: widget.menu,
          modules: widget.modules,
          connections: widget.connections,
          appearance: widget.appearance,
        ),
        _home => HomePage(
          modules: homeOrder,
          open: select,
          openSettings: () => select(_settings),
        ),
        _ => modulesById[selected]!.page(context),
      };

      return PopScope(
        canPop: selected == _home,
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop) goBack(selected, modulesById[selected]);
        },
        child: Scaffold(
          appBar: AppBar(
            actions: [
              if (modulesById[selected]?.headerAction case final action?)
                action(context),
            ],
            shape: Border(bottom: BorderSide(color: context.rule)),
            title:
                modulesById[selected]?.headerTitle?.call(context) ??
                Text(
                  selected == _home
                      ? '运维总览'
                      : selected == _settings
                      ? '设置'
                      : modulesById[selected]!.label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontWeight: FontWeight.w700),
                ),
          ),
          body: SafeArea(
            top: false,
            bottom: false,
            child: KeyedSubtree(key: ValueKey(selected), child: page),
          ),
          bottomNavigationBar: DecoratedBox(
            position: DecorationPosition.foreground,
            decoration: BoxDecoration(
              border: Border(top: BorderSide(color: context.rule)),
            ),
            child: NavigationBar(
              selectedIndex: destinations.indexWhere(
                (destination) => destination.id == barId,
              ),
              onDestinationSelected: (index) {
                final id = destinations[index].id;
                if (id == _more) {
                  showMore(overflow);
                } else {
                  select(id);
                }
              },
              destinations: [
                for (final destination in destinations)
                  NavigationDestination(
                    icon: Icon(destination.icon),
                    selectedIcon: Icon(
                      destination.selectedIcon,
                      color: context.accent,
                    ),
                    label: destination.label,
                  ),
              ],
            ),
          ),
        ),
      );
    },
  );
}
