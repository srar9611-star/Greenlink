import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:async/async.dart';
import 'package:crypto/crypto.dart';
import 'package:path_provider/path_provider.dart';

import '../models/transfer_session.dart';

class TransferProgress {
  const TransferProgress({
    required this.fileName,
    required this.fileIndex,
    required this.fileCount,
    required this.bytesTransferred,
    required this.totalBytes,
    required this.bytesPerSecond,
    required this.receiving,
  });

  final String fileName;
  final int fileIndex;
  final int fileCount;
  final int bytesTransferred;
  final int totalBytes;
  final double bytesPerSecond;
  final bool receiving;

  double get fraction => totalBytes == 0
      ? 0
      : (bytesTransferred / totalBytes).clamp(0.0, 1.0);
}

class ReceivedFile {
  const ReceivedFile({required this.name, required this.path, required this.bytes});
  final String name;
  final String path;
  final int bytes;
}

/// Offline LAN transfer service. The QR contains only a short-lived endpoint
/// and random authentication token; file bytes travel directly over TCP.
class TransferService {
  TransferService({this.port = 4040});

  final int port;
  ServerSocket? _server;
  Socket? _activeSocket;
  bool _cancelled = false;

  bool get isListening => _server != null;

  Future<TransferSession> startSender({String deviceName = 'GREENLINK'}) async {
    await stop();
    _cancelled = false;
    final ip = await _findLanAddress();
    if (ip == null) {
      throw const SocketException(
        'No LAN IPv4 address found. Connect both devices to the same Wi-Fi or hotspot.',
      );
    }
    final server = await ServerSocket.bind(InternetAddress.anyIPv4, port,
        shared: false);
    _server = server;
    final token = _randomToken();
    return TransferSession(
      host: ip,
      port: server.port,
      token: token,
      deviceName: deviceName,
      expiresAt: DateTime.now().add(const Duration(minutes: 5)).millisecondsSinceEpoch,
    );
  }

  Future<List<ReceivedFile>> waitAndSend({
    required TransferSession session,
    required List<File> files,
    required void Function(TransferProgress progress) onProgress,
    required Future<bool> Function(String deviceName, List<String> fileNames, int totalBytes) approve,
  }) async {
    final server = _server;
    if (server == null) throw StateError('Start sender before waiting for receiver');
    if (files.isEmpty) throw ArgumentError('No files selected');
    final socket = await server.first.timeout(const Duration(minutes: 5));
    _activeSocket = socket;
    socket.setOption(SocketOption.tcpNoDelay, true);
    final reader = _SocketReader(socket);
    try {
      final auth = jsonDecode(utf8.decode(await reader.readFrame())) as Map<String, dynamic>;
      if (auth['token'] != session.token) {
        socket.destroy();
        throw const FormatException('Receiver authentication failed');
      }
      final receiverName = (auth['device'] as String?) ?? 'Unknown device';
      final names = files.map((f) => f.uri.pathSegments.isEmpty ? 'file' : f.uri.pathSegments.last).toList();
      var total = 0;
      for (final file in files) {
        total += await file.length();
      }
      final accepted = await approve(receiverName, names, total);
      await _writeFrame(socket, utf8.encode(jsonEncode({'accepted': accepted})));
      if (!accepted) return const [];
      final watch = Stopwatch()..start();
      var aggregate = 0;
      final sizes = <int>[];
      final hashes = <String>[];
      for (final file in files) {
        sizes.add(await file.length());
        hashes.add(await sha256.bind(file.openRead()).first.then((digest) => digest.toString()));
      }
      await _writeUint32(socket, files.length);
      // Send every metadata frame first. The receiver can then safely stream
      // each raw file body without confusing file bytes for the next header.
      for (var i = 0; i < files.length; i++) {
        await _writeFrame(socket, utf8.encode(jsonEncode({'name': names[i], 'size': sizes[i], 'sha256': hashes[i]})));
      }
      for (var i = 0; i < files.length; i++) {
        if (_cancelled) throw const _TransferCancelled();
        final name = names[i];
        await for (final chunk in files[i].openRead()) {
          if (_cancelled) throw const _TransferCancelled();
          socket.add(chunk);
          aggregate += chunk.length;
          if (aggregate % (256 * 1024) < chunk.length) {
            await socket.flush();
            onProgress(TransferProgress(
              fileName: name,
              fileIndex: i,
              fileCount: files.length,
              bytesTransferred: aggregate,
              totalBytes: total,
              bytesPerSecond: aggregate / max(watch.elapsedMilliseconds / 1000, 0.001),
              receiving: false,
            ));
          }
        }
        await socket.flush();
        onProgress(TransferProgress(
          fileName: name,
          fileIndex: i,
          fileCount: files.length,
          bytesTransferred: aggregate,
          totalBytes: total,
          bytesPerSecond: aggregate / max(watch.elapsedMilliseconds / 1000, 0.001),
          receiving: false,
        ));
      }
      return const [];
    } finally {
      await reader.close();
      socket.destroy();
      _activeSocket = null;
      await stop();
    }
  }

