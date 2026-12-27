import 'dart:async';
import 'dart:convert';

import '../../core/storage/record_store.dart';
import '../connections/server_monitor_settings.dart';
import '../connections/server_profile.dart';
import '../connections/ssh_client_service.dart';
import '../connections/ssh_credentials.dart';
import 'gpu_source.dart';
import 'gpu_status.dart';
import 'status_source.dart';
import 'workload_sources.dart';

abstract interface class ServerStatusReader {
  Future<ServerSnapshot> read(
    ServerProfile profile,
    SshCredentials credentials,
    VerifySshHost verifyHost,
  );
}

class StatusReadException implements Exception {
  const StatusReadException(
    this.message, {
    this.authenticationRejected = false,
  });

  final String message;
  final bool authenticationRejected;
}

class LinuxSshStatusReader implements ServerStatusReader {
  const LinuxSshStatusReader(this.store);

  final RecordStore store;

  @override
  Future<ServerSnapshot> read(
    ServerProfile profile,
    SshCredentials credentials,
    VerifySshHost verifyHost,
  ) async {
    try {
      return await SshClientService(store)
          .withClient(profile, credentials, (client) async {
            final output = await client
                .runWithResult(_readMetrics)
                .timeout(const Duration(seconds: 12));
            if (output.exitCode != 0 || output.exitSignal != null) {
              throw const StatusReadException('SSH 登录成功，但服务器未能返回 Linux 指标。');
            }
            final metrics = parseLinuxSnapshot(
              profile.name,
              utf8.decode(output.stdout),
            );
            final (workloads, gpu) = await (
              readWorkloads(profile.monitor, client.runWithResult),
              profile.monitor.shows(MonitorOption.gpu)
                  ? readGpus(client.runWithResult)
                  : Future<GpuSnapshot?>.value(),
            ).wait;
            return ServerSnapshot(
              name: metrics.name,
              metrics: metrics.metrics,
              system: metrics.system,
              observedAt: metrics.observedAt,
              workloads: workloads,
              gpu: gpu,
            );
          }, verifyHost: verifyHost);
    } on SshConnectionException catch (error) {
      throw StatusReadException(
        error.message,
        authenticationRejected: error.authenticationRejected,
      );
    }
  }
}

const _readMetrics = r'''
set -e
export LC_ALL=C
awk '/^cpu / { print; exit }' /proc/stat
sleep 1
awk '/^cpu / { print; exit }' /proc/stat
cat /proc/meminfo
df -Pk -l -x tmpfs -x devtmpfs -x ramfs -x squashfs -x efivarfs -x overlay || df -Pk /
printf '@HOST\t'; uname -n || printf '\n'
printf '@KERNEL\t'; uname -r || printf '\n'
printf '@ARCH\t'; uname -m || printf '\n'
if [ -r /etc/os-release ]; then
  awk '/^(PRETTY_NAME|NAME|VERSION)=/ {printf "@OS_%s\n", $0}' /etc/os-release || :
elif [ -r /usr/lib/os-release ]; then
  awk '/^(PRETTY_NAME|NAME|VERSION)=/ {printf "@OS_%s\n", $0}' /usr/lib/os-release || :
fi
if [ -r /proc/uptime ]; then
  awk 'NR==1 {printf "@UPTIME\t%s\n", $1}' /proc/uptime || :
fi
if [ -r /proc/loadavg ]; then
  awk 'NR==1 {printf "@LOAD\t%s / %s / %s\n", $1, $2, $3}' /proc/loadavg || :
fi
''';

