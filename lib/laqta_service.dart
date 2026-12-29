// laqta_service.dart — الإصدار 1.2.0
// سجل التغييرات:
// 1.2.0 (2026-12-29) عرض تقدم التنزيل والوقت المتبقي.
// 1.1.0 (2026-12-27) اختيار جودة التنزيل.
// 1.0.0 (2026-12-27) تنزيل مباشر + الموقع كخيار احتياطي.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:background_downloader/background_downloader.dart';
import 'package:gal/gal.dart';
import 'package:http/http.dart' as http;
import 'package:webview_flutter/webview_flutter.dart';

const _rapidKey = '3a77fa06d0msh7ff316946a8d280p188ff7jsnc764fa345462';
const _rapidHost = 'instagram-tiktok-youtube-downloader.p.rapidapi.com';
const _site = 'https://pcbalad2020-coder.github.io/laqta/';

class LaqtaService {
  /// يحاول التنزيل المباشر، وإذا فشل يفتح الموقع داخل التطبيق.
  static Future<void> download(
    BuildContext context,
    String link, {
    required String savePath,
    required Future<void> Function(File file) onSaved,
    required void Function(int received, int total) onProgress,
  }) async {
    final messenger = ScaffoldMessenger.of(context);
    final navigator = Navigator.of(context);
    final url = link.trim();
    final host = Uri.tryParse(url)?.host ?? '';
    var quality = '720p';
    final choices = host.contains('youtu')
        ? const ['1080p', '720p', '480p', '360p']
        : host.contains('tiktok')
        ? const ['720p', '480p']
        : const <String>[];
    if (choices.isNotEmpty) {
      final picked = await showModalBottomSheet<String>(
        context: context,
        builder: (sheet) => SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (final q in choices)
                ListTile(
                  title: Text(
                    host.contains('tiktok')
                        ? (q == '720p' ? 'جودة عالية' : 'جودة عادية')
                        : q,
                  ),
                  onTap: () => Navigator.pop(sheet, q),
                ),
            ],
          ),
        ),
      );
      if (picked == null) return;
      quality = picked;
    }
    messenger.showSnackBar(const SnackBar(content: Text('جارٍ التنزيل…')));
    late final bool gallerySaved;
    try {
      gallerySaved = await saveVideo(
        await _resolve(url, quality),
        savePath,
        onProgress: onProgress,
      );
    } catch (_) {
      onProgress(0, -1);
      messenger.showSnackBar(
        const SnackBar(content: Text('نجرّب الطريقة الاحتياطية…')),
      );
      await navigator.push(
        MaterialPageRoute(
          builder: (_) => _SitePage(
            url: url,
            quality: quality,
            savePath: savePath,
            onSaved: onSaved,
            onProgress: onProgress,
          ),
        ),
      );
      return;
    }
    await onSaved(File(savePath));
    messenger.showSnackBar(
      SnackBar(
        content: Text(
          gallerySaved
              ? 'تم الحفظ في المكتبة والمعرض'
              : 'تم الحفظ في المكتبة، وتعذّر الحفظ في المعرض',
        ),
      ),
    );
  }

  static Future<String> _resolve(String url, String quality) async {
    final host = Uri.parse(url).host;
    bool isSite(String d) => host == d || host.endsWith('.$d');
    const wait = Duration(seconds: 60);

    if (isSite('tiktok.com')) {
      final r = await http
          .get(Uri.https('www.tikwm.com', '/api/', {'url': url, 'hd': '1'}))
          .timeout(wait);
      final data = jsonDecode(r.body)['data'];
      final String link = quality == '480p'
          ? data['play']
          : data['hdplay'] ?? data['play'];
      return Uri.parse('https://www.tikwm.com').resolve(link).toString();
    }

    final headers = {
      'x-rapidapi-key': _rapidKey,
      'x-rapidapi-host': _rapidHost,
    };
    final youtube = isSite('youtube.com') || isSite('youtu.be');
    if (!youtube && !isSite('instagram.com')) throw Exception('unsupported');

    final r = youtube
        ? await http
              .post(
                Uri.https(_rapidHost, '/youtube/download'),
                headers: {...headers, 'Content-Type': 'application/json'},
                body: jsonEncode({'url': url, 'format': quality}),
              )
              .timeout(wait)
        : await http
              .get(
                Uri.https(_rapidHost, '/fetch', {'url': url}),
                headers: headers,
              )
              .timeout(wait);
    if (r.statusCode != 200) throw Exception('api ${r.statusCode}');

    final j = jsonDecode(r.body);
    String? link = j['download_url'];
    for (final item in (j['items'] as List? ?? [])) {
      link ??= item['download_url'];
    }
    if (link == null) throw Exception('no link');
    return link;
  }

  static Future<bool> saveVideo(
    String url,
    String savePath, {
    void Function(int received, int total)? onProgress,
  }) async {
    if (Platform.isAndroid || Platform.isIOS) {
      final (BaseDirectory baseDirectory, String directory, String filename) =
          await Task.split(filePath: savePath);
      final String taskKey = '${directory}_$filename'.replaceAll(
        RegExp(r'[^A-Za-z0-9._-]'),
        '_',
      );
      final DownloadTask task = DownloadTask(
        taskId: 'laqta-$taskKey',
        url: url,
        filename: filename,
        directory: directory,
        baseDirectory: baseDirectory,
        retries: 3,
        allowPause: true,
        updates: Updates.statusAndProgress,
        transferHints: <TransferHint>{TransferHint.largeFile},
        displayName: filename,
      );
      var total = -1;
      try {
        total = await task.expectedFileSize();
      } catch (error) {
        debugPrint(
          'Unable to check expected file size before download: $error',
        );
      }
      onProgress?.call(0, total);
      final Transfer transfer = await FileDownloader().transfers.getOrStart(
        task,
      );
      final StreamSubscription<TaskProgressUpdate> progressSubscription =
          transfer.progressUpdates.listen((TaskProgressUpdate update) {
            final int expectedSize = update.expectedFileSize > 0
                ? update.expectedFileSize
                : total;
            if (expectedSize > 0 && update.progress >= 0) {
              onProgress?.call(
                (update.progress * expectedSize).round(),
                expectedSize,
              );
            }
          });
      late final File downloaded;
      try {
        if (transfer.status == TaskStatus.paused) {
          await transfer.resume();
        }
        downloaded = await transfer.file;
      } finally {
        await progressSubscription.cancel();
      }
      if (downloaded.path != File(savePath).absolute.path) {
        await downloaded.copy(savePath);
      }
      final File file = File(savePath);
      if (!await file.exists()) throw Exception('ملف التنزيل غير موجود');
      final int size = await file.length();
      onProgress?.call(size, size);
      try {
        await Gal.putVideo(file.path);
        return true;
      } catch (_) {
        return false;
      }
    }

    final client = http.Client();
    final file = File(savePath);
    try {
      await file.parent.create(recursive: true);
      final res = await client.send(http.Request('GET', Uri.parse(url)));
      if (res.statusCode != 200) throw Exception('file ${res.statusCode}');
      final int total = res.contentLength ?? -1;
      var received = 0;
      onProgress?.call(received, total);
      final IOSink sink = file.openWrite();
      try {
        await for (final List<int> chunk in res.stream) {
          sink.add(chunk);
          received += chunk.length;
          onProgress?.call(received, total);
        }
        await sink.flush();
      } finally {
        await sink.close();
      }
      onProgress?.call(received, total > 0 ? total : received);
      try {
        await Gal.putVideo(file.path);
        return true;
      } catch (_) {
        return false;
      }
    } catch (_) {
      if (await file.exists()) await file.delete();
      rethrow;
    } finally {
      client.close();
    }
  }
}