  Future<List<ReceivedFile>> receive({
    required TransferSession session,
    required String deviceName,
    required Directory destination,
    required void Function(TransferProgress progress) onProgress,
  }) async {
    _cancelled = false;
    final socket = await Socket.connect(session.host, session.port,
        timeout: const Duration(seconds: 15));
    _activeSocket = socket;
    socket.setOption(SocketOption.tcpNoDelay, true);
    final reader = _SocketReader(socket);
    try {
      await _writeFrame(socket, utf8.encode(jsonEncode({
        'token': session.token,
        'device': deviceName,
      })));
      final response = jsonDecode(utf8.decode(await reader.readFrame())) as Map<String, dynamic>;
      if (response['accepted'] != true) throw StateError('Sender declined the transfer');
      final count = await reader.readUint32();
      if (count < 1 || count > 1000) throw const FormatException('Invalid file count');
      final results = <ReceivedFile>[];
      final watch = Stopwatch()..start();
      var aggregate = 0;
      var total = 0;
      final metas = <Map<String, dynamic>>[];
      for (var i = 0; i < count; i++) {
        final meta = jsonDecode(utf8.decode(await reader.readFrame())) as Map<String, dynamic>;
        final size = meta['size'];
        final name = meta['name'];
        if (size is! int || size < 0 || name is! String) {
          throw const FormatException('Invalid file metadata');
        }
        if (meta['sha256'] is! String || (meta['sha256'] as String).length != 64) {
          throw const FormatException('Missing file integrity hash');
        }
        metas.add(meta);
        total += size;
      }
      for (var i = 0; i < metas.length; i++) {
        if (_cancelled) throw const _TransferCancelled();
        final name = _safeFileName(metas[i]['name'] as String);
        final size = metas[i]['size'] as int;
        final output = await _uniqueFile(destination, name);
        final sink = output.openWrite();
        var fileBytes = 0;
        try {
          while (fileBytes < size) {
            if (_cancelled) throw const _TransferCancelled();
            final chunk = await reader.readSome(min(64 * 1024, size - fileBytes));
            if (chunk.isEmpty) throw const SocketException('Connection closed during transfer');
            sink.add(chunk);
            fileBytes += chunk.length;
            aggregate += chunk.length;
            if (aggregate % (256 * 1024) < chunk.length) {
              onProgress(TransferProgress(
                fileName: name,
                fileIndex: i,
                fileCount: count,
                bytesTransferred: aggregate,
                totalBytes: total,
                bytesPerSecond: aggregate / max(watch.elapsedMilliseconds / 1000, 0.001),
                receiving: true,
              ));
            }
          }
        } finally {
          await sink.flush();
          await sink.close();
        }
        if (await output.length() != size) throw FileSystemException('File size verification failed', output.path);
        final actualHash = await sha256.bind(output.openRead()).first;
        if (actualHash.toString() != metas[i]['sha256']) {
          await output.delete();
          throw FileSystemException('SHA-256 integrity verification failed', output.path);
        }
        results.add(ReceivedFile(name: name, path: output.path, bytes: size));
        onProgress(TransferProgress(
          fileName: name,
          fileIndex: i,
          fileCount: count,
          bytesTransferred: aggregate,
          totalBytes: total,
          bytesPerSecond: aggregate / max(watch.elapsedMilliseconds / 1000, 0.001),
          receiving: true,
        ));
      }
      return results;
    } finally {
      await reader.close();
      socket.destroy();
      _activeSocket = null;
    }
  }

