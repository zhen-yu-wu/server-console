class SshCredentials {
  const SshCredentials.password(String this.password)
    : privateKey = null,
      passphrase = null;

  const SshCredentials.key(String this.privateKey, this.passphrase)
    : password = null;

  final String? password;
  final String? privateKey;
  final String? passphrase;
}

typedef VerifySshHost = Future<bool> Function(String type, String fingerprint);
