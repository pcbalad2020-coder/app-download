// laqta_api.dart — الإصدار 1.1.0 : جلب رابط الملف فقط (بدون تنزيل)
import 'package:dio/dio.dart';

const String _key = '3a77fa06d0msh7ff316946a8d280p188ff7jsnc764fa345462';
const String _host = 'instagram-tiktok-youtube-downloader.p.rapidapi.com';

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
  try {
    if (host.contains('tiktok.com')) {
      final Response<dynamic> r = await dio.get<dynamic>(
        'https://www.tikwm.com/api/',
        queryParameters: <String, String>{'url': url, 'hd': '1'},
      );
      final dynamic d = r.data['data'];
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
    final Options opts = Options(
      headers: <String, String>{
        'x-rapidapi-key': _key,
        'x-rapidapi-host': _host,
      },
    );
    final bool youtube = host.contains('youtu');
    final Response<dynamic> r = youtube
        ? await dio.post<dynamic>(
            'https://$_host/youtube/download',
            data: <String, String>{'url': url, 'format': quality},
            options: opts,
          )
        : await dio.get<dynamic>(
            'https://$_host/fetch',
            queryParameters: <String, String>{'url': url},
            options: opts,
          );
    final dynamic j = r.data;
    String? link = j['download_url'] as String?;
    for (final dynamic item in (j['items'] as List<dynamic>? ?? <dynamic>[])) {
      link ??= item['download_url'] as String?;
    }
    if (link == null) throw 'تعذّر جلب الفيديو، قد يكون خاصاً أو محذوفاً';
    return link;
  } on DioException catch (e) {
    final int code = e.response?.statusCode ?? 0;
    if (code == 429) throw 'انتهت الحصة المجانية أو الطلبات كثيرة';
    if (code == 401 || code == 403) throw 'مفتاح RapidAPI أو الاشتراك غير صالح';
    if (code >= 400) throw 'تعذّر جلب الفيديو، قد يكون خاصاً أو محذوفاً';
    throw 'تعذّر الاتصال، تأكد من الإنترنت';
  } finally {
    dio.close();
  }
}
