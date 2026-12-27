import 'dart:async';
import 'dart:convert';

import 'package:dartssh2/dartssh2.dart';

import '../connections/server_monitor_settings.dart';
import 'slurm_capacity.dart';
import 'slurm_gpu_details.dart';
import 'status_source.dart';

typedef WorkloadCommand = Future<SSHRunResult> Function(String command);

Future<List<WorkloadSection>> readWorkloads(
  ServerMonitorSettings settings,
  WorkloadCommand run,
) => Future.wait([
  for (final source in _sources)
    if (settings.shows(source.option)) source.read(run),
]);

class _WorkloadSource {
  const _WorkloadSource(this.option, this.command, this.parse);

  final MonitorOption option;
  final String command;
  final ObservedJob? Function(String line) parse;

  Future<WorkloadSection> read(WorkloadCommand run) async {
    try {
      final result = await run(command)
          .timeout(Duration(seconds: option == MonitorOption.slurm ? 12 : 8));
      if (result.exitCode == 127) {
        return WorkloadSection(option, issue: '服务器上找不到对应命令。');
      }
      if (result.exitCode != 0 || result.exitSignal != null) {
        return WorkloadSection(option, issue: '读取失败，请检查 SSH 账号权限和服务状态。');
      }
      const visibleLimit = 40;
      final output = utf8.decode(result.stdout, allowMalformed: true);
      if (option == MonitorOption.slurm) {
        final sections = output.split('\n$_slurmCapacityMarker\n');
        final jobsOutput = sections.first;
        final boundary = jobsOutput.indexOf('\n$_slurmDetailsMarker\n');
        final queue = boundary < 0
            ? jobsOutput
            : jobsOutput.substring(0, boundary);
        final details = boundary < 0
            ? const <String, SlurmGpuDetails>{}
            : parseSlurmGpuDetails(
                jobsOutput.substring(boundary + _slurmDetailsMarker.length + 2),
              );
        return WorkloadSection(
          option,
          slurmCapacity: sections.length == 2
              ? parseSlurmCapacity(sections.last)
              : null,
          jobs: const LineSplitter()
              .convert(queue)
              .map((line) => _slurm(line, details))
              .whereType<ObservedJob>()
              .toList(growable: false),
        );
      }
      final parsed = const LineSplitter()
          .convert(output)
          .map(parse)
          .whereType<ObservedJob>();
      final jobs = parsed.take(visibleLimit + 1).toList(growable: false);
      return WorkloadSection(
        option,
        jobs: jobs.take(visibleLimit).toList(growable: false),
        limited: jobs.length > visibleLimit,
      );
    } on TimeoutException {
      return WorkloadSection(option, issue: '读取超时。');
    } on SSHError {
      return WorkloadSection(option, issue: 'SSH 会话中断，请刷新重试。');
    } on Exception {
      return WorkloadSection(option, issue: '暂时无法读取，请刷新重试。');
    }
  }
}

const _slurmDetailsMarker = '@SLURM_GPU_DETAILS';
const _slurmCapacityMarker = '@SLURM_CAPACITY';

const _sources = [
  _WorkloadSource(
    MonitorOption.slurm,
    r'''unset SQUEUE_USERS SQUEUE_ACCOUNT SQUEUE_PARTITION SQUEUE_QOS SQUEUE_NAMES SQUEUE_LICENSES SLURM_CLUSTERS
export LC_ALL=C
squeue --all --local --noheader --states=all --format='%i|%T|%M|%u|%j' || exit $?
'''
    '''
printf '\\n$_slurmDetailsMarker\\n'
timeout 3s scontrol --all --details show jobs 2>/dev/null || :
printf '\\n$_slurmCapacityMarker\\n'
'''
    r'''
if nodes=$(timeout 3s scontrol --all --details --oneliner show nodes 2>/dev/null); then
  printf '%s\n' "$nodes"
fi
''',
    _slurm,
  ),
  _WorkloadSource(
    MonitorOption.docker,
    r"LC_ALL=C docker ps --format '{{.Names}}|{{.Status}}'",
    _docker,
  ),
  _WorkloadSource(
    MonitorOption.systemd,
    'LC_ALL=C systemctl list-units --type=service --state=failed --no-legend --no-pager --plain',
    _systemd,
  ),
];

ObservedJob? _slurm(
  String line, [
  Map<String, SlurmGpuDetails> details = const {},
]) {
  final fields = line.split('|');
  if (fields.length < 5 || fields.first.trim().isEmpty) return null;
  final id = fields.first.trim();
  final state = fields[1].trim();
  final name = fields.skip(4).join('|').trim();
  return ObservedJob.slurm(
    name.isEmpty ? id : name,
    switch (state) {
      'PENDING' => '排队中',
      'RUNNING' => '运行中',
      'COMPLETING' => '收尾中',
      'CONFIGURING' => '准备中',
      final state => state,
    },
    user: fields[3].trim(),
    jobId: id,
    elapsed: fields[2].trim(),
    gpuLabels: details[id]?.labels(state) ?? const [],
    pendingReason: state == 'PENDING' ? details[id]?.pendingReason : null,
  );
}

ObservedJob? _docker(String line) {
  final fields = line.split('|');
  if (fields.length != 2 || fields.first.trim().isEmpty) return null;
  return ObservedJob(fields.first.trim(), 'Docker', fields.last.trim());
}

ObservedJob? _systemd(String line) {
  final fields = line.trim().split(RegExp(r'\s+'));
  if (fields.length < 4 || !fields.first.endsWith('.service')) return null;
  return ObservedJob(fields.first, fields.skip(4).join(' '), '失败');
}
