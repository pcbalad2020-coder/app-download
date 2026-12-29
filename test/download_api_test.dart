import 'dart:io';

import 'package:download/main.dart';
import 'package:download/laqta_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('TikTok app deep links are detected for in-app navigation blocking', () {
    expect(isTikTokAppLink('snssdk123://aweme/detail/123'), isTrue);
    expect(isTikTokAppLink('tiktok://video/123'), isTrue);
    expect(isTikTokAppLink('https://www.tiktok.com/@user/video/123'), isFalse);
    expect(isTikTokAppLink('https://example.com/video'), isFalse);
  });

  test('video download reports streamed byte progress', () async {
    final List<int> payload = List<int>.generate(4096, (int i) => i % 256);
    final HttpServer server = await HttpServer.bind(
      InternetAddress.loopbackIPv4,
      0,
    );
    server.listen((HttpRequest request) async {
      request.response.headers.contentLength = payload.length;
      request.response.add(payload);
      await request.response.close();
    });
    final Directory directory = await Directory.systemTemp.createTemp(
      'laqta-progress-',
    );
    addTearDown(() async {
      await server.close(force: true);
      await directory.delete(recursive: true);
    });

    final List<List<int>> progress = <List<int>>[];
    final String savePath =
        '${directory.path}${Platform.pathSeparator}video.mp4';
    await LaqtaService.saveVideo(
      'http://127.0.0.1:${server.port}/video',
      savePath,
      onProgress: (int received, int total) {
        progress.add(<int>[received, total]);
      },
    );

    expect(await File(savePath).length(), payload.length);
    expect(progress, isNotEmpty);
    expect(progress.last, <int>[payload.length, payload.length]);
  });

  test('captured stream metadata maps to playable video and audio formats', () {
    final Capture capture = store.parseCapture(<String, dynamic>{
      'title': 'Sample',
      'dur': 42,
      'res': <String>[
        'https://cdn.example/video?itag=22&clen=1000',
        'https://cdn.example/audio?itag=140&clen=250',
      ],
    }, 'https://youtube.com/watch?v=abc');

    expect(capture.duration, const Duration(seconds: 42));
    expect(capture.ready.single.itag, 22);
    expect(capture.audios.single.itag, 140);
  });
}
