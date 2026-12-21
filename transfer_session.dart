class TransferSession {
  const TransferSession({
    required this.host,
    required this.port,
    required this.token,
    required this.deviceName,
    required this.expiresAt,
  });

  final String host;
  final int port;
  final String token;
  final String deviceName;
  final int expiresAt;

  Map<String, dynamic> toJson() => {
        'v': 1,
        'type': 'GREENLINK',
        'host': host,
        'port': port,
        'token': token,
        'device': deviceName,
        'expires': expiresAt,
      };

  factory TransferSession.fromJson(Map<String, dynamic> json) {
    if (json['type'] != 'GREENLINK' || json['v'] != 1) {
      throw const FormatException('Unsupported GREENLINK QR code');
    }
    final host = json['host'];
    final port = json['port'];
    final token = json['token'];
    final expires = json['expires'];
    if (host is! String || host.isEmpty ||
        port is! int || port < 1 || port > 65535 ||
        token is! String || token.length < 16 || expires is! int) {
      throw const FormatException('Invalid GREENLINK QR code');
    }
    if (DateTime.now().millisecondsSinceEpoch > expires) {
      throw const FormatException('This transfer code has expired');
    }
    return TransferSession(
      host: host,
      port: port,
      token: token,
      deviceName: (json['device'] as String?) ?? 'GREENLINK device',
      expiresAt: expires,
    );
  }
}
