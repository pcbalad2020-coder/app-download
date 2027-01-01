// laqta_api.dart — الإصدار 1.4.0 : جلب رابط الملف فقط (بدون تنزيل)
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';

const String _key = String.fromEnvironment('RAPID_KEY');
const String _host = 'instagram-tiktok-youtube-downloader.p.rapidapi.com';

/// المتبقي من حصة RapidAPI، كما ترسله الخدمة
final ValueNotifier<String> laqtaQuota = ValueNotifier<String>('');

void _readQuota(Headers? headers) {
  if (headers == null) return;
  for (final String kind in <String>['credits', 'requests']) {
    final String? left = headers.value('x-ratelimit-$kind-remaining');
    final String? all = headers.value('x-ratelimit-$kind-limit');
    if (left != null && all != null) {
      final String unit = kind == 'credits' ? 'نقطة' : 'طلب';
      laqtaQuota.value = 'بقي $left من $all $unit';
      return;
    }
  }
}

/// صورة آخر فيديو جُلب رابطه
String laqtaThumb = '';

String _short(String s) => s.length > 90 ? '${s.substring(0, 90)}…' : s;

/// quality: 1080p / 720p / 360p أو audio
Future<String> laqtaResolve(String url, String quality) async {
  final Dio dio = Dio(
    BaseOptions(
      connectTimeout: const Duration(seconds: 25),
      receiveTimeout: const Duration(seconds: 90),
    ),
  );
  final String host = Uri.parse(url).host;
  final bool audio = quality == 'audio';
  final RegExpMatch? video = RegExp(
    r'(?:v=|youtu\.be/|/shorts/)([A-Za-z0-9_-]{11})',
  ).firstMatch(url);
  laqtaThumb = video == null
      ? ''
      : 'https://i.ytimg.com/vi/${video.group(1)}/hqdefault.jpg';
  try {
    if (host.contains('tiktok.com')) {
      final Response<dynamic> r = await dio.get<dynamic>(
        'https://www.tikwm.com/api/',
        queryParameters: <String, String>{'url': url, 'hd': '1'},
      );
      final dynamic d = r.data['data'];
      if (d == null) throw 'هذا ليس رابط فيديو، انسخ رابط الفيديو ثم حمّله';
      laqtaThumb = '${d['cover'] ?? ''}';
      final String? link =
          (audio
                  ? d['music']
                  : (quality == '360p' || quality == '480p')
                  ? d['play']
                  : d['hdplay'] ?? d['play'])
              as String?;
      if (link == null) throw 'تعذّر جلب الفيديو، قد يكون خاصاً أو محذوفاً';
      return Uri.parse('https://www.tikwm.com').resolve(link).toString();
    }
    if (_key.isEmpty) throw 'مفتاح RapidAPI غير مضبوط في البناء';
    final Options opts = Options(
      headers: <String, String>{
        'x-rapidapi-key': _key,
        'x-rapidapi-host': _host,
      },
    );
    final bool youtube = host.contains('youtu');
    if (youtube && video == null) throw 'افتح الفيديو أولاً ثم اضغط التحميل';
    final Response<dynamic> r = youtube
        ? await dio.post<dynamic>(
            'https://$_host/youtube/download',
            data: <String, String>{
              // الخدمة تتلقى الرابط بصيغته القياسية
              'url': 'https://www.youtube.com/watch?v=${video?.group(1)}',
              'format': quality,
            },
            options: opts,
          )
        : await dio.get<dynamic>(
            'https://$_host/fetch',
            queryParameters: <String, String>{'url': url},
            options: opts,
          );
    _readQuota(r.headers);
    final dynamic j = r.data;
    if (laqtaThumb.isEmpty) laqtaThumb = '${j['thumbnail_url'] ?? ''}';
    String? link = j['download_url'] as String?;
    for (final dynamic item in (j['items'] as List<dynamic>? ?? <dynamic>[])) {
      link ??= item['download_url'] as String?;
    }
    if (link == null) {
      final dynamic why = j is Map ? (j['message'] ?? j['error'] ?? j) : j;
      throw 'لا يوجد رابط في الرد: ${_short('$why')}';
    }
    return link;
  } on DioException catch (e) {
    if (e.requestOptions.uri.host == _host) _readQuota(e.response?.headers);
    final int code = e.response?.statusCode ?? 0;
    if (code == 429) throw 'انتهت الحصة المجانية أو الطلبات كثيرة';
    if (code == 401 || code == 403) throw 'مفتاح RapidAPI أو الاشتراك غير صالح';
    if (code >= 400) {
      final dynamic body = e.response?.data;
      final String why = body is Map
          ? '${body['message'] ?? body['error'] ?? body['detail'] ?? ''}'
          : '';
      throw 'خطأ $code من الخدمة: ${_short(why)}';
    }
    throw 'تعذّر الاتصال، تأكد من الإنترنت';
  } finally {
    dio.close();
  }
}
