import 'package:material_ui/material_ui.dart';

import '../../app/app_module.dart';
import '../../core/storage/record_controller.dart';
import '../../core/ui/console_ui.dart';
import '../commands/command_panel.dart';
import '../commands/ssh_command_runner.dart';
import '../connections/remembered_passwords.dart';
import '../connections/server_monitor_settings.dart';
import '../connections/server_profile.dart';
import 'gpu_panel.dart';
import 'server_connection_controller.dart';
import 'server_overview.dart';
import 'server_picker.dart';
import 'slurm_capacity.dart';
import 'status_label.dart';
import 'status_source.dart';

AppModule statusModule(
  ServerConnectionController connection,
  RecordController<ServerProfile> profiles, {
  ServerCommandRunner? commandRunner,
  RememberedPasswords? passwords,
}) => AppModule(
  id: 'server-status',
  label: '服务器',
  icon: Icons.dns_outlined,
  selectedIcon: Icons.dns_rounded,
  headerAction: (_) => ServerPickerAction(
    connection: connection,
    profiles: profiles,
    passwords: passwords,
  ),
  page: (_) => _StatusView(
    connection: connection,
    profiles: profiles,
    commandRunner: commandRunner,
  ),
  homeCard: (_, open) =>
      _StatusView(connection: connection, profiles: profiles, open: open),
);

class _StatusView extends StatelessWidget {
  const _StatusView({
    required this.connection,
    required this.profiles,
    this.open,
    this.commandRunner,
  });

  final ServerConnectionController connection;
  final RecordController<ServerProfile> profiles;
  final VoidCallback? open;
  final ServerCommandRunner? commandRunner;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([connection, profiles]),
    builder: (context, _) {
      final data = connection.snapshot;
      final error = connection.error;
      final busy = connection.busy;
      final metrics = data?.metrics ?? const <ServerMetric>[];
      final target = data == null ? null : connection.selected;
      final runner = commandRunner;
      final body = ServerOverview(
        snapshot: data,
        metrics: open == null
            ? metrics
            : metrics
                  .where(
                    (metric) =>
                        connection.selected?.monitor.shows(metric.option) ??
                        true,
                  )
                  .toList(),
        compact: open != null,
        busy: busy,
        failed: error != null,
        action: open ?? (busy ? null : connection.refresh),
        commandAction: target == null || runner == null
            ? null
            : () => Navigator.of(context).push<void>(
                MaterialPageRoute(
                  builder: (_) => CommandPanel(
                    target: target,
                    execute: (command, {directory}) => connection.runCommand(
                      runner,
                      target,
                      command,
                      directory: directory,
                    ),
                  ),
                ),
              ),
        emptyHint: open == null && !busy && data == null
            ? error ??
                  (profiles.items.isEmpty ? '请先在设置中添加服务器。' : '点右上角选择服务器并连接。')
            : null,
      );
      if (open != null) return body;
      return ConsolePage(
        children: [
          body,
          if (data != null && error != null)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(
                error,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            ),
          if (data?.gpu case final gpu?)
            if (connection.selected?.monitor.shows(MonitorOption.gpu) ??
                false) ...[
              const SizedBox(height: 14),
              GpuPanel(snapshot: gpu),
            ],
          for (final section in data?.workloads ?? const <WorkloadSection>[])
            if (connection.selected?.monitor.shows(section.option) ??
                false) ...[
              const SizedBox(height: 14),
              _WorkloadPanel(section: section),
            ],
        ],
      );
    },
  );
}

class _WorkloadPanel extends StatelessWidget {
  const _WorkloadPanel({required this.section});

  final WorkloadSection section;

