import 'package:download/main.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('server metadata maps to selectable audio and video formats', () {
    final Capture capture = store.parseApiCapture(<String, dynamic>{
      'title': 'Sample',
      'thumbnail': 'https://example.com/thumb.jpg',
      'duration': 42,
      'formats': <Map<String, dynamic>>[
        <String, dynamic>{
          'format_id': '22',
          'ext': 'mp4',
          'height': 720,
          'filesize': 1000,
          'vcodec': 'avc1',
          'acodec': 'mp4a',
          'has_video': true,
          'has_audio': true,
        },
        <String, dynamic>{
          'format_id': '140',
          'ext': 'm4a',
          'filesize': 250,
          'vcodec': 'none',
          'acodec': 'mp4a',
          'has_video': false,
          'has_audio': true,
        },
      ],
    }, 'https://youtube.com/watch?v=abc');

    expect(capture.serverBacked, isTrue);
    expect(capture.duration, const Duration(seconds: 42));
    expect(capture.ready.single.formatId, '22');
    expect(capture.audios.single.formatId, '140');
  });
}