class _SitePage extends StatefulWidget {
  const _SitePage({
    required this.url,
    required this.quality,
    required this.savePath,
    required this.onSaved,
    required this.onProgress,
  });
  final String url;
  final String quality;
  final String savePath;
  final Future<void> Function(File file) onSaved;
  final void Function(int received, int total) onProgress;

  @override
  State<_SitePage> createState() => _SitePageState();
}

class _SitePageState extends State<_SitePage> {
  late final WebViewController _controller;
  bool _saving = false;
  bool _saved = false;
  int _received = 0;
  int _total = -1;
  DateTime? _downloadStarted;
  DateTime? _lastProgressPaint;

  @override
  void initState() {
    super.initState();
    _controller = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..addJavaScriptChannel('LaqtaApp', onMessageReceived: _onVideo)
      ..loadRequest(
        Uri.parse(
          '$_site?app=1&q=${widget.quality}&url=${Uri.encodeQueryComponent(widget.url)}',
        ),
      );
  }

  Future<void> _onVideo(JavaScriptMessage message) async {
    if (_saving || _saved || !mounted) return;
    _saving = true;
    final messenger = ScaffoldMessenger.of(context);
    var text = 'تعذّر حفظ الفيديو';
    try {
      final bool gallerySaved = await LaqtaService.saveVideo(
        jsonDecode(message.message)['url'],
        widget.savePath,
        onProgress: _onProgress,
      );
      await widget.onSaved(File(widget.savePath));
      _saved = true;
      text = gallerySaved
          ? 'تم الحفظ في المكتبة والمعرض'
          : 'تم الحفظ في المكتبة، وتعذّر الحفظ في المعرض';
    } catch (error) {
      text = 'تعذّر حفظ الفيديو: $error';
    } finally {
      _saving = false;
      if (mounted) {
        setState(() {});
        messenger.showSnackBar(SnackBar(content: Text(text)));
      }
    }
  }

