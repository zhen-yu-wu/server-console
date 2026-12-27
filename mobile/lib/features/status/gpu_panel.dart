import 'package:material_ui/material_ui.dart';

import '../../core/ui/console_ui.dart';
import 'gpu_status.dart';
import 'status_label.dart';

class GpuPanel extends StatelessWidget {
  const GpuPanel({super.key, required this.snapshot});

  final GpuSnapshot snapshot;

  @override
  Widget build(BuildContext context) {
    final count = snapshot.devices.length;
    final load = snapshot.load;
    final memory = snapshot.memory;
    final partial = [
      load?.count,
      memory?.count,
    ].whereType<int>().any((covered) => covered < count);
    return Panel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SectionTitle(
            'GPU 状态',
            trailing: count > 0
                ? Text('$count 张', style: TextStyle(color: context.muted))
                : null,
          ),
          if (count > 0) ...[
            const SizedBox(height: 12),
            Wrap(
              spacing: 24,
              runSpacing: 10,
              children: [
                _SummaryField(
                  label: '平均利用率',
                  value: load == null ? '—' : '${load.average}%',
                ),
                _SummaryField(
                  label: '显存用量',
                  value: memory == null
                      ? '—'
                      : _memory(memory.used, memory.total),
                ),
              ],
            ),
            if (partial) ...[
              const SizedBox(height: 6),
              Text('汇总仅包含可读取的指标。', style: TextStyle(color: context.muted)),
            ],
            const SizedBox(height: 12),
            for (final device in snapshot.devices) ...[
              Divider(height: 1, color: context.rule),
              _GpuRow(
                device: device,
                processes: snapshot.processesByDevice[device.id],
              ),
            ],
          ],
          for (final issue in snapshot.issues)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(issue, style: TextStyle(color: context.muted)),
            ),
        ],
      ),
    );
  }
}

class _SummaryField extends StatelessWidget {
  const _SummaryField({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    mainAxisSize: MainAxisSize.min,
    children: [
      Text(
        label,
        style: Theme.of(context).textTheme.bodySmall
            ?.copyWith(color: context.muted),
      ),
      Text(value, style: const TextStyle(fontWeight: FontWeight.w700)),
    ],
  );
}

class _GpuRow extends StatelessWidget {
  const _GpuRow({required this.device, required this.processes});

  final GpuDevice device;
  final List<GpuProcess>? processes;

  @override
  Widget build(BuildContext context) {
    final load = device.load;
    final temperature = device.temperature;
    final details = [
      if (load != null) '利用率 $load%',
      if (device.hasMemory)
        '显存 ${_memory(device.memoryUsed!, device.memoryTotal!)}',
      if (temperature != null) '${temperature.round()}°C',
    ];
    final owners =
        <({String? user, String source, Color sourceColor}), List<int>>{};
    for (final process in processes ?? const <GpuProcess>[]) {
      final job = process.slurmJob;
      final (source, sourceColor) = switch ((job, process.sourceChecked)) {
        (final id?, _) => ('Slurm · 作业 $id', const Color(0xFF20704D)),
        (null, true) => ('未匹配到 Slurm', const Color(0xFF8B540A)),
        (null, false) => ('来源未确认', context.muted),
      };
      final owner = (
        user: process.user,
        source: source,
        sourceColor: sourceColor,
      );
      (owners[owner] ??= []).add(process.pid);
    }
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            '${device.id} · ${device.name}',
            style: const TextStyle(fontWeight: FontWeight.w600),
          ),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(
              details.isEmpty ? '暂未读取到指标' : details.join(' · '),
              maxLines: 1,
              softWrap: false,
              style: TextStyle(fontSize: 12, color: context.muted),
            ),
          ),
          const SizedBox(height: 5),
          if (owners.isEmpty)
            Text(
              processes == null ? '计算进程信息不可用' : '未报告计算进程',
              style: TextStyle(color: context.muted),
            ),
          for (final entry in owners.entries)
            Padding(
              padding: const EdgeInsets.only(top: 3),
              child: Wrap(
                spacing: 6,
                runSpacing: 4,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  StatusLabel(
                    label: entry.key.user ?? '用户未知',
                    color: entry.key.user == null
                        ? context.muted
                        : context.tone(const Color(0xFF285D94)),
                  ),
                  StatusLabel(
                    label: entry.key.source,
                    color: entry.key.sourceColor,
                  ),
                  Text(
                    entry.value.length == 1
                        ? 'PID ${entry.value.single}'
                        : '${entry.value.length} 个进程',
                    style: TextStyle(
                      color: context.muted,
                      fontSize: 10,
                      fontFeatures: [FontFeature.tabularFigures()],
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

String _memory(int used, int total) {
  const gib = 1024 * 1024 * 1024;
  const mib = 1024 * 1024;
  if (total < gib) {
    return '${(used / mib).round()} / ${(total / mib).round()} MiB';
  }
  return '${(used / gib).toStringAsFixed(1)} / ${(total / gib).toStringAsFixed(1)} GiB';
}
