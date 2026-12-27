import 'dart:async';
import 'dart:convert';

import 'package:dartssh2/dartssh2.dart';

import 'gpu_status.dart';

Future<Map<String, List<GpuProcess>>> readGpuProcesses(
  Future<SSHRunResult> Function(String) run,
  List<GpuDevice> devices,
) async {
  final results = await Future.wait([
    if (devices.any((device) => device.id.startsWith('GPU ')))
      _readNvidiaProcesses(run),
    if (devices.any((device) => device.id.startsWith('card')))
      _readAmdProcesses(run),
  ]);
  final byDevice = {for (final result in results) ...result};
  final pids = byDevice.values.expand((ids) => ids).toSet();
  final processes = pids.isEmpty
      ? <int, GpuProcess>{}
      : await _readOwners(run, pids);
  return {
    for (final entry in byDevice.entries)
      entry.key: [
        for (final pid in entry.value) processes[pid] ?? GpuProcess(pid: pid),
      ],
  };
}

Future<String?> _query(
  Future<SSHRunResult> Function(String) run,
  String command,
) async {
  try {
    final result = await run(command).timeout(const Duration(seconds: 5));
    if (result.exitCode == 0 && result.exitSignal == null) {
      return utf8.decode(result.stdout, allowMalformed: true);
    }
  } on TimeoutException {
    return null;
  } on Exception {
    return null;
  }
  return null;
}

Future<Map<String, Set<int>>> _readNvidiaProcesses(
  Future<SSHRunResult> Function(String) run,
) async {
  final output = await _query(run, r'''
export LC_ALL=C
nvidia-smi --query-gpu=index,uuid --format=csv,noheader,nounits || exit $?
printf '\n@processes\n'
nvidia-smi --query-compute-apps=gpu_uuid,pid --format=csv,noheader,nounits
''');
  if (output == null) return {};
  final parts = output.split('\n@processes\n');
  if (parts.length != 2) return {};
  final index = <String, String>{};
  final byDevice = <String, Set<int>>{};
  for (final line in const LineSplitter().convert(parts.first)) {
    final fields = line.split(',').map((field) => field.trim()).toList();
    if (fields.length != 2 || int.tryParse(fields.first) == null) continue;
    final id = 'GPU ${fields.first}';
    index[fields.last] = id;
    byDevice[id] = {};
  }
  var unmatched = false;
  for (final line in const LineSplitter().convert(parts.last)) {
    if (line.trim().isEmpty) continue;
    final fields = line.split(',').map((field) => field.trim()).toList();
    final id = index[fields.first];
    final pid = fields.length == 2 ? int.tryParse(fields.last) : null;
    if (id == null || pid == null || pid <= 0) {
      unmatched = true;
    } else {
      byDevice[id]!.add(pid);
    }
  }
  if (unmatched) byDevice.removeWhere((_, pids) => pids.isEmpty);
  return byDevice;
}

Future<Map<String, Set<int>>> _readAmdProcesses(
  Future<SSHRunResult> Function(String) run,
) async {
  final output = await _query(run, r'''
export LC_ALL=C
command -v amd-smi >/dev/null 2>&1 || exit 127
for card in /sys/class/drm/card[0-9]*; do
  case "${card##*/}" in *-*) continue ;; esac
  case "$(readlink "$card/device/driver" 2>/dev/null)" in
    */amdgpu) ;;
    *) continue ;;
  esac
  pci=$(readlink -f "$card/device") || continue
  if processes=$(amd-smi process --gpu "${pci##*/}" --csv 2>/dev/null); then
    printf '@gpu %s\n%s\n' "${card##*/}" "$processes"
  fi
done
''');
  if (output == null) return {};
  final byDevice = <String, Set<int>>{};
  String? id;
  var pidColumn = -1;
  for (final line in const LineSplitter().convert(output)) {
    if (line.startsWith('@gpu ')) {
      id = line.substring(5).trim();
      pidColumn = -1;
      continue;
    }
    if (id == null || line.trim().isEmpty) continue;
    final fields = line
        .split(',')
        .map((field) => field.trim().replaceAll('"', ''))
        .toList();
    if (pidColumn < 0) {
      pidColumn = fields.indexWhere((field) => field.toLowerCase() == 'pid');
      if (pidColumn >= 0 ||
          line.toLowerCase().contains('no running processes')) {
        byDevice.putIfAbsent(id, () => {});
      }
      continue;
    }
    if (fields.length <= pidColumn) continue;
    final pid = int.tryParse(fields[pidColumn]);
    if (pid != null && pid > 0) byDevice[id]!.add(pid);
  }
  return byDevice;
}

Future<Map<int, GpuProcess>> _readOwners(
  Future<SSHRunResult> Function(String) run,
  Set<int> pids,
) async {
  // Only positive integers from the GPU tools are interpolated into the script.
  final command =
      'pids="${pids.join(' ')}"\n'
      r'''
export LC_ALL=C
ps -p "$(printf '%s' "$pids" | tr ' ' ',')" -o pid=,euser:64= 2>/dev/null |
  awk 'NF >= 2 { print "@user", $1, $2 }'
for pid in $pids; do
  if cgroups=$(cat "/proc/$pid/cgroup" 2>/dev/null); then
    printf '%s\n' "$cgroups" | awk -v pid="$pid" 'NF { print "@cg", pid, $0 }'
  fi
done
if command -v scontrol >/dev/null 2>&1; then
  timeout 2s scontrol listpids 2>/dev/null |
    awk '$1 ~ /^[0-9]+$/ && $2 ~ /^[0-9]+$/ { print "@job", $1, $2 }'
fi
''';
  final output = await _query(run, command);
  if (output == null) return {};
  final users = <int, String>{};
  final jobs = <int, String>{};
  final checked = <int>{};
  final slurmWithoutId = <int>{};
  final slurmPath = RegExp(r'/(?:[^/]*slurmstepd\.scope|slurm)(?:/|$)');
  final jobPath = RegExp(r'/job_(\d+)(?:/|\.|$)');
  for (final line in const LineSplitter().convert(output)) {
    final record = RegExp(r'^@(user|cg|job) (\d+) (.+)$').firstMatch(line);
    if (record == null) continue;
    final pid = int.parse(record[2]!);
    if (!pids.contains(pid)) continue;
    final value = record[3]!.trim();
    switch (record[1]) {
      case 'user':
        users[pid] = value;
      case 'job':
        jobs[pid] = value;
      case 'cg':
        if (slurmPath.hasMatch(value)) {
          slurmWithoutId.add(pid);
          final job = jobPath.firstMatch(value)?[1];
          if (job != null) jobs[pid] = job;
        } else if (!value.endsWith(':/')) {
          checked.add(pid);
        }
    }
  }
  return {
    for (final pid in pids)
      pid: GpuProcess(
        pid: pid,
        user: users[pid],
        slurmJob: jobs[pid],
        sourceChecked: checked.contains(pid) && !slurmWithoutId.contains(pid),
      ),
  };
}
