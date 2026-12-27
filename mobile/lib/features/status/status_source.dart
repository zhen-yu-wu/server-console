import '../connections/server_monitor_settings.dart';
import 'gpu_status.dart';
import 'slurm_capacity.dart';

class ServerMetric {
  const ServerMetric(this.option, this.name, this.percent, this.detail);

  final MonitorOption option;
  final String name;
  final int percent;
  final String detail;
}

class ObservedJob {
  const ObservedJob(this.name, this.source, this.state)
    : slurm = null,
      gpuLabels = const [],
      pendingReason = null;

  const ObservedJob.slurm(
    this.name,
    this.state, {
    required String user,
    required String jobId,
    required String elapsed,
    this.gpuLabels = const [],
    this.pendingReason,
  }) : source = '',
       slurm = (user: user, jobId: jobId, elapsed: elapsed);

  final String name;
  final String source;
  final String state;
  final ({String user, String jobId, String elapsed})? slurm;
  final List<String> gpuLabels;
  final String? pendingReason;
}

class WorkloadSection {
  const WorkloadSection(
    this.option, {
    this.jobs = const [],
    this.issue,
    this.limited = false,
    this.slurmCapacity,
  });

  final MonitorOption option;
  String get title => option.label;
  final List<ObservedJob> jobs;
  final String? issue;
  final bool limited;
  final Map<String, SlurmCapacity>? slurmCapacity;
}

class ServerSystemInfo {
  const ServerSystemInfo({
    this.os,
    this.hostname,
    this.kernel,
    this.architecture,
    this.uptime,
    this.load,
  });

  final String? os;
  final String? hostname;
  final String? kernel;
  final String? architecture;
  final Duration? uptime;
  final String? load;
}

class ServerSnapshot {
  const ServerSnapshot({
    required this.name,
    required this.metrics,
    this.system = const ServerSystemInfo(),
    this.gpu,
    this.workloads = const [],
    required this.observedAt,
  });

  final String name;
  final List<ServerMetric> metrics;
  final ServerSystemInfo system;
  final GpuSnapshot? gpu;
  final List<WorkloadSection> workloads;
  final DateTime observedAt;
}
