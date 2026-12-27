import '../../core/storage/record_controller.dart';
import '../../core/storage/record_store.dart';
import 'server_monitor_settings.dart';

class ServerProfile {
  const ServerProfile({
    required this.id,
    required this.name,
    required this.host,
    required this.port,
    required this.username,
    this.monitor = const ServerMonitorSettings(),
  });

  factory ServerProfile.fromJson(RecordJson json) => ServerProfile(
    id: json['id'] as String,
    name: json['name'] as String,
    host: json['host'] as String,
    port: json['port'] as int,
    username: json['username'] as String,
    monitor: ServerMonitorSettings.fromJson(json['monitor']),
  );

  final String id;
  final String name;
  final String host;
  final int port;
  final String username;
  final ServerMonitorSettings monitor;

  ServerProfile withMonitor(ServerMonitorSettings settings) => ServerProfile(
    id: id,
    name: name,
    host: host,
    port: port,
    username: username,
    monitor: settings,
  );

  String get address => host.contains(':') ? '[$host]:$port' : '$host:$port';

  RecordJson toJson() => {
    'id': id,
    'name': name,
    'host': host,
    'port': port,
    'username': username,
    'monitor': monitor.toJson(),
  };
}

RecordController<ServerProfile> createProfiles(RecordStore store) =>
    RecordController(
      store: store,
      collection: 'server_profiles',
      decode: ServerProfile.fromJson,
      encode: (profile) => profile.toJson(),
      idOf: (profile) => profile.id,
    );
