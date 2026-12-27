import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import 'server_profile.dart';

abstract interface class RememberedPasswords {
  Future<String?> read(ServerProfile profile);
  Future<void> save(ServerProfile profile, String password);
  Future<void> forget(ServerProfile profile);
}

class SecureRememberedPasswords implements RememberedPasswords {
  const SecureRememberedPasswords();

  static const _storage = FlutterSecureStorage(
    aOptions: AndroidOptions(storageNamespace: 'server_ssh_passwords'),
  );

  String _key(ServerProfile profile) => 'ssh-password/${profile.id}';

  @override
  Future<String?> read(ServerProfile profile) async {
    final value = await _storage.read(key: _key(profile));
    if (value == null) return null;
    return switch (jsonDecode(value)) {
      {
        'address': String address,
        'username': String username,
        'password': String password,
      }
          when address == profile.address.toLowerCase() &&
              username == profile.username &&
              password.isNotEmpty =>
        password,
      _ => null,
    };
  }

  @override
  Future<void> save(ServerProfile profile, String password) => _storage.write(
    key: _key(profile),
    value: jsonEncode({
      'address': profile.address.toLowerCase(),
      'username': profile.username,
      'password': password,
    }),
  );

  @override
  Future<void> forget(ServerProfile profile) =>
      _storage.delete(key: _key(profile));
}