  void _onProgress(int received, int total) {
    if (!mounted) return;
    widget.onProgress(received, total);
    final DateTime now = DateTime.now();
    _received = received;
    _total = total;
    _downloadStarted ??= now;
    if (_lastProgressPaint != null &&
        now.difference(_lastProgressPaint!).inMilliseconds < 250 &&
        (total <= 0 || received < total)) {
      return;
    }
    _lastProgressPaint = now;
    if (mounted) setState(() {});
  }

  String _formatBytes(int bytes) {
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1048576) return '${(bytes / 1024).toStringAsFixed(0)} KB';
    if (bytes < 1073741824) {
      return '${(bytes / 1048576).toStringAsFixed(1)} MB';
    }
    return '${(bytes / 1073741824).toStringAsFixed(2)} GB';
  }

  String _remainingTime() {
    final DateTime? started = _downloadStarted;
    if (_total <= 0 || _received <= 0 || started == null) return 'يُحسب…';
    final double seconds =
        DateTime.now().difference(started).inMilliseconds / 1000;
    if (seconds <= 0) return 'يُحسب…';
    final int left = ((_total - _received) / (_received / seconds)).ceil();
    if (left <= 0) return 'لحظات…';
    if (left < 60) return '$left ث';
    if (left < 3600) return '${(left / 60).ceil()} د';
    return '${(left / 3600).toStringAsFixed(1)} س';
  }

  Widget _progressPanel() {
    final bool knownTotal = _total > 0;
    final double? value = knownTotal
        ? (_received / _total).clamp(0.0, 1.0)
        : null;
    final int percent = value == null ? 0 : (value * 100).round();
    return Padding(
      padding: const EdgeInsets.all(14),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            _saved
                ? 'اكتمل حفظ الفيديو'
                : knownTotal
                ? 'جارٍ الحفظ — $percent%'
                : 'جارٍ الحفظ — ${_formatBytes(_received)}',
            textAlign: TextAlign.center,
            style: const TextStyle(fontWeight: FontWeight.w800),
          ),
          const SizedBox(height: 8),
          LinearProgressIndicator(value: _saved ? 1 : value),
          const SizedBox(height: 6),
          if (!_saved)
            Text(
              knownTotal
                  ? '${_formatBytes(_received)} من ${_formatBytes(_total)}  •  المتبقي ${_remainingTime()}'
                  : 'تم تنزيل ${_formatBytes(_received)}  •  الوقت المتبقي غير معروف',
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.bodySmall,
            ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('لقطة')),
    body: Column(
      children: [
        Expanded(child: WebViewWidget(controller: _controller)),
        if (_saving || _saved || _received > 0) _progressPanel(),
      ],
    ),
  );
}
