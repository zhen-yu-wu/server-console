import 'package:material_ui/material_ui.dart';

import '../../core/storage/record_controller.dart';
import '../../core/ui/console_ui.dart';
import 'server_monitor_settings.dart';
import 'server_profile.dart';

class MonitorSettingsPage extends StatefulWidget {
  const MonitorSettingsPage({
    super.key,
    required this.profile,
    required this.profiles,
  });

  final ServerProfile profile;
  final RecordController<ServerProfile> profiles;

  @override
  State<MonitorSettingsPage> createState() => _MonitorSettingsPageState();
}

class _MonitorSettingsPageState extends State<MonitorSettingsPage> {
  late ServerMonitorSettings _settings = widget.profile.monitor;
  bool _saving = false;
  bool _failed = false;

  Future<void> save() async {
    if (_saving || widget.profiles.busy) return;
    setState(() {
      _saving = true;
      _failed = false;
    });
    await widget.profiles.save(widget.profile.withMonitor(_settings));
    if (!mounted) return;
    if (!widget.profiles.failed) {
      Navigator.pop(context);
      return;
    }
    setState(() {
      _saving = false;
      _failed = true;
    });
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('监控设置')),
    body: ConsolePage(
      children: [
        Text(
          widget.profile.name,
          style: Theme.of(context).textTheme.titleLarge,
        ),
        const SizedBox(height: 4),
        Text(widget.profile.address, style: TextStyle(color: context.muted)),
        const SizedBox(height: 16),
        _group('首页指标', [
          MonitorOption.cpu,
          MonitorOption.memory,
          MonitorOption.disk,
        ]),
        const SizedBox(height: 14),
        _group('服务器页 · GPU、任务与服务', [
          MonitorOption.gpu,
          MonitorOption.slurm,
          MonitorOption.docker,
          MonitorOption.systemd,
        ]),
        const SizedBox(height: 14),
        if (_failed)
          const Padding(
            padding: EdgeInsets.only(bottom: 8),
            child: Text('保存失败，请重试。'),
          ),
        FilledButton(
          onPressed: _saving || _settings.matches(widget.profile.monitor)
              ? null
              : save,
          child: Text(_saving ? '保存中…' : '保存设置'),
        ),
      ],
    ),
  );

  Widget _group(String title, List<MonitorOption> options) => Panel(
    child: Column(
      children: [
        SectionTitle(title),
        const SizedBox(height: 6),
        for (final option in options)
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(option.label),
            subtitle: Text(option.description),
            value: _settings.shows(option),
            onChanged: _saving
                ? null
                : (show) {
                    setState(() => _settings = _settings.set(option, show));
                  },
          ),
      ],
    ),
  );
}
