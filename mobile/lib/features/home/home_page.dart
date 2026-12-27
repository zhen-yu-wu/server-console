import 'package:material_ui/material_ui.dart';

import '../../app/app_module.dart';
import '../../core/ui/console_ui.dart';

class HomePage extends StatelessWidget {
  const HomePage({
    super.key,
    required this.modules,
    required this.open,
    required this.openSettings,
  });

  final List<AppModule> modules;
  final ValueChanged<String> open;
  final VoidCallback openSettings;

  @override
  Widget build(BuildContext context) {
    final now = DateTime.now();
    final weekdays = ['一', '二', '三', '四', '五', '六', '日'];
    final cards = [
      for (final module in modules)
        if (module.homeCard case final buildCard?)
          Padding(
            padding: const EdgeInsets.only(bottom: 14),
            child: buildCard(context, () => open(module.id)),
          ),
    ];
    return ConsolePage(
      children: [
        Row(
          children: [
            Icon(Icons.calendar_today_outlined, size: 15, color: context.muted),
            const SizedBox(width: 8),
            Flexible(
              child: Text(
                '${localDate(now)} · 星期${weekdays[now.weekday - 1]}',
                style: TextStyle(
                  color: context.muted,
                  fontSize: 14,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        ...cards,
        if (cards.isEmpty)
          Panel(
            child: ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.dashboard_customize_outlined),
              title: const Text('首页暂无模块卡片'),
              trailing: TextButton(
                onPressed: openSettings,
                child: const Text('管理模块'),
              ),
            ),
          ),
      ],
    );
  }
}