  @override
  Widget build(BuildContext context) => Panel(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SectionTitle(section.title),
        if (section.option == MonitorOption.slurm)
          _SlurmCapacityView(nodes: section.slurmCapacity),
        const SizedBox(height: 8),
        Divider(height: 1, color: context.rule),
        if (section.jobs.isEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 12),
            child: Text(
              section.issue ?? '没有符合条件的记录。',
              style: TextStyle(color: context.muted),
            ),
          ),
        for (final (index, job) in section.jobs.indexed) ...[
          if (index > 0) Divider(height: 1, color: context.rule),
          if (job.slurm case final fields?)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          job.name,
                          style: const TextStyle(fontWeight: FontWeight.w600),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Text(
                        job.state,
                        style: TextStyle(color: context.muted, fontSize: 12),
                      ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  Wrap(
                    spacing: 6,
                    runSpacing: 4,
                    children: [
                      StatusLabel(
                        label: fields.user.isEmpty ? '用户未知' : fields.user,
                        color: const Color(0xFF285D94),
                      ),
                      StatusLabel(
                        label: '作业 ${fields.jobId}',
                        color: const Color(0xFF6748A0),
                      ),
                      if (fields.elapsed.isNotEmpty)
                        StatusLabel(
                          label: fields.elapsed,
                          color: const Color(0xFF17675E),
                        ),
                      for (final label in job.gpuLabels)
                        StatusLabel(
                          label: label,
                          color: const Color(0xFF8A4B18),
                        ),
                      if (job.pendingReason case final reason?)
                        StatusLabel(
                          label: reason,
                          color: const Color(0xFF775C20),
                        ),
                    ],
                  ),
                ],
              ),
            )
          else
            ListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(job.name),
              subtitle: job.source.isEmpty ? null : Text(job.source),
              trailing: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 112),
                child: Text(
                  job.state,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ),
        ],
        if (section.limited)
          Text('仅显示前 40 条记录。', style: TextStyle(color: context.muted)),
      ],
    ),
  );
}

class _SlurmCapacityView extends StatelessWidget {
  const _SlurmCapacityView({required this.nodes});

  final Map<String, SlurmCapacity>? nodes;

  @override
  Widget build(BuildContext context) {
    final available = nodes;
    final caption = Theme.of(context).textTheme.bodySmall
        ?.copyWith(color: context.muted);
    if (available == null || available.isEmpty) {
      return Padding(
        padding: const EdgeInsets.only(top: 8),
        child: Text(
          available == null ? '暂时无法读取集群剩余容量' : '当前没有可调度节点',
          style: caption,
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('集群剩余容量（估算）', style: caption),
          const SizedBox(height: 5),
          _capacityLabels((
            cpus: _total(available.values.map((node) => node.cpus)),
            memoryMiB: _total(available.values.map((node) => node.memoryMiB)),
            gpus: _total(available.values.map((node) => node.gpus)),
          )),
          if (available.length > 1)
            ExpansionTile(
              dense: true,
              tilePadding: EdgeInsets.zero,
              expandedCrossAxisAlignment: CrossAxisAlignment.start,
              title: Text('按节点查看 · ${available.length} 个', style: caption),
              children: [
                for (final node in available.entries)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(node.key, style: caption),
                        const SizedBox(height: 4),
                        _capacityLabels(node.value),
                      ],
                    ),
                  ),
              ],
            ),
        ],
      ),
    );
  }

  int? _total(Iterable<int?> values) {
    var sum = 0;
    for (final value in values) {
      if (value == null) return null;
      sum += value;
    }
    return sum;
  }

  Widget _capacityLabels(SlurmCapacity capacity) {
    final memory = capacity.memoryMiB;
    return Wrap(
      spacing: 6,
      runSpacing: 4,
      children: [
        StatusLabel(
          label: 'CPU ${capacity.cpus ?? '—'}',
          color: const Color(0xFF285D94),
        ),
        StatusLabel(
          label:
              '内存 ${memory == null ? '—' : '${(memory / 1024).toStringAsFixed(1)} GiB'}',
          color: const Color(0xFF17675E),
        ),
        StatusLabel(
          label: 'GPU ${capacity.gpus ?? '—'}',
          color: const Color(0xFF8A4B18),
        ),
      ],
    );
  }
}
