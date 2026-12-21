import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../models/transfer_session.dart';
import '../services/transfer_service.dart';
import '../widgets/glass_card.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key, required this.english, required this.onToggleLanguage});
  final bool english;
  final VoidCallback onToggleLanguage;

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> with TickerProviderStateMixin {
  final _service = TransferService();
  final _manualController = TextEditingController();
  final _scannerController = MobileScannerController();
  List<File> _selectedFiles = [];
  TransferSession? _session;
  TransferProgress? _progress;
  String _status = '';
  String? _error;
  bool _busy = false;
  bool _showScanner = false;
  bool _sending = false;
  bool _receiving = false;
  String? _savedPath;

  bool get en => widget.english;
  String tr(String fa, String english) => en ? english : fa;
  Color get _blue => const Color(0xFF4AA3FF);
  Color get _green => const Color(0xFF27E58D);

  @override
  void dispose() {
    unawaited(_service.cancel());
    _manualController.dispose();
    _scannerController.dispose();
    super.dispose();
  }

  Future<void> _pickFiles() async {
    try {
      final result = await FilePicker.platform.pickFiles(allowMultiple: true, withData: false);
      if (result == null) return;
      final files = result.files.where((f) => f.path != null).map((f) => File(f.path!)).toList();
      setState(() { _selectedFiles = files; _error = null; });
    } catch (e) { _showError(e); }
  }

  Future<void> _pickFolder() async {
    try {
      final path = await FilePicker.platform.getDirectoryPath();
      if (path == null) return;
      final directory = Directory(path);
      final files = await directory.list(recursive: true, followLinks: false)
          .where((entity) => entity is File)
          .cast<File>()
          .toList();
      if (!mounted) return;
      setState(() { _selectedFiles = files; _error = null; });
    } catch (e) { _showError(e); }
  }

  Future<void> _startSend() async {
    if (_selectedFiles.isEmpty) { _showError(StateError(tr('ابتدا فایل انتخاب کن', 'Choose files first'))); return; }
    setState(() { _busy = true; _error = null; _status = tr('در حال آماده‌سازی اتصال...', 'Preparing connection...'); });
    try {
      final session = await _service.startSender();
      if (!mounted) return;
      setState(() { _session = session; _busy = false; _sending = true; _status = tr('منتظر اسکن گیرنده هستیم', 'Waiting for receiver to scan'); });
      unawaited(_service.waitAndSend(
        session: session,
        files: _selectedFiles,
        onProgress: (p) { if (mounted) setState(() { _progress = p; _status = tr('در حال ارسال فایل...', 'Sending files...'); }); },
        approve: (device, names, bytes) async {
          if (!mounted) return false;
          return await showDialog<bool>(context: context, barrierDismissible: false, builder: (context) => AlertDialog(
            title: Text(tr('درخواست دریافت فایل', 'Incoming transfer')),
            content: Text('${tr('دستگاه', 'Device')}: $device\n${tr('فایل‌ها', 'Files')}: ${names.join(', ')}\n${tr('حجم', 'Size')}: ${_formatBytes(bytes)}'),
            actions: [
              TextButton(onPressed: () => Navigator.pop(context, false), child: Text(tr('رد کردن', 'Decline'))),
              FilledButton(onPressed: () => Navigator.pop(context, true), child: Text(tr('تأیید دریافت', 'Accept'))),
            ],
          )) ?? false;
        },
      )).then((_) { if (mounted) setState(() { _sending = false; _status = tr('انتقال پایان یافت', 'Transfer finished'); }); })
        .catchError((Object e) { if (mounted) { setState(() { _sending = false; }); _showError(e); } });
    } catch (e) { _showError(e); setState(() => _busy = false); }
  }

  Future<void> _handleQr(String raw) async {
    if (_busy || _receiving) return;
    try {
      final wasScanning = _showScanner;
      final decoded = jsonDecode(raw) as Map<String, dynamic>;
      final session = TransferSession.fromJson(decoded);
      setState(() { _busy = true; _showScanner = false; _error = null; _status = tr('در حال اتصال...', 'Connecting...'); });
      if (wasScanning && !Platform.isWindows) await _scannerController.stop();
      final destination = await TransferService.defaultReceiveDirectory();
      final received = await _service.receive(
        session: session,
        deviceName: Platform.localHostname,
        destination: destination,
        onProgress: (p) { if (mounted) setState(() { _progress = p; _status = tr('در حال دریافت...', 'Receiving...'); }); },
      );
      if (!mounted) return;
      setState(() { _busy = false; _receiving = false; _status = tr('دریافت با موفقیت انجام شد', 'Files received successfully'); _savedPath = destination.path; });
      await showDialog<void>(context: context, builder: (context) => AlertDialog(
        title: Text(tr('انتقال موفق', 'Transfer complete')),
        content: Text('${received.length} ${tr('فایل ذخیره شد در:', 'file(s) saved to:')}\n${destination.path}'),
        actions: [TextButton(onPressed: () => Navigator.pop(context), child: const Text('OK'))],
      ));
    } catch (e) {
      if (mounted) { setState(() { _busy = false; _receiving = false; }); _showError(e); }
    }
  }

  Future<void> _openScanner() async {
    if (Platform.isWindows) {
      _showError(StateError(tr('اسکن دوربین در نسخه ویندوز هنوز فعال نیست؛ متن QR را در کادر وارد کن.', 'Camera scanning is not enabled on Windows yet; paste the QR payload in the field.')));
      return;
    }
    setState(() { _showScanner = true; _receiving = true; _error = null; });
    await _scannerController.start();
  }

  void _showError(Object error) {
    setState(() { _error = error.toString().replaceFirst('Exception: ', ''); _status = tr('عملیات ناموفق بود', 'Operation failed'); });
  }

  String _formatBytes(int bytes) {
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
    if (bytes < 1024 * 1024 * 1024) return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
    return '${(bytes / (1024 * 1024 * 1024)).toStringAsFixed(2)} GB';
  }

  String _formatSpeed(double speed) => '${_formatBytes(speed.round())}/s';

  @override
  Widget build(BuildContext context) {
    final wide = MediaQuery.sizeOf(context).width > 760;
    return Directionality(
      textDirection: en ? TextDirection.ltr : TextDirection.rtl,
      child: Scaffold(
        body: Stack(children: [
          const _AmbientBackground(),
          SafeArea(child: Center(child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 1050),
            child: SingleChildScrollView(padding: const EdgeInsets.all(22), child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _header(),
                const SizedBox(height: 28),
                Text(tr('انتقال فایل، بدون مرز و بدون اینترنت', 'Move files. No internet. No limits.'),
                    textAlign: TextAlign.center, style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w800)),
                const SizedBox(height: 9),
                Text(tr('اتصال مستقیم دستگاه‌ها با Wi-Fi و QR امن', 'Connect devices directly with Wi-Fi and secure QR'),
                    textAlign: TextAlign.center, style: TextStyle(color: Colors.white.withValues(alpha: .58))),
                const SizedBox(height: 28),
                if (wide) Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Expanded(child: _sendCard()), const SizedBox(width: 18), Expanded(child: _receiveCard()),
                ]) else Column(children: [_sendCard(), const SizedBox(height: 16), _receiveCard()]),
                if (_showScanner) ...[const SizedBox(height: 18), _scannerCard()],
                if (_progress != null) ...[const SizedBox(height: 18), _progressCard()],
                if (_error != null) ...[const SizedBox(height: 18), _errorCard()],
                if (_savedPath != null) ...[const SizedBox(height: 12), Text('${tr('محل ذخیره:', 'Saved to:')} $_savedPath', textAlign: TextAlign.center, style: const TextStyle(color: Colors.white54, fontSize: 12))],
                const SizedBox(height: 24),
                Text('GREENLINK  •  OFFLINE P2P  •  v1.0.0', textAlign: TextAlign.center,
                    style: TextStyle(color: Colors.white.withValues(alpha: .28), letterSpacing: 1.4, fontSize: 10)),
              ],
            )),
          ))),
        ]),
      ),
    );
  }

  Widget _header() => Row(children: [
    Container(width: 52, height: 52, decoration: BoxDecoration(
      borderRadius: BorderRadius.circular(16),
      boxShadow: [BoxShadow(color: _blue.withValues(alpha: .28), blurRadius: 20)],
    ), clipBehavior: Clip.antiAlias,
      child: Image.asset('assets/images/greenlink_logo.png', fit: BoxFit.cover)),
    const SizedBox(width: 12),
    const Text('GREENLINK', style: TextStyle(fontSize: 20, fontWeight: FontWeight.w900, letterSpacing: 2)),
    const Spacer(),
    IconButton(onPressed: widget.onToggleLanguage, tooltip: 'Language', icon: const Icon(Icons.language_rounded)),
    Text(en ? 'EN' : 'فا', style: const TextStyle(fontWeight: FontWeight.bold)),
  ]);

  Widget _sendCard() => GlassCard(accent: _blue, child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
    Row(children: [Icon(Icons.upload_rounded, color: _blue, size: 27), const SizedBox(width: 9),
      Text(tr('ارسال فایل', 'Send files'), style: const TextStyle(fontSize: 19, fontWeight: FontWeight.bold)), const Spacer(), _tag('SEND', _blue)]),
    const SizedBox(height: 14),
    Text(tr('فایل‌ها را انتخاب کن و QR اتصال را بساز.', 'Choose files and generate a connection QR.'), style: const TextStyle(color: Colors.white60)),
    const SizedBox(height: 16),
    Wrap(spacing: 8, runSpacing: 8, children: [
      OutlinedButton.icon(onPressed: _busy ? null : _pickFiles, icon: const Icon(Icons.add_to_drive_rounded), label: Text(tr('انتخاب فایل‌ها', 'Choose files'))),
      OutlinedButton.icon(onPressed: _busy ? null : _pickFolder, icon: const Icon(Icons.folder_open_rounded), label: Text(tr('انتخاب پوشه', 'Choose folder'))),
    ]),
    if (_selectedFiles.isNotEmpty) ...[
      const SizedBox(height: 9),
      Text('${_selectedFiles.length} ${tr('فایل انتخاب شده', 'file(s) selected')} • ${_formatBytes(_selectedFiles.fold<int>(0, (a, f) => a + (f.statSync().size)))}', style: const TextStyle(color: Colors.white70, fontSize: 12)),
    ],
    const SizedBox(height: 12),
    FilledButton.icon(style: FilledButton.styleFrom(backgroundColor: _blue, foregroundColor: const Color(0xFF071321)),
      onPressed: _busy || _sending ? null : _startSend,
      icon: const Icon(Icons.qr_code_2_rounded), label: Text(tr('ساخت QR و انتظار برای اتصال', 'Generate QR & wait'))),
    if (_session != null && _sending) ...[
      const SizedBox(height: 18),
      Center(child: Container(padding: const EdgeInsets.all(12), decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(18)),
        child: QrImageView(data: jsonEncode(_session!.toJson()), size: 190, backgroundColor: Colors.white))),
      const SizedBox(height: 10),
      SelectableText('${_session!.host}:${_session!.port}', textAlign: TextAlign.center, style: const TextStyle(color: Colors.white70)),
      TextButton.icon(onPressed: () => Clipboard.setData(ClipboardData(text: jsonEncode(_session!.toJson()))), icon: const Icon(Icons.copy), label: Text(tr('کپی کد اتصال برای ویندوز', 'Copy code for Windows'))),
      Text(tr('این QR تا ۵ دقیقه معتبر است. هر دو دستگاه باید روی یک شبکه Wi-Fi باشند.', 'QR expires in 5 minutes. Both devices must be on the same Wi-Fi network.'), textAlign: TextAlign.center, style: const TextStyle(color: Colors.white54, fontSize: 11)),
      TextButton.icon(onPressed: () async { await _service.cancel(); if (mounted) setState(() { _sending = false; _session = null; _status = tr('انتقال لغو شد', 'Transfer cancelled'); }); }, icon: const Icon(Icons.stop_circle_outlined), label: Text(tr('لغو جلسه انتقال', 'Cancel transfer session'))),
    ],
  ]));

  Widget _receiveCard() => GlassCard(accent: _green, child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
    Row(children: [Icon(Icons.download_rounded, color: _green, size: 27), const SizedBox(width: 9),
      Text(tr('دریافت فایل', 'Receive files'), style: const TextStyle(fontSize: 19, fontWeight: FontWeight.bold)), const Spacer(), _tag('RECEIVE', _green)]),
    const SizedBox(height: 14),
    Text(tr('QR فرستنده را اسکن کن تا فایل‌ها مستقیم دریافت شوند.', 'Scan the sender QR to receive files directly.'), style: const TextStyle(color: Colors.white60)),
    const SizedBox(height: 16),
    FilledButton.icon(style: FilledButton.styleFrom(backgroundColor: _green, foregroundColor: const Color(0xFF06140D)),
      onPressed: _busy ? null : _openScanner, icon: const Icon(Icons.qr_code_scanner_rounded), label: Text(tr('اسکن QR', 'Scan QR'))),
    const SizedBox(height: 10),
    Text(tr('برای ویندوز یا وارد کردن دستی کد:', 'For Windows or manual code entry:'), style: const TextStyle(color: Colors.white54, fontSize: 12)),
    TextField(controller: _manualController, minLines: 1, maxLines: 3,
      decoration: InputDecoration(hintText: tr('متن کد QR را اینجا جای‌گذاری کن', 'Paste QR text here'), filled: true, fillColor: Colors.black26, border: OutlineInputBorder(borderRadius: BorderRadius.circular(13), borderSide: BorderSide.none))),
    const SizedBox(height: 8),
    OutlinedButton.icon(onPressed: _busy ? null : () => _handleQr(_manualController.text.trim()), icon: const Icon(Icons.link_rounded), label: Text(tr('اتصال با کد', 'Connect with code'))),
    const SizedBox(height: 5),
    Text(tr('در اندروید فایل‌ها در پوشه اسناد برنامه ذخیره می‌شوند؛ در ویندوز در Downloads.', 'Android saves in app documents; Windows saves in Downloads.'), style: const TextStyle(color: Colors.white38, fontSize: 11)),
  ]));

  Widget _scannerCard() => GlassCard(accent: _green, child: Column(children: [
    Row(children: [Text(tr('اسکن کد فرستنده', 'Scan sender QR'), style: const TextStyle(fontWeight: FontWeight.bold)), const Spacer(), IconButton(onPressed: () async { await _scannerController.stop(); setState(() { _showScanner = false; _receiving = false; }); }, icon: const Icon(Icons.close))]),
    ClipRRect(borderRadius: BorderRadius.circular(18), child: SizedBox(height: 290, child: MobileScanner(controller: _scannerController, onDetect: (capture) {
      final value = capture.barcodes.isEmpty ? null : capture.barcodes.first.rawValue;
      if (value != null) _handleQr(value);
    }))),
  ]));

  Widget _progressCard() => GlassCard(accent: _progress!.receiving ? _green : _blue, child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
    Row(children: [const Icon(Icons.sync_rounded), const SizedBox(width: 8), Expanded(child: Text(_status, style: const TextStyle(fontWeight: FontWeight.bold))), Text('${(_progress!.fraction * 100).toStringAsFixed(1)}%')]),
    const SizedBox(height: 12), LinearProgressIndicator(value: _progress!.fraction, minHeight: 8, borderRadius: BorderRadius.circular(8), color: _progress!.receiving ? _green : _blue),
    const SizedBox(height: 10),
    Row(children: [Expanded(child: Text(_progress!.fileName, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white70))), Text(_formatSpeed(_progress!.bytesPerSecond), style: const TextStyle(fontWeight: FontWeight.bold))]),
    Text('${_formatBytes(_progress!.bytesTransferred)} / ${_formatBytes(_progress!.totalBytes)}', style: const TextStyle(color: Colors.white54, fontSize: 12)),
  ]));

  Widget _errorCard() => GlassCard(accent: Colors.redAccent, child: Row(children: [const Icon(Icons.error_outline, color: Colors.redAccent), const SizedBox(width: 10), Expanded(child: Text(_error!, style: const TextStyle(color: Colors.white70))), IconButton(onPressed: () => setState(() => _error = null), icon: const Icon(Icons.close))]));

  Widget _tag(String text, Color color) => Container(padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5), decoration: BoxDecoration(color: color.withValues(alpha: .12), borderRadius: BorderRadius.circular(30), border: Border.all(color: color.withValues(alpha: .35))), child: Text(text, style: TextStyle(color: color, fontSize: 10, fontWeight: FontWeight.w800, letterSpacing: 1)));
}

class _AmbientBackground extends StatelessWidget {
  const _AmbientBackground();
  @override
  Widget build(BuildContext context) => Positioned.fill(child: DecoratedBox(decoration: const BoxDecoration(color: Color(0xFF080D12)), child: CustomPaint(painter: _GlowPainter())));
}

class _GlowPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()..maskFilter = const MaskFilter.blur(BlurStyle.normal, 90);
    paint.color = const Color(0xFF00D981).withValues(alpha: .12);
    canvas.drawCircle(Offset(size.width * .08, size.height * .18), 120, paint);
    paint.color = const Color(0xFF238BFF).withValues(alpha: .13);
    canvas.drawCircle(Offset(size.width * .92, size.height * .48), 150, paint);
  }
  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}