  Future<void> cancel() async {
    _cancelled = true;
    _activeSocket?.destroy();
    _activeSocket = null;
    await stop();
  }

  Future<void> stop() async {
    final server = _server;
    _server = null;
    if (server != null) await server.close();
  }

  static Future<Directory> defaultReceiveDirectory() async {
    if (Platform.isWindows) {
      final downloads = await getDownloadsDirectory();
      if (downloads != null) return downloads;
    }
    return getApplicationDocumentsDirectory();
  }

  Future<String?> _findLanAddress() async {
    final interfaces = await NetworkInterface.list(
      includeLoopback: false,
      type: InternetAddressType.IPv4,
    );
    for (final interface in interfaces) {
      for (final address in interface.addresses) {
        final ip = address.address;
        if (!ip.startsWith('169.254.') && !ip.startsWith('127.')) return ip;
      }
    }
    return null;
  }

  String _randomToken() {
    final random = Random.secure();
    return List<int>.generate(24, (_) => random.nextInt(256))
        .map((b) => b.toRadixString(16).padLeft(2, '0')).join();
  }

  static String _safeFileName(String input) {
    final normalized = input.replaceAll('\\', '/').split('/').last;
    final cleaned = normalized.replaceAll(RegExp(r'[<>:"/\\|?*\x00-\x1F]'), '_').trim();
    return cleaned.isEmpty || cleaned == '.' || cleaned == '..' ? 'received_file' : cleaned;
  }

  static Future<File> _uniqueFile(Directory directory, String name) async {
    await directory.create(recursive: true);
    var candidate = File('${directory.path}${Platform.pathSeparator}$name');
    if (!await candidate.exists()) return candidate;
    final dot = name.lastIndexOf('.');
    final base = dot > 0 ? name.substring(0, dot) : name;
    final ext = dot > 0 ? name.substring(dot) : '';
    for (var i = 1; i < 10000; i++) {
      candidate = File('${directory.path}${Platform.pathSeparator}$base ($i)$ext');
      if (!await candidate.exists()) return candidate;
    }
    throw FileSystemException('Could not create a unique file name', name);
  }
}

class _SocketReader {
  _SocketReader(Socket socket) : _queue = StreamQueue<List<int>>(socket);
  final StreamQueue<List<int>> _queue;
  Uint8List _buffer = Uint8List(0);
  bool _closed = false;

  Future<Uint8List> readSome(int maxBytes) async {
    while (_buffer.isEmpty && !_closed) {
      if (await _queue.hasNext) {
        _buffer = Uint8List.fromList(await _queue.next);
      } else {
        _closed = true;
      }
    }
    if (_buffer.isEmpty) return Uint8List(0);
    final take = min(maxBytes, _buffer.length);
    final result = Uint8List.fromList(_buffer.sublist(0, take));
    _buffer = Uint8List.fromList(_buffer.sublist(take));
    return result;
  }

  Future<Uint8List> readExact(int count) async {
    final builder = BytesBuilder(copy: false);
    while (builder.length < count) {
      final chunk = await readSome(count - builder.length);
      if (chunk.isEmpty) throw const SocketException('Unexpected end of stream');
      builder.add(chunk);
    }
    return builder.takeBytes();
  }

  Future<Uint8List> readFrame() async {
    final lengthBytes = await readExact(4);
    final length = ByteData.sublistView(lengthBytes).getUint32(0, Endian.big);
    if (length > 1024 * 1024) throw const FormatException('Frame too large');
    return readExact(length);
  }

  Future<int> readUint32() async =>
      ByteData.sublistView(await readExact(4)).getUint32(0, Endian.big);

  Future<void> close() async => _queue.cancel();
}

Future<void> _writeFrame(Socket socket, List<int> bytes) async {
  await _writeUint32(socket, bytes.length);
  socket.add(bytes);
  await socket.flush();
}

Future<void> _writeUint32(Socket socket, int value) async {
  final data = ByteData(4)..setUint32(0, value, Endian.big);
  socket.add(data.buffer.asUint8List());
  await socket.flush();
}

class _TransferCancelled implements Exception {
  const _TransferCancelled();
}
