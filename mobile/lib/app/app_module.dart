import 'package:material_ui/material_ui.dart';

class AppModule {
  const AppModule({
    required this.id,
    required this.label,
    required this.icon,
    this.selectedIcon,
    required this.page,
    this.homeCard,
    this.headerAction,
    this.headerTitle,
    this.settingsPage,
    this.onBack,
  });

  final String id;
  final String label;
  final IconData icon;
  final IconData? selectedIcon;
  final WidgetBuilder page;
  final Widget Function(BuildContext, VoidCallback openModule)? homeCard;
  final WidgetBuilder? headerAction;
  final WidgetBuilder? headerTitle;
  final WidgetBuilder? settingsPage;
  final Future<bool> Function()? onBack;
}
