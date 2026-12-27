import '../../core/storage/record_store.dart';

enum MonitorOption {
  cpu('CPU 使用率', '显示 CPU 占用情况'),
  memory('内存使用率', '显示已用内存比例'),
  disk('磁盘使用率', '显示已挂载本地磁盘总容量和已用空间'),
  gpu('GPU 状态', '显示显卡指标、占用用户及 Slurm 来源'),
  slurm('Slurm 任务', '显示集群中当前账号有权查看的所有用户任务'),
  docker('Docker 容器', '显示运行中的容器和状态'),
  systemd('systemd 失败服务', '显示处于失败状态的系统服务');

  const MonitorOption(this.label, this.description);

  final String label;
  final String description;
}

class ServerMonitorSettings {
  const ServerMonitorSettings() : _enabled = _defaults;
  const ServerMonitorSettings._(this._enabled);

  factory ServerMonitorSettings.fromJson(Object? value) {
    if (value is! Map) return const ServerMonitorSettings();
    return ServerMonitorSettings._(
      Set.unmodifiable(
        MonitorOption.values.where((option) {
          final setting = value[option.name];
          return setting is bool ? setting : _defaults.contains(option);
        }),
      ),
    );
  }

  static const _defaults = {
    MonitorOption.cpu,
    MonitorOption.memory,
    MonitorOption.disk,
    MonitorOption.gpu,
  };
  final Set<MonitorOption> _enabled;

  bool shows(MonitorOption option) => _enabled.contains(option);

  ServerMonitorSettings set(MonitorOption option, bool show) {
    final values = {..._enabled};
    if (show) {
      values.add(option);
    } else {
      values.remove(option);
    }
    return ServerMonitorSettings._(Set.unmodifiable(values));
  }

  bool matches(ServerMonitorSettings other) =>
      _enabled.length == other._enabled.length &&
      _enabled.containsAll(other._enabled);

  RecordJson toJson() => {
    for (final option in MonitorOption.values) option.name: shows(option),
  };
}
