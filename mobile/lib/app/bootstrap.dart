import 'dart:async';

import 'package:flutter/widgets.dart';

import '../core/storage/record_store.dart';
import '../features/blog/blog_admin_api.dart';
import '../features/blog/blog_deployment.dart';
import '../features/blog/blog_module.dart';
import '../features/blog/blog_reading_cache.dart';
import '../features/blog/blog_settings.dart';
import '../features/blog/blog_ssh_access.dart';
import '../features/commands/ssh_command_runner.dart';
import '../features/connections/connection_settings.dart';
import '../features/connections/remembered_passwords.dart';
import '../features/connections/server_profile.dart';
import '../features/connections/ssh_client_service.dart';
import '../features/planner/plan_entry.dart';
import '../features/planner/planner_module.dart';
import '../features/planner/planner_settings.dart';
import '../features/status/server_connection_controller.dart';
import '../features/status/ssh_status_reader.dart';
import '../features/status/status_module.dart';
import 'app_shell.dart';
import 'appearance_controller.dart';
import 'menu_controller.dart';

void startConsole() {
  WidgetsFlutterBinding.ensureInitialized();

  final store = SqliteRecordStore();
  final menu = AppMenuController(store);
  final appearance = AppearanceController(store);
  final profiles = createProfiles(store);
  final planner = createPlanner(store);
  final plannerSettings = createPlannerSettings(store);
  final blogSettings = BlogSettingsController(store);
  const passwords = SecureRememberedPasswords();
  final connection = ServerConnectionController(LinuxSshStatusReader(store));
  final ssh = SshClientService(store);
  final blogAccess = BlogSshAccess(profiles, ssh, passwords);
  profiles.addListener(() => connection.syncProfiles(profiles.items));

  final modules = [
    statusModule(
      connection,
      profiles,
      commandRunner: SshCommandRunner(ssh),
      passwords: passwords,
    ),
    plannerModule(planner, calendarStore: store, settings: plannerSettings),
    blogModule(
      blogSettings,
      menu,
      readingCache: BlogReadingCache(store),
      deployment: BlogDeployment(blogAccess, blogSettings),
      adminApi: (_, settings) =>
          BlogAdminApi(settings: settings, access: blogAccess),
    ),
  ];

  unawaited(menu.load());
  unawaited(appearance.load());
  unawaited(profiles.load());
  unawaited(planner.load());
  unawaited(plannerSettings.load());
  unawaited(blogSettings.load());

  runApp(
    ConsoleApp(
      modules: modules,
      menu: menu,
      appearance: appearance,
      connections: ConnectionSettings(profiles: profiles, passwords: passwords),
    ),
  );
}