ServerSnapshot parseLinuxSnapshot(String name, String output) {
  final samples = <List<int>>[];
  final memory = <String, int>{};
  final info = <String, String>{};
  final disks = <String, ({int total, int used})>{};
  for (final line in const LineSplitter().convert(output)) {
    if (line.startsWith('@')) {
      final boundary = line.indexOf(line.startsWith('@OS_') ? '=' : '\t');
      if (boundary > 0) {
        final key = line.substring(1, boundary);
        final value = line.substring(boundary + 1).trim();
        if (value.isNotEmpty) info[key] = value;
      }
      continue;
    }
    final fields = line.trim().split(RegExp(r'\s+'));
    if (fields.length >= 9 && fields.first == 'cpu') {
      final counters = fields.skip(1).take(8).map(int.tryParse).toList();
      if (!counters.contains(null)) samples.add(counters.cast<int>());
    } else if (fields.length > 1 && fields.first.endsWith(':')) {
      final value = int.tryParse(fields[1]);
      if (value != null) memory[fields.first] = value;
    } else {
      final match = RegExp(r'^(\S+)\s+(\d+)\s+(\d+)\s+-?\d+\s+\d+%\s+(.+)$')
          .firstMatch(line.trim());
      if (match == null) continue;
      final device = match[1]!;
      if (device.startsWith('/dev/loop')) continue;
      final total = int.parse(match[2]!);
      final used = int.parse(match[3]!);
      if (total > 0 && used >= 0 && used <= total) {
        disks.putIfAbsent(device, () => (total: total, used: used));
      }
    }
  }

  final metrics = <ServerMetric>[];
  if (samples.length == 2) {
    final first = samples.first;
    final second = samples.last;
    final elapsed =
        second.reduce((a, b) => a + b) - first.reduce((a, b) => a + b);
    final idle = second[3] + second[4] - first[3] - first[4];
    if (elapsed > 0 && idle >= 0 && idle <= elapsed) {
      metrics.add(
        ServerMetric(
          MonitorOption.cpu,
          'CPU',
          ((elapsed - idle) * 100 / elapsed).round(),
          '采样 1 秒',
        ),
      );
    }
  }
  final totalMemory = memory['MemTotal:'];
  final availableMemory = memory['MemAvailable:'];
  if (totalMemory != null &&
      totalMemory > 0 &&
      availableMemory != null &&
      availableMemory >= 0 &&
      availableMemory <= totalMemory) {
    final used = totalMemory - availableMemory;
    metrics.add(
      ServerMetric(
        MonitorOption.memory,
        '内存',
        (used * 100 / totalMemory).round(),
        '${_gib(used)} / ${_gib(totalMemory)} GiB',
      ),
    );
  }
  if (disks.isNotEmpty) {
    final total = disks.values.fold(0, (sum, disk) => sum + disk.total);
    final used = disks.values.fold(0, (sum, disk) => sum + disk.used);
    metrics.add(
      ServerMetric(
        MonitorOption.disk,
        '磁盘',
        (used * 100 / total).round(),
        '已用 ${_gb(used)} GB\n总计 ${_gb(total)} GB',
      ),
    );
  }
  if (metrics.isEmpty) {
    throw const StatusReadException('服务器返回的数据未包含可用的 Linux 指标。');
  }
  return ServerSnapshot(
    name: name,
    metrics: metrics,
    system: _parseSystem(info),
    observedAt: DateTime.now(),
  );
}

ServerSystemInfo _parseSystem(Map<String, String> values) {
  final distro = _unquote(values['OS_NAME']);
  final version = _unquote(values['OS_VERSION']);
  final pretty = _unquote(values['OS_PRETTY_NAME']);
  final seconds = double.tryParse(values['UPTIME'] ?? '');
  return ServerSystemInfo(
    os:
        pretty ??
        (distro == null || version == null ? distro : '$distro $version'),
    hostname: values['HOST'],
    kernel: values['KERNEL'],
    architecture: values['ARCH'],
    uptime: seconds != null && seconds.isFinite && seconds >= 0
        ? Duration(seconds: seconds.truncate())
        : null,
    load: values['LOAD'],
  );
}

String? _unquote(String? value) {
  if (value == null || value.length < 2) return value;
  if ((value.startsWith('"') && value.endsWith('"')) ||
      (value.startsWith("'") && value.endsWith("'"))) {
    return value.substring(1, value.length - 1).replaceAll(r'\"', '"');
  }
  return value;
}

String _gib(int kib) => (kib / (1024 * 1024)).toStringAsFixed(1);

String _gb(int kib) => (kib * 1024 / 1000000000).toStringAsFixed(1);
