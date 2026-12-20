import 'package:download/main.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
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
