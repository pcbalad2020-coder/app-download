// ══════════════════════════════════════════════════════════════════════
//  lib/main.dart  —  لقطة v5.5
//
//  سجل التغييرات:
//   v5.5 : بوت تلكرام الافتراضي @allsaverbot، وزر "البوت" يظهر عند فشل التنزيل.
//   v5.4 : طرق تنزيل متعددة: المحرك الداخلي، خادم API (مثل محرك البوت)، بوت تلكرام، المتصفح.
//   v5.3 : تنزيل فيديو + صوت بأعلى جودة عبر دمج الصوت والفيديو بـ FFmpeg.
//   v5.2 : مهلات زمنية لجلب الجودات، وعدم الاعتماد على videos.get (كان يعلّق).
//   v5.1 : إصلاح عرض الجودات (محاولات احتياطية بعدة عملاء يوتيوب)،
//          إصلاح تنزيل يوتيوب عبر streamsClient.get، وإضافة قسم "فيديو فقط".
//   v5.0 : نسخة مستقرة.
//
//  ⚠️ طريقة اللصق الصحيحة:
//     1) افتح lib/main.dart
//     2) اضغط  Ctrl + A   (تحديد الكل)
//     3) اضغط  Delete     (حذف كل المحتوى القديم)
//     4) الصق هذا الملف كاملًا
//     5) احفظ  Ctrl + S
//     6) flutter pub upgrade youtube_explode_dart
//        flutter clean  ثم  flutter pub get  ثم  flutter run
//
//  pubspec.yaml :  youtube_explode_dart: ^3.1.0
//                  + flutter pub add ffmpeg_kit_flutter_new_min
//                  + flutter pub add url_launcher
//  android/app/build.gradle :  minSdk = 24
//
//  gradle.properties :  kotlin.incremental=false
//  AndroidManifest.xml :
//     <uses-permission android:name="android.permission.INTERNET"/>
//     داخل <application> :  android:usesCleartextTraffic="true"
//
//  إنستغرام: يجرب 3 مصادر (embed / reel embed / الصفحة) للمنشورات العامة.
// ══════════════════════════════════════════════════════════════════════

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:youtube_explode_dart/youtube_explode_dart.dart';
import 'package:dio/dio.dart';
import 'package:path_provider/path_provider.dart';
import 'package:webview_flutter/webview_flutter.dart';
import 'package:video_player/video_player.dart';
import 'package:open_filex/open_filex.dart';
import 'package:ffmpeg_kit_flutter_new_min/ffmpeg_kit.dart' as fk;
import 'package:ffmpeg_kit_flutter_new_min/return_code.dart' as fk;
import 'package:url_launcher/url_launcher.dart';

// إعدادات خادم لقطة
const String defaultApiUrl =
    'https://clouds-laptop-challenge-consequence.trycloudflare.com/dl';

const String defaultApiKey = 'KASEM200KASEMBALAD2';

const String uaMobile =
    'Mozilla/5.0 (Linux; Android 14; Pixel 8) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/124.0.0.0 Mobile Safari/537.36';
const String uaDesktop =
    'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/124.0.0.0 Safari/537.36';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  try {
    await store.init();
  } catch (_) {}
  runApp(const LaqtaApp());
}

// ───────────────────────── الألوان والأدوات ─────────────────────────

class C {
  static const Color bg = Color(0xFF080B18);
  static const Color surface = Color(0xFF11152E);
  static const Color card = Color(0xFF181D3D);
  static const Color line = Color(0xFF2A3160);
  static const Color red = Color(0xFFFF3B5C);
  static const Color orange = Color(0xFFFF8A3D);
  static const Color violet = Color(0xFF8B5CF6);
  static const Color cyan = Color(0xFF22D3EE);
  static const Color green = Color(0xFF34D399);
  static const Color amber = Color(0xFFFBBF24);
  static const Color text = Color(0xFFF1F5FF);
  static const Color dim = Color(0xFF94A3C4);
  static const List<Color> fire = [red, orange];
  static const List<Color> neon = [violet, cyan];
  static const List<Color> mint = [green, cyan];
}

Color op(Color c, double a) => c.withValues(alpha: a);

BoxDecoration dec({Color? color, double r = 16, Color? border}) {
  return BoxDecoration(
    color: color ?? C.surface,
    borderRadius: BorderRadius.circular(r),
    border: Border.all(color: border ?? C.line),
  );
}

LinearGradient grad(List<Color> cs) {
  return LinearGradient(
    colors: cs,
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
  );
}

String fSize(num b) {
  if (b <= 0) return '—';
  if (b < 1024) return '$b B';
  if (b < 1048576) return '${(b / 1024).toStringAsFixed(0)} KB';
  if (b < 1073741824) return '${(b / 1048576).toStringAsFixed(1)} MB';
  return '${(b / 1073741824).toStringAsFixed(2)} GB';
}

String fSpeed(double s) => s <= 0 ? '—' : '${fSize(s)}/s';

String fDur(Duration? d) {
  if (d == null) return 'مباشر';
  String two(int n) => n.toString().padLeft(2, '0');
  final int h = d.inHours;
  final int m = d.inMinutes % 60;
  final int s = d.inSeconds % 60;
  if (h > 0) return '$h:${two(m)}:${two(s)}';
  return '${two(m)}:${two(s)}';
}

String fDate(DateTime d) {
  final String m = d.month.toString().padLeft(2, '0');
  final String day = d.day.toString().padLeft(2, '0');
  return '${d.year}/$m/$day';
}

String safeName(String s) {
  String r = s.replaceAll(RegExp(r'[\\/:*?"<>|\n\r\t]'), ' ').trim();
  if (r.length > 70) r = r.substring(0, 70).trim();
  return r.isEmpty ? 'video' : r;
}

Future<String> uniquePath(String dir, String base, String ext) async {
  String p = '$dir/$base.$ext';
  int i = 1;
  while (await File(p).exists()) {
    p = '$dir/$base ($i).$ext';
    i++;
  }
  return p;
}

final RegExp mediaRe = RegExp(
  r'\.(m3u8|mp4|webm|mov|m4v|m4a|ts)(\?|#|$)',
  caseSensitive: false,
);

String errText(Object e) {
  if (e is TimeoutException) return 'انتهت مهلة الاتصال بيوتيوب';
  if (e is SocketException || e is HttpException)
    return 'تحقق من اتصال الإنترنت';
  if (e is DioException) {
    final int s = e.response?.statusCode ?? 0;
    if (s == 403) return 'انتهت صلاحية الرابط (403)';
    if (s == 404) return 'الملف غير موجود (404)';
    if (e.type == DioExceptionType.cancel) return 'أُلغي';
    if (s > 0) return 'خطأ من الخادم ($s)';
    return 'فشل الاتصال بالشبكة';
  }
  if (e is String) return e;
  final String t = e.runtimeType.toString();
  if (t.contains('RequestLimit')) return 'يوتيوب حدّ الطلبات مؤقتًا';
  if (t.contains('Unavailable') || t.contains('Unplayable'))
    return 'الفيديو غير متاح';
  final String s = e.toString().split('\n').first;
  return s.length > 110 ? '${s.substring(0, 110)}…' : s;
}

final GlobalKey<NavigatorState> navKey = GlobalKey<NavigatorState>();
final GlobalKey<ScaffoldMessengerState> msgKey =
    GlobalKey<ScaffoldMessengerState>();
final ValueNotifier<int> tabIdx = ValueNotifier<int>(0);

void snack(
  String m, {
  String? act,
  VoidCallback? onAct,
  IconData ic = Icons.check_circle_rounded,
  Color col = C.green,
}) {
  final ScaffoldMessengerState? s = msgKey.currentState;
  if (s == null) return;
  s.hideCurrentSnackBar();
  s.showSnackBar(
    SnackBar(
      duration: Duration(seconds: act != null ? 5 : 3),
      content: Row(
        children: [
          Icon(ic, color: col, size: 20),
          const SizedBox(width: 10),
          Expanded(
            child: Text(m, maxLines: 2, overflow: TextOverflow.ellipsis),
          ),
        ],
      ),
      action: act != null
          ? SnackBarAction(
              label: act,
              textColor: C.cyan,
              onPressed: onAct ?? () {},
            )
          : null,
    ),
  );
}

Future<bool> confirmBox(
  BuildContext c,
  String title,
  String body,
  String ok,
) async {
  final bool? r = await showDialog<bool>(
    context: c,
    builder: (x) => AlertDialog(
      title: Text(
        title,
        style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16),
      ),
      content: Text(
        body,
        style: const TextStyle(color: C.dim, fontSize: 13, height: 1.7),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(x, false),
          child: const Text('إلغاء', style: TextStyle(color: C.dim)),
        ),
        TextButton(
          onPressed: () => Navigator.pop(x, true),
          child: Text(
            ok,
            style: const TextStyle(color: C.red, fontWeight: FontWeight.w800),
          ),
        ),
      ],
    ),
  );
  return r == true;
}

Future<void> openExt(String p) async {
  try {
    if (Platform.isWindows) {
      await Process.run('cmd', ['/c', 'start', '', p]);
    } else if (Platform.isMacOS) {
      await Process.run('open', [p]);
    } else if (Platform.isLinux) {
      await Process.run('xdg-open', [p]);
    } else {
      final OpenResult r = await OpenFilex.open(p);
      if (r.type != ResultType.done) {
        snack('تعذر فتح الملف', ic: Icons.error_rounded, col: C.red);
      }
    }
  } catch (_) {
    snack('تعذر فتح الملف', ic: Icons.error_rounded, col: C.red);
  }
}

void openPlayer({
  String? path,
  String? url,
  required String title,
  bool audio = false,
}) {
  navKey.currentState?.push(
    MaterialPageRoute(
      builder: (_) =>
          PlayerPage(path: path, url: url, title: title, audio: audio),
    ),
  );
}

ThemeData buildTheme() {
  final ThemeData b = ThemeData.dark(useMaterial3: true);
  return b.copyWith(
    scaffoldBackgroundColor: C.bg,
    colorScheme: b.colorScheme.copyWith(
      primary: C.red,
      secondary: C.violet,
      surface: C.surface,
      error: C.red,
      onPrimary: Colors.white,
      onSurface: C.text,
    ),
    textTheme: GoogleFonts.cairoTextTheme(b.textTheme)
        .apply(bodyColor: C.text, displayColor: C.text),
    dividerColor: C.line,
    snackBarTheme: SnackBarThemeData(
      backgroundColor: C.card,
      behavior: SnackBarBehavior.floating,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: const BorderSide(color: C.line),
      ),
      contentTextStyle: GoogleFonts.cairo(
        color: C.text,
        fontSize: 13,
        fontWeight: FontWeight.w700,
      ),
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: C.surface,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
    ),
    progressIndicatorTheme: const ProgressIndicatorThemeData(color: C.red),
  );
}

class LaqtaApp extends StatelessWidget {
  const LaqtaApp({super.key});
  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'لقطة',
      debugShowCheckedModeBanner: false,
      navigatorKey: navKey,
      scaffoldMessengerKey: msgKey,
      locale: const Locale('ar'),
      supportedLocales: const [Locale('ar'), Locale('en')],
      localizationsDelegates: const [
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      theme: buildTheme(),
      home: const Root(),
    );
  }
}

// ───────────────────────── النماذج ─────────────────────────

enum TS { queued, running, paused, done, failed }

const Map<TS, String> tsLabel = {
  TS.queued: 'بالانتظار',
  TS.running: 'جارٍ التنزيل',
  TS.paused: 'متوقف',
  TS.done: 'مكتمل',
  TS.failed: 'فشل',
};

const Map<TS, Color> tsColor = {
  TS.queued: C.cyan,
  TS.running: C.red,
  TS.paused: C.amber,
  TS.done: C.green,
  TS.failed: C.red,
};

class Cat {
  final String name, emoji, query;
  const Cat(this.name, this.emoji, this.query);
}

const List<Cat> cats = [
  Cat('رائج', '🔥', 'ترند اليوم'),
  Cat('موسيقى', '🎵', 'أغاني عربية جديدة'),
  Cat('قرآن', '🕌', 'قرآن كريم تلاوة'),
  Cat('رياضة', '⚽', 'ملخصات مباريات اليوم'),
  Cat('بودكاست', '🎙️', 'بودكاست عربي'),
  Cat('ألعاب', '🎮', 'ألعاب فيديو'),
  Cat('تقنية', '💡', 'مراجعات تقنية'),
];

class VideoItem {
  final String id, title, author, thumb;
  final Duration? duration;
  const VideoItem(this.id, this.title, this.author, this.thumb, this.duration);
}

class Task {
  String id, title, url, path, part, quality, ext;
  String? thumb, videoId, referer, error;
  int? itag, audioItag;
  bool audio, hls;
  int total, received, segCount, segIndex;
  TS state;
  DateTime created;
  DateTime? finished;
  double speed = 0;
  CancelToken? token;
  bool pauseRequested = false, removed = false, refreshed = false;
  int lastTick = 0;

  Task({
    required this.id,
    required this.title,
    required this.url,
    required this.path,
    required this.part,
    required this.quality,
    required this.ext,
    this.thumb,
    this.videoId,
    this.referer,
    this.itag,
    this.audioItag,
    this.audio = false,
    this.hls = false,
    this.total = -1,
    this.received = 0,
    this.segCount = 0,
    this.segIndex = 0,
    this.state = TS.queued,
    this.error,
    DateTime? created,
    this.finished,
  }) : created = created ?? DateTime.now();

  bool get running => state == TS.running;
  bool get isDone => state == TS.done;

  double get frac {
    if (hls) return segCount > 0 ? segIndex / segCount : 0;
    if (total > 0) return received / total;
    return -1;
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'title': title,
    'url': url,
    'path': path,
    'part': part,
    'quality': quality,
    'ext': ext,
    'thumb': thumb,
    'videoId': videoId,
    'referer': referer,
    'itag': itag,
    'audioItag': audioItag,
    'audio': audio,
    'hls': hls,
    'total': total,
    'received': received,
    'segCount': segCount,
    'segIndex': segIndex,
    'state': isDone ? TS.done.index : TS.paused.index,
    'created': created.toIso8601String(),
    'finished': finished?.toIso8601String(),
  };

  static Task fromJson(Map<String, dynamic> j) {
    return Task(
      id: j['id'] as String,
      title: j['title'] as String,
      url: j['url'] as String,
      path: j['path'] as String,
      part: j['part'] as String,
      quality: j['quality'] as String,
      ext: j['ext'] as String,
      thumb: j['thumb'] as String?,
      videoId: j['videoId'] as String?,
      referer: j['referer'] as String?,
      itag: j['itag'] as int?,
      audioItag: j['audioItag'] as int?,
      audio: (j['audio'] ?? false) as bool,
      hls: (j['hls'] ?? false) as bool,
      total: (j['total'] ?? -1) as int,
      received: (j['received'] ?? 0) as int,
      segCount: (j['segCount'] ?? 0) as int,
      segIndex: (j['segIndex'] ?? 0) as int,
      state: TS.values[(j['state'] ?? 2) as int],
      created:
          DateTime.tryParse(j['created'] as String? ?? '') ?? DateTime.now(),
      finished: DateTime.tryParse(j['finished'] as String? ?? ''),
    );
  }
}

class YtMeta {
  final String id, title, author, thumb;
  final Duration? duration;
  const YtMeta(this.id, this.title, this.author, this.thumb, this.duration);
}

class YtBundle {
  final YtMeta video;
  final StreamManifest manifest;
  late final List<MuxedStreamInfo> muxed =
      List<MuxedStreamInfo>.of(manifest.muxed)..sort(
        (a, b) => b.videoResolution.height.compareTo(a.videoResolution.height),
      );
  late final List<AudioOnlyStreamInfo> audio = List<AudioOnlyStreamInfo>.of(
    manifest.audioOnly,
  )..sort((a, b) => b.bitrate.bitsPerSecond.compareTo(a.bitrate.bitsPerSecond));
  late final List<VideoOnlyStreamInfo> videoOnly =
      List<VideoOnlyStreamInfo>.of(manifest.videoOnly)..sort(
        (a, b) => b.videoResolution.height.compareTo(a.videoResolution.height),
      );
  YtBundle(this.video, this.manifest);
}

class HlsVariant {
  final String url, label;
  final int bandwidth;
  const HlsVariant(this.url, this.label, this.bandwidth);
}

class HlsInfo {
  final bool master, encrypted, live;
  final List<HlsVariant> variants;
  final String? init;
  final int segments;
  final String ext, url;
  const HlsInfo({
    required this.master,
    required this.encrypted,
    required this.live,
    required this.variants,
    required this.init,
    required this.segments,
    required this.ext,
    required this.url,
  });
}

class Detected {
  final String url, title, page;
  const Detected(this.url, this.title, this.page);
  String get kind {
    final String u = url.toLowerCase();
    if (u.contains('.m3u8')) return 'HLS';
    if (u.contains('.webm')) return 'WEBM';
    if (u.contains('.m4a')) return 'M4A';
    if (u.contains('.ts')) return 'TS';
    return 'MP4';
  }
}

// ───────────────────────── المتجر والمحرك ─────────────────────────

class Store extends ChangeNotifier {
  YoutubeExplode? _yt;
  YoutubeExplode get yt => _yt ??= YoutubeExplode();

  Dio? _dio;
  Dio get dio => _dio ??= Dio(
    BaseOptions(
      connectTimeout: const Duration(seconds: 25),
      receiveTimeout: const Duration(seconds: 90),
      followRedirects: true,
      maxRedirects: 5,
      headers: {'User-Agent': uaDesktop},
    ),
  );

  final List<Task> tasks = [];
  final Set<String> busy = {};
  final List<String> history = [];
  String dir = '', metaPath = '';
  int concurrent = 2;
  String quality = 'best';
  String? pendingUrl;
  String apiUrl = '', apiKey = '', botName = 'allsaverbot';
  WebViewController? web;

  final Map<String, StreamManifest> _manifests = {};
  final Map<String, VideoItem> _items = {};
  final Map<String, List<VideoItem>> _feedCache = {};

  List<VideoItem> feed = [];
  bool feedLoading = false;
  String? feedError;
  int catIndex = 0;

  List<VideoItem> results = [];
  bool searchLoading = false;
  String? searchError, query;

  Timer? _ticker, _saveTimer;

  List<Task> get active => tasks.where((t) => !t.isDone).toList();
  List<Task> get completed => tasks.where((t) => t.isDone).toList();
  double get totalSpeed =>
      tasks.where((t) => t.running).fold<double>(0, (s, t) => s + t.speed);
  int get badge => tasks.where((t) => t.running || t.state == TS.queued).length;

  @override
  void dispose() {
    _ticker?.cancel();
    _saveTimer?.cancel();
    _yt?.close();
    _dio?.close();
    super.dispose();
  }

  Future<void> init() async {
    final Directory sup = await getApplicationSupportDirectory();
    metaPath = '${sup.path}/laqta.json';
    Directory base;
    if (Platform.isAndroid) {
      base =
          (await getExternalStorageDirectory()) ??
          await getApplicationDocumentsDirectory();
    } else {
      base = await getApplicationDocumentsDirectory();
    }
    final Directory d = Directory('${base.path}/Laqta');
    await d.create(recursive: true);
    dir = d.path;

    try {
      final File f = File(metaPath);
      if (await f.exists()) {
        final Map<String, dynamic> j =
            jsonDecode(await f.readAsString()) as Map<String, dynamic>;
        concurrent = math.min(3, math.max(1, (j['concurrent'] ?? 2) as int));
        quality = (j['quality'] ?? 'best') as String;
        apiUrl = (j['apiUrl'] ?? '') as String;
        apiKey = (j['apiKey'] ?? '') as String;
        botName = (j['botName'] ?? 'allsaverbot') as String;
        for (final h in (j['history'] as List? ?? [])) {
          history.add(h as String);
        }
        for (final raw in (j['tasks'] as List? ?? [])) {
          final Task t = Task.fromJson(Map<String, dynamic>.from(raw as Map));
          if (t.isDone) {
            if (await File(t.path).exists()) tasks.add(t);
          } else {
            final File p = File(t.part);
            if (await p.exists()) {
              if (!t.hls) t.received = await p.length();
            } else {
              t.received = 0;
              t.segIndex = 0;
            }
            t.state = TS.paused;
            tasks.add(t);
          }
        }
      }
    } catch (_) {}

    _ticker = Timer.periodic(const Duration(milliseconds: 600), (_) {
      bool any = false;
      for (final Task t in tasks) {
        if (t.running) {
          any = true;
          t.speed = (t.received - t.lastTick) / 0.6;
          t.lastTick = t.received;
        } else {
          t.speed = 0;
        }
      }
      if (any) notifyListeners();
    });

    unawaited(loadFeed(0));
  }

  void save() {
    _saveTimer?.cancel();
    _saveTimer = Timer(const Duration(milliseconds: 700), () async {
      try {
        await File(metaPath).writeAsString(
          jsonEncode({
            'concurrent': concurrent,
            'quality': quality,
            'apiUrl': apiUrl,
            'apiKey': apiKey,
            'botName': botName,
            'history': history,
            'tasks': tasks.map((t) => t.toJson()).toList(),
          }),
        );
      } catch (_) {}
    });
  }

  void setConcurrent(int n) {
    concurrent = math.min(3, math.max(1, n));
    save();
    pump();
    notifyListeners();
  }

  void setQuality(String q) {
    quality = q;
    save();
    notifyListeners();
  }

  void setEngines(String api, String key, String bot) {
    apiUrl = api.trim();
    apiKey = key.trim();
    botName = bot.trim().replaceAll('@', '');
    save();
    notifyListeners();
  }

  void clearHistory() {
    history.clear();
    save();
    notifyListeners();
  }

  Future<void> loadFeed(int i, {bool force = false}) async {
    catIndex = i;
    feedError = null;
    final String key = cats[i].name;
    if (!force && _feedCache.containsKey(key)) {
      feed = _feedCache[key]!;
      feedLoading = false;
      notifyListeners();
      return;
    }
    feedLoading = true;
    notifyListeners();
    try {
      final page = await yt.search.getVideos(cats[i].query);
      final List<VideoItem> list = [];
      for (final v in page) {
        final VideoItem it = VideoItem(
          v.id.value,
          v.title,
          v.author,
          v.thumbnails.mediumResUrl,
          v.duration,
        );
        _items[it.id] = it;
        list.add(it);
        if (list.length >= 24) break;
      }
      _feedCache[key] = list;
      if (catIndex == i) feed = list;
    } catch (e) {
      feedError = errText(e);
    }
    feedLoading = false;
    notifyListeners();
  }

  Future<void> search(String q) async {
    q = q.trim();
    if (q.isEmpty) return;
    history.remove(q);
    history.insert(0, q);
    if (history.length > 12) history.removeLast();
    query = q;
    searchLoading = true;
    searchError = null;
    results = [];
    save();
    notifyListeners();
    try {
      final page = await yt.search.getVideos(q);
      final List<VideoItem> list = [];
      for (final v in page) {
        final VideoItem it = VideoItem(
          v.id.value,
          v.title,
          v.author,
          v.thumbnails.mediumResUrl,
          v.duration,
        );
        _items[it.id] = it;
        list.add(it);
        if (list.length >= 24) break;
      }
      results = list;
    } catch (e) {
      searchError = errText(e);
    }
    searchLoading = false;
    notifyListeners();
  }

  void clearSearch() {
    query = null;
    results = [];
    searchError = null;
    notifyListeners();
  }

  // بيانات الفيديو الأساسية: من نتائج البحث إن وُجدت، وإلا طلب بمهلة
  Future<YtMeta> fetchMeta(String id) async {
    final VideoItem? it = _items[id];
    if (it != null)
      return YtMeta(it.id, it.title, it.author, it.thumb, it.duration);
    try {
      final Video v = await yt.videos
          .get(id)
          .timeout(const Duration(seconds: 12));
      return YtMeta(
        v.id.value,
        v.title,
        v.author,
        v.thumbnails.highResUrl,
        v.duration,
      );
    } catch (_) {
      return YtMeta(
        id,
        'YouTube $id',
        '',
        'https://i.ytimg.com/vi/$id/hqdefault.jpg',
        null,
      );
    }
  }

  // جلب قائمة الجودات مع محاولات احتياطية ومهلة لكل محاولة
  Future<StreamManifest> fetchManifest(String id) async {
    final StreamManifest? cached = _manifests[id];
    if (cached != null) return cached;
    Object? last;
    final List<List<YoutubeApiClient>?> sets = [
      [YoutubeApiClient.androidVr, YoutubeApiClient.ios],
      [YoutubeApiClient.ios],
      null,
    ];
    for (final List<YoutubeApiClient>? set in sets) {
      try {
        final Future<StreamManifest> f = set == null
            ? yt.videos.streamsClient.getManifest(id)
            : yt.videos.streamsClient.getManifest(id, ytClients: set);
        final StreamManifest m = await f.timeout(const Duration(seconds: 15));
        if (m.muxed.isNotEmpty ||
            m.audioOnly.isNotEmpty ||
            m.videoOnly.isNotEmpty) {
          _manifests[id] = m;
          return m;
        }
      } catch (e) {
        last = e;
      }
    }
    throw last ?? 'تعذر جلب الجودات';
  }

  Future<YtBundle> bundle(String id) async {
    final YtMeta meta = await fetchMeta(id);
    final StreamManifest m = await fetchManifest(id);
    return YtBundle(meta, m);
  }

  MuxedStreamInfo? pickMuxed(List<MuxedStreamInfo> m) {
    if (m.isEmpty) return null;
    if (quality == 'balanced') {
      for (final s in m) {
        if (s.videoResolution.height <= 480) return s;
      }
      return m.last;
    }
    return m.first;
  }

  Future<void> quickDownload(String id) async {
    if (busy.contains(id)) return;
    busy.add(id);
    notifyListeners();
    unawaited(HapticFeedback.lightImpact());
    try {
      final YtBundle b = await bundle(id);
      StreamInfo? s;
      bool a = false;
      if (quality == 'audio') {
        if (b.audio.isNotEmpty) {
          s = b.audio.first;
          a = true;
        }
      } else {
        final MuxedStreamInfo? mx = pickMuxed(b.muxed);
        final List<StreamInfo>? pair = mergePair(
          b,
          maxH: quality == 'balanced' ? 480 : 100000,
        );
        if (pair != null) {
          final VideoOnlyStreamInfo pv = pair[0] as VideoOnlyStreamInfo;
          final bool higher =
              quality == 'best' &&
              pv.videoResolution.height > (mx?.videoResolution.height ?? 0);
          if (mx == null || higher) {
            await enqueueYtMerged(b, pv, pair[1] as AudioOnlyStreamInfo);
            return;
          }
        }
        s = mx;
        if (s == null && b.audio.isNotEmpty) {
          s = b.audio.first;
          a = true;
        }
      }
      if (s == null) {
        snack(
          'لا توجد صيغة قابلة للتنزيل',
          ic: Icons.error_rounded,
          col: C.red,
        );
        return;
      }
      await enqueueYt(b, s, audio: a);
    } catch (e) {
      if (apiUrl.trim().isNotEmpty) {
        snack(
          'تعذّر محليًا — جارٍ التجربة عبر الخادم…',
          ic: Icons.cloud_sync_rounded,
          col: C.amber,
        );
        await serverDownload('https://www.youtube.com/watch?v=$id');
      } else {
        snack(
          errText(e),
          ic: Icons.error_rounded,
          col: C.red,
          act: botName.trim().isEmpty ? null : 'البوت',
          onAct: () =>
              unawaited(telegramSend('https://www.youtube.com/watch?v=$id')),
        );
      }
    } finally {
      busy.remove(id);
      notifyListeners();
    }
  }

  String newId() =>
      '${DateTime.now().microsecondsSinceEpoch}${math.Random().nextInt(999)}';

  Future<void> enqueueYt(
    YtBundle b,
    StreamInfo s, {
    required bool audio,
    bool silent = false,
  }) async {
    final YtMeta v = b.video;
    String q;
    if (audio) {
      final int kbps = s is AudioOnlyStreamInfo
          ? s.bitrate.bitsPerSecond ~/ 1000
          : 128;
      q = '${kbps}kbps';
    } else if (s is MuxedStreamInfo) {
      q = s.qualityLabel;
    } else if (s is VideoOnlyStreamInfo) {
      q = '${s.qualityLabel} بدون صوت';
    } else {
      q = 'فيديو';
    }
    final String ext = s.container.name;
    final String p = await uniquePath(dir, '${safeName(v.title)} [$q]', ext);
    tasks.insert(
      0,
      Task(
        id: newId(),
        title: v.title,
        url: s.url.toString(),
        path: p,
        part: '$p.part',
        quality: q,
        ext: ext,
        thumb: v.thumb,
        videoId: v.id,
        itag: s.tag,
        audio: audio,
        total: s.size.totalBytes,
      ),
    );
    save();
    pump();
    notifyListeners();
    if (!silent) {
      snack(
        'بدأ التنزيل: ${v.title}',
        ic: Icons.download_rounded,
        col: C.cyan,
        act: 'عرض',
        onAct: () => tabIdx.value = 2,
      );
    }
  }

  // اختيار زوج (فيديو بلا صوت + صوت) بنفس الحاوية ليُدمجا بدون إعادة ترميز
  List<StreamInfo>? mergePair(YtBundle b, {int maxH = 100000}) {
    for (final String c in ['mp4', 'webm']) {
      final List<VideoOnlyStreamInfo> vs = b.videoOnly
          .where(
            (x) => x.container.name == c && x.videoResolution.height <= maxH,
          )
          .toList();
      final List<AudioOnlyStreamInfo> au = b.audio
          .where((x) => x.container.name == c)
          .toList();
      if (vs.isEmpty || au.isEmpty) continue;
      VideoOnlyStreamInfo pick = vs.first;
      if (c == 'mp4') {
        for (final VideoOnlyStreamInfo x in vs) {
          if (x.videoCodec.contains('avc1')) {
            pick = x;
            break;
          }
        }
      }
      return [pick, au.first];
    }
    return null;
  }

  AudioOnlyStreamInfo? audioFor(YtBundle b, VideoOnlyStreamInfo v) {
    for (final AudioOnlyStreamInfo a in b.audio) {
      if (a.container.name == v.container.name) return a;
    }
    return null;
  }

  Future<void> enqueueYtMerged(
    YtBundle b,
    VideoOnlyStreamInfo vo,
    AudioOnlyStreamInfo a, {
    bool silent = false,
  }) async {
    final YtMeta v = b.video;
    final String q = '${vo.qualityLabel} + صوت';
    final String ext = vo.container.name;
    final String p = await uniquePath(dir, '${safeName(v.title)} [$q]', ext);
    tasks.insert(
      0,
      Task(
        id: newId(),
        title: v.title,
        url: vo.url.toString(),
        path: p,
        part: '$p.part',
        quality: q,
        ext: ext,
        thumb: v.thumb,
        videoId: v.id,
        itag: vo.tag,
        audioItag: a.tag,
        audio: false,
        total: vo.size.totalBytes + a.size.totalBytes,
      ),
    );
    save();
    pump();
    notifyListeners();
    if (!silent) {
      snack(
        'بدأ التنزيل (فيديو + صوت): ${v.title}',
        ic: Icons.download_rounded,
        col: C.cyan,
        act: 'عرض',
        onAct: () => tabIdx.value = 2,
      );
    }
  }

  Future<void> enqueueDirect({
    required String title,
    required String url,
    String? referer,
    String ext = 'mp4',
  }) async {
    final String p = await uniquePath(dir, safeName(title), ext);
    tasks.insert(
      0,
      Task(
        id: newId(),
        title: title,
        url: url,
        path: p,
        part: '$p.part',
        quality: ext.toUpperCase(),
        ext: ext,
        referer: referer,
      ),
    );
    save();
    pump();
    notifyListeners();
    snack(
      'أُضيف للتنزيلات: $title',
      ic: Icons.download_rounded,
      col: C.cyan,
      act: 'عرض',
      onAct: () => tabIdx.value = 2,
    );
  }

  Future<void> enqueueHls({
    required String title,
    required HlsInfo info,
    String? referer,
    String q = 'HLS',
  }) async {
    final String p = await uniquePath(dir, '${safeName(title)} [$q]', info.ext);
    tasks.insert(
      0,
      Task(
        id: newId(),
        title: title,
        url: info.url,
        path: p,
        part: '$p.part',
        quality: q,
        ext: info.ext,
        referer: referer,
        hls: true,
        segCount: info.segments,
      ),
    );
    save();
    pump();
    notifyListeners();
    snack(
      'بدأ تنزيل البث (${info.segments} مقطع)',
      ic: Icons.download_rounded,
      col: C.cyan,
      act: 'عرض',
      onAct: () => tabIdx.value = 2,
    );
  }

  // إنستغرام: نجرب ثلاثة مصادر للمنشورات العامة
  Future<String?> instagramVideo(String url) async {
    final RegExpMatch? m = RegExp(
      r'instagram\.com/(?:p|reel|reels|tv)/([A-Za-z0-9_-]+)',
    ).firstMatch(url);
    if (m == null) return null;
    final String code = m.group(1)!;
    final List<String> sources = [
      'https://www.instagram.com/p/$code/embed/captioned/',
      'https://www.instagram.com/reel/$code/embed/',
      'https://www.instagram.com/p/$code/',
    ];
    final List<RegExp> patterns = [
      RegExp(r'"video_url"\s*:\s*"([^"]+)"'),
      RegExp(r'"contentUrl"\s*:\s*"([^"]+)"'),
      RegExp(r'property="og:video(?::secure_url)?"\s+content="([^"]+)"'),
      RegExp(r'content="([^"]+)"\s+property="og:video"'),
    ];
    for (final String src in sources) {
      try {
        final Response<String> r = await dio.get<String>(
          src,
          options: Options(
            responseType: ResponseType.plain,
            headers: {
              'User-Agent': uaDesktop,
              'Accept-Language': 'en-US,en;q=0.9',
            },
            receiveTimeout: const Duration(seconds: 20),
            validateStatus: (s) => s != null && s < 500,
          ),
        );
        final String html = r.data ?? '';
        for (final RegExp p in patterns) {
          final RegExpMatch? mm = p.firstMatch(html);
          if (mm != null) {
            String v = mm.group(1)!;
            v = v
                .replaceAll(r'\u0026', '&')
                .replaceAll(r'\/', '/')
                .replaceAll('&amp;', '&')
                .replaceAll(r'\u003D', '=');
            if (v.startsWith('http')) return v;
          }
        }
      } catch (_) {}
    }
    return null;
  }

  Future<void> smartHandle(
    String text, {
    bool forceBrowser = false,
    bool useServer = true,
  }) async {
    text = text.trim();
    if (text.isEmpty) return;
    final String url =
        RegExp(
          r'https?://[^\s]+',
          caseSensitive: false,
        ).firstMatch(text)?.group(0) ??
        text;

    if (!forceBrowser && url.contains('instagram.com')) {
      snack(
        'جارٍ التقاط فيديو إنستغرام…',
        ic: Icons.hourglass_top_rounded,
        col: C.cyan,
      );
      final String? v = await instagramVideo(url);
      if (v != null) {
        await enqueueDirect(
          title: 'Instagram ${DateTime.now().millisecondsSinceEpoch}',
          url: v,
          referer: 'https://www.instagram.com/',
          ext: 'mp4',
        );
        return;
      }
      snack(
        'تعذر الالتقاط (قد يكون خاصًا) — جرّب المتصفح',
        ic: Icons.info_rounded,
        col: C.amber,
        act: botName.trim().isEmpty ? null : 'البوت',
        onAct: () => unawaited(telegramSend(url)),
      );
    }

    final String? id = VideoId.parseVideoId(url);
    if (id != null && !forceBrowser) {
      await quickDownload(id);
      return;
    }

    if (!forceBrowser && mediaRe.hasMatch(url)) {
      if (url.toLowerCase().contains('.m3u8')) {
        await downloadSniffedHls(Detected(url, 'فيديو مباشر', url));
      } else {
        String ext = 'mp4';
        if (url.toLowerCase().contains('.webm')) ext = 'webm';
        if (url.toLowerCase().contains('.m4a')) ext = 'm4a';
        await enqueueDirect(title: Uri.parse(url).host, url: url, ext: ext);
      }
      return;
    }

    if (useServer &&
        !forceBrowser &&
        apiUrl.trim().isNotEmpty &&
        RegExp(r'^https?://', caseSensitive: false).hasMatch(url)) {
      if (await serverDownload(url)) return;
    }

    if (RegExp(r'^https?://', caseSensitive: false).hasMatch(url)) {
      if (web != null) {
        tabIdx.value = 1;
        unawaited(web!.loadRequest(Uri.parse(url)));
      } else {
        pendingUrl = url;
        tabIdx.value = 1;
      }
      return;
    }

    unawaited(search(text));
  }

  // طريقة الخادم: يرسل الرابط إلى خادمك (نفس محرك البوت) ويستلم رابط ملف مباشر
  // المتوقع من الخادم:  {"url": "رابط مباشر أو مسار نسبي", "title": "...", "ext": "mp4"}
  Future<bool> serverDownload(String url) async {
    if (apiUrl.trim().isEmpty) {
      snack(
        'أضف رابط الخادم من الإعدادات',
        ic: Icons.info_rounded,
        col: C.amber,
      );
      return false;
    }
    snack(
      'جارٍ الطلب من الخادم…',
      ic: Icons.hourglass_top_rounded,
      col: C.cyan,
    );
    try {
      final Response<dynamic> r = await dio.post<dynamic>(
        apiUrl.trim(),
        data: {'url': url},
        options: Options(
          contentType: 'application/json',
          responseType: ResponseType.json,
          receiveTimeout: const Duration(seconds: 120),
          headers: {
            if (apiKey.trim().isNotEmpty)
              'Authorization': 'Bearer ${apiKey.trim()}',
          },
        ),
      );
      dynamic d = r.data;
      if (d is String) d = jsonDecode(d);
      final Map<String, dynamic> j = Map<String, dynamic>.from(d as Map);
      final String? raw = (j['url'] ?? j['download_url'])?.toString();
      if (raw == null || raw.isEmpty)
        throw (j['error'] ?? 'الخادم لم يُرجع رابطًا').toString();
      final String link = Uri.parse(apiUrl.trim()).resolve(raw).toString();
      final String ext = (j['ext'] ?? 'mp4').toString();
      final String title = (j['title'] ?? Uri.parse(link).host).toString();
      await enqueueDirect(
        title: title,
        url: link,
        referer: j['referer']?.toString(),
        ext: ext,
      );
      return true;
    } catch (e) {
      snack('الخادم: ${errText(e)}', ic: Icons.error_rounded, col: C.red);
      return false;
    }
  }

  // طريقة بوت تلكرام: ينسخ الرابط ويفتح محادثة البوت لتلصقه فيه
  Future<void> telegramSend(String url) async {
    final String b = botName.trim();
    if (b.isEmpty) {
      snack('أضف اسم البوت من الإعدادات', ic: Icons.info_rounded, col: C.amber);
      return;
    }
    await Clipboard.setData(ClipboardData(text: url));
    snack('نُسخ الرابط — الصقه في البوت', ic: Icons.send_rounded, col: C.cyan);
    try {
      final bool ok = await launchUrl(
        Uri.parse('tg://resolve?domain=$b'),
        mode: LaunchMode.externalApplication,
      );
      if (!ok) throw 'x';
    } catch (_) {
      try {
        await launchUrl(
          Uri.parse('https://t.me/$b'),
          mode: LaunchMode.externalApplication,
        );
      } catch (_) {
        snack('تعذر فتح تلكرام', ic: Icons.error_rounded, col: C.red);
      }
    }
  }

  Future<void> downloadVia(String method, String text) async {
    text = text.trim();
    final String url =
        RegExp(
          r'https?://[^\s]+',
          caseSensitive: false,
        ).firstMatch(text)?.group(0) ??
        text;
    switch (method) {
      case 'builtin':
        await smartHandle(url, useServer: false);
        break;
      case 'server':
        await serverDownload(url);
        break;
      case 'telegram':
        await telegramSend(url);
        break;
      case 'browser':
        await smartHandle(url, forceBrowser: true);
        break;
      default:
        await smartHandle(url);
    }
  }

  Future<void> downloadSniffedHls(Detected d) async {
    try {
      HlsInfo info = await resolveHls(d.url, d.page);
      String q = 'HLS';
      if (info.master) {
        if (info.variants.isEmpty) throw 'لا توجد جودات متاحة';
        q = info.variants.first.label;
        info = await resolveHls(info.variants.first.url, d.page);
      }
      if (info.encrypted) throw 'البث محمي بالتشفير';
      if (info.live) throw 'بث مباشر غير مدعوم';
      final String title = d.title.isEmpty ? Uri.parse(d.url).host : d.title;
      await enqueueHls(title: title, info: info, referer: d.page, q: q);
    } catch (e) {
      snack(errText(e), ic: Icons.error_rounded, col: C.red);
    }
  }

  Future<String> fetchText(String url, String? ref) async {
    final Response<String> r = await dio.get<String>(
      url,
      options: Options(
        responseType: ResponseType.plain,
        headers: {if (ref != null) 'Referer': ref},
        receiveTimeout: const Duration(seconds: 30),
      ),
    );
    return r.data ?? '';
  }

  Future<HlsInfo> resolveHls(String url, String? ref) async {
    final String t = await fetchText(url, ref);
    if (!t.contains('#EXTM3U')) throw 'ليست قائمة تشغيل صالحة';
    final Uri base = Uri.parse(url);
    String rs(String u) => base.resolve(u.trim()).toString();

    if (t.contains('#EXT-X-STREAM-INF')) {
      final List<String> lines = t.split('\n').map((l) => l.trim()).toList();
      final List<HlsVariant> vs = [];
      for (int i = 0; i < lines.length; i++) {
        if (!lines[i].startsWith('#EXT-X-STREAM-INF')) continue;
        final int bw =
            int.tryParse(
              RegExp(r'BANDWIDTH=(\d+)').firstMatch(lines[i])?.group(1) ?? '',
            ) ??
            0;
        final String? res = RegExp(r'RESOLUTION=([\dx]+)')
            .firstMatch(lines[i])
            ?.group(1);
        int j = i + 1;
        while (j < lines.length &&
            (lines[j].isEmpty || lines[j].startsWith('#'))) {
          j++;
        }
        if (j < lines.length) {
          final String label = res != null
              ? '${res.split('x').last}p'
              : '${bw ~/ 1000}k';
          vs.add(HlsVariant(rs(lines[j]), label, bw));
        }
      }
      vs.sort((a, b) => b.bandwidth.compareTo(a.bandwidth));
      return HlsInfo(
        master: true,
        encrypted: false,
        live: false,
        variants: vs,
        init: null,
        segments: 0,
        ext: 'ts',
        url: url,
      );
    }

    final bool enc = t.contains('#EXT-X-KEY') && !t.contains('METHOD=NONE');
    final bool live = !t.contains('#EXT-X-ENDLIST');
    String? init;
    int n = 0;
    bool fmp4 = false;
    for (final String raw in t.split('\n')) {
      final String l = raw.trim();
      if (l.startsWith('#EXT-X-MAP')) {
        final String? u = RegExp(r'URI="([^"]+)"').firstMatch(l)?.group(1);
        if (u != null) {
          init = rs(u);
          fmp4 = true;
        }
      } else if (l.isNotEmpty && !l.startsWith('#')) {
        n++;
        if (l.contains('.m4s') || l.contains('.mp4')) fmp4 = true;
      }
    }
    return HlsInfo(
      master: false,
      encrypted: enc,
      live: live,
      variants: const [],
      init: init,
      segments: n,
      ext: fmp4 ? 'mp4' : 'ts',
      url: url,
    );
  }

  void pump() {
    int slots = concurrent - tasks.where((t) => t.running).length;
    for (final Task t in tasks) {
      if (slots <= 0) break;
      if (t.state == TS.queued) {
        slots--;
        t.token = CancelToken();
        t.pauseRequested = false;
        t.error = null;
        t.state = TS.running;
        t.lastTick = t.received;
        unawaited(runTask(t));
      }
    }
    notifyListeners();
  }

  Future<void> refreshYtUrl(Task t) async {
    _manifests.remove(t.videoId);
    await fetchManifest(t.videoId!);
  }

  Future<void> runTask(Task t) async {
    try {
      if (t.hls) {
        await runHls(t);
      } else if (t.videoId != null && t.audioItag != null) {
        await runYtMerge(t);
      } else if (t.videoId != null) {
        await runYt(t);
      } else {
        await runDirect(t);
      }
      String target = t.path;
      if (await File(target).exists()) {
        final int dot = t.path.lastIndexOf('.');
        target = await uniquePath(
          dir,
          t.path.substring(dir.length + 1, dot),
          t.ext,
        );
      }
      await File(t.part).rename(target);
      t.path = target;
      t.state = TS.done;
      t.finished = DateTime.now();
      if (t.total <= 0 || t.audioItag != null)
        t.total = await File(target).length();
      t.received = t.total;
      unawaited(HapticFeedback.mediumImpact());
      snack(
        'اكتمل: ${t.title}',
        act: 'تشغيل',
        onAct: () => openPlayer(path: t.path, title: t.title, audio: t.audio),
      );
    } catch (e) {
      if (t.removed) return;
      final bool cancelled =
          t.pauseRequested ||
          e == 'pause' ||
          (e is DioException && e.type == DioExceptionType.cancel);
      if (cancelled) {
        t.state = TS.paused;
      } else {
        t.state = TS.failed;
        t.error = errText(e);
      }
    }
    t.speed = 0;
    save();
    notifyListeners();
    pump();
  }

  // تنزيل يوتيوب عبر streamsClient (يضبط الترويسات والتقطيع بنفسه)
  Future<void> runYt(Task t) async {
    final StreamManifest m = await fetchManifest(t.videoId!);
    final List<StreamInfo> all = <StreamInfo>[
      ...m.muxed,
      ...m.audioOnly,
      ...m.videoOnly,
    ];
    StreamInfo? s;
    for (final StreamInfo x in all) {
      if (x.tag == t.itag) {
        s = x;
        break;
      }
    }
    if (s == null) throw 'هذه الصيغة لم تعد متاحة، أعد التنزيل';
    final File part = File(t.part);
    if (await part.exists()) await part.delete();
    t.received = 0;
    t.lastTick = 0;
    t.total = s.size.totalBytes;
    final RandomAccessFile raf = await part.open(mode: FileMode.write);
    try {
      await for (final List<int> ch in yt.videos.streamsClient.get(s)) {
        if (t.pauseRequested || t.removed) throw 'pause';
        await raf.writeFrom(ch);
        t.received += ch.length;
      }
    } finally {
      await raf.close();
    }
  }

  Future<void> saveStream(Task t, StreamInfo s, String path) async {
    final File f = File(path);
    if (await f.exists()) await f.delete();
    final RandomAccessFile raf = await f.open(mode: FileMode.write);
    try {
      await for (final List<int> ch in yt.videos.streamsClient.get(s)) {
        if (t.pauseRequested || t.removed) throw 'pause';
        await raf.writeFrom(ch);
        t.received += ch.length;
      }
    } finally {
      await raf.close();
    }
  }

  // تنزيل الفيديو والصوت منفصلين ثم دمجهما في ملف واحد بـ FFmpeg (بدون إعادة ترميز)
  Future<void> runYtMerge(Task t) async {
    final StreamManifest m = await fetchManifest(t.videoId!);
    VideoOnlyStreamInfo? vs;
    AudioOnlyStreamInfo? au;
    for (final VideoOnlyStreamInfo x in m.videoOnly) {
      if (x.tag == t.itag) vs = x;
    }
    for (final AudioOnlyStreamInfo x in m.audioOnly) {
      if (x.tag == t.audioItag) au = x;
    }
    if (vs == null || au == null) throw 'هذه الصيغة لم تعد متاحة، أعد التنزيل';
    final String vp = '$dir/tmp_${t.id}.v.part';
    final String ap = '$dir/tmp_${t.id}.a.part';
    t.received = 0;
    t.lastTick = 0;
    t.total = vs.size.totalBytes + au.size.totalBytes;
    try {
      await saveStream(t, vs, vp);
      await saveStream(t, au, ap);
      final File out = File(t.part);
      if (await out.exists()) await out.delete();
      final session = await fk.FFmpegKit.execute(
        '-y -i "$vp" -i "$ap" -map 0:v:0 -map 1:a:0 -c copy -f ${t.ext} "${t.part}"',
      );
      final rc = await session.getReturnCode();
      if (!fk.ReturnCode.isSuccess(rc)) throw 'فشل دمج الصوت مع الفيديو';
    } finally {
      for (final String x in [vp, ap]) {
        final File f = File(x);
        if (await f.exists()) await f.delete().catchError((_) => f);
      }
    }
  }

  Future<void> runDirect(Task t) async {
    final File part = File(t.part);
    int have = await part.exists() ? await part.length() : 0;
    int attempt = 0;
    while (true) {
      if (t.pauseRequested || t.removed) throw 'pause';
      try {
        final Response<ResponseBody> res = await dio.get<ResponseBody>(
          t.url,
          cancelToken: t.token,
          options: Options(
            responseType: ResponseType.stream,
            headers: {
              'User-Agent': uaDesktop,
              if (t.referer != null) 'Referer': t.referer!,
              if (have > 0) 'Range': 'bytes=$have-',
            },
            validateStatus: (s) => s != null && s >= 200 && s < 400,
          ),
        );
        if (have > 0 && res.statusCode != 206) {
          have = 0;
          if (await part.exists()) await part.delete();
        }
        final int cl =
            int.tryParse(res.headers.value('content-length') ?? '') ?? -1;
        if (res.statusCode == 206) {
          final String cr = res.headers.value('content-range') ?? '';
          final int? tot = int.tryParse(cr.split('/').last);
          if (tot != null && tot > 0) {
            t.total = tot;
          } else if (cl > 0) {
            t.total = cl + have;
          }
        } else if (cl > 0) {
          t.total = cl;
        }
        t.received = have;
        t.lastTick = have;
        final RandomAccessFile raf = await part.open(mode: FileMode.append);
        try {
          await for (final List<int> ch in res.data!.stream) {
            if (t.pauseRequested || t.removed) {
              t.token?.cancel();
              throw 'pause';
            }
            await raf.writeFrom(ch);
            t.received += ch.length;
          }
        } finally {
          await raf.close();
        }
        return;
      } on DioException catch (e) {
        if (e.type == DioExceptionType.cancel || t.pauseRequested || t.removed)
          rethrow;
        if (e.response?.statusCode == 403 &&
            t.videoId != null &&
            !t.refreshed) {
          t.refreshed = true;
          await refreshYtUrl(t);
          have = await part.exists() ? await part.length() : 0;
          continue;
        }
        attempt++;
        if (attempt > 3) rethrow;
        await Future<void>.delayed(Duration(seconds: attempt));
        have = await part.exists() ? await part.length() : 0;
      }
    }
  }

  Future<void> runHls(Task t) async {
    final HlsInfo info = await resolveHls(t.url, t.referer);
    if (info.master) throw 'رابط رئيسي غير صالح';
    if (info.encrypted) throw 'البث محمي بالتشفير';
    if (info.live) throw 'بث مباشر غير مدعوم';

    final String tx = await fetchText(t.url, t.referer);
    final Uri base = Uri.parse(t.url);
    final List<String> segs = [];
    for (final String raw in tx.split('\n')) {
      final String l = raw.trim();
      if (l.isNotEmpty && !l.startsWith('#'))
        segs.add(base.resolve(l).toString());
    }
    t.segCount = segs.length;
    final File part = File(t.part);
    if (t.segIndex > 0 && !await part.exists()) t.segIndex = 0;
    if (t.segIndex == 0) {
      if (await part.exists()) await part.delete();
      t.received = 0;
      if (info.init != null) {
        final Response<List<int>> r = await dio.get<List<int>>(
          info.init!,
          cancelToken: t.token,
          options: Options(
            responseType: ResponseType.bytes,
            headers: {if (t.referer != null) 'Referer': t.referer!},
          ),
        );
        await part.writeAsBytes(r.data!);
        t.received += r.data!.length;
      }
    }
    t.lastTick = t.received;
    final RandomAccessFile raf = await part.open(mode: FileMode.append);
    try {
      for (int i = t.segIndex; i < segs.length; i++) {
        if (t.pauseRequested || t.removed) throw 'pause';
        final Response<List<int>> r = await dio.get<List<int>>(
          segs[i],
          cancelToken: t.token,
          options: Options(
            responseType: ResponseType.bytes,
            headers: {if (t.referer != null) 'Referer': t.referer!},
            receiveTimeout: const Duration(seconds: 45),
          ),
        );
        await raf.writeFrom(r.data!);
        t.received += r.data!.length;
        t.segIndex = i + 1;
      }
    } finally {
      await raf.close();
    }
    t.total = t.received;
  }

  void pause(Task t) {
    if (t.state == TS.queued) {
      t.state = TS.paused;
    } else if (t.running) {
      t.pauseRequested = true;
      t.state = TS.paused;
      t.token?.cancel();
    }
    t.speed = 0;
    save();
    notifyListeners();
    pump();
  }

  void resume(Task t) {
    if (t.state == TS.paused || t.state == TS.failed) {
      t.error = null;
      t.state = TS.queued;
      save();
      pump();
    }
  }

  void retry(Task t) {
    t.refreshed = false;
    resume(t);
  }

  void pauseAll() {
    for (final Task t in active) {
      pause(t);
    }
  }

  void resumeAll() {
    for (final Task t in tasks) {
      if (t.state == TS.paused) t.state = TS.queued;
    }
    save();
    pump();
  }

  void cancel(Task t) {
    t.removed = true;
    t.pauseRequested = true;
    t.token?.cancel();
    tasks.remove(t);
    unawaited(() async {
      for (final String x in [
        t.part,
        '$dir/tmp_${t.id}.v.part',
        '$dir/tmp_${t.id}.a.part',
      ]) {
        final File p = File(x);
        if (await p.exists()) {
          await p.delete().catchError((_) => p);
        }
      }
    }());
    save();
    notifyListeners();
    pump();
    snack(
      'أُلغي وحُذف الملف المؤقت',
      ic: Icons.delete_sweep_rounded,
      col: C.amber,
    );
  }

  void deleteWithUndo(Task t) {
    final int i = tasks.indexOf(t);
    tasks.remove(t);
    save();
    notifyListeners();
    bool undone = false;
    final Timer timer = Timer(const Duration(seconds: 5), () {
      if (undone) return;
      unawaited(
        File(t.path).exists().then((e) {
          if (e) {
            unawaited(File(t.path).delete().catchError((_) => File(t.path)));
          }
        }),
      );
    });
    snack(
      'حُذف: ${t.title}',
      ic: Icons.delete_rounded,
      col: C.amber,
      act: 'تراجع',
      onAct: () {
        undone = true;
        timer.cancel();
        tasks.insert(math.min(math.max(0, i), tasks.length), t);
        save();
        notifyListeners();
      },
    );
  }

  Future<void> clearCompleted() async {
    for (final Task t in completed) {
      tasks.remove(t);
      final File f = File(t.path);
      if (await f.exists()) {
        await f.delete().catchError((_) => f);
      }
    }
    save();
    notifyListeners();
  }

  Future<bool> rename(Task t, String name) async {
    name = safeName(name);
    if (name.isEmpty) return false;
    final String np = await uniquePath(dir, name, t.ext);
    final File o = File(t.path);
    if (await o.exists()) await o.rename(np);
    t.path = np;
    t.part = '$np.part';
    t.title = name;
    save();
    notifyListeners();
    return true;
  }

  Future<List<int>> cleanParts() async {
    int n = 0, b = 0;
    final Set<String> owned = {for (final Task t in tasks) t.part};
    try {
      await for (final FileSystemEntity e in Directory(dir).list()) {
        if (e is File && e.path.endsWith('.part') && !owned.contains(e.path)) {
          b += await e.length();
          await e.delete().catchError((_) => e);
          n++;
        }
      }
    } catch (_) {}
    return [n, b];
  }
}

final Store store = Store();

// ───────────────────────── ودجت مشتركة ─────────────────────────

Widget chip(String t, Color c) {
  return Container(
    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
    decoration: BoxDecoration(
      color: op(c, .14),
      borderRadius: BorderRadius.circular(8),
      border: Border.all(color: op(c, .4)),
    ),
    child: Text(
      t,
      style: TextStyle(color: c, fontSize: 10.5, fontWeight: FontWeight.w800),
    ),
  );
}

Widget gradButton(
  String label,
  IconData ic,
  VoidCallback? onTap, {
  List<Color> colors = C.fire,
}) {
  return GestureDetector(
    onTap: onTap,
    child: Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(vertical: 13),
      decoration: BoxDecoration(
        gradient: grad(colors),
        borderRadius: BorderRadius.circular(14),
        boxShadow: [BoxShadow(color: op(colors.first, .35), blurRadius: 14)],
      ),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(ic, color: Colors.white, size: 20),
          const SizedBox(width: 8),
          Text(
            label,
            style: const TextStyle(
              color: Colors.white,
              fontWeight: FontWeight.w900,
              fontSize: 14,
            ),
          ),
        ],
      ),
    ),
  );
}

Widget circleBtn(
  IconData ic,
  List<Color> colors,
  double size,
  VoidCallback? onTap,
) {
  return GestureDetector(
    onTap: onTap,
    child: Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        gradient: grad(colors),
        boxShadow: [BoxShadow(color: op(colors.first, .4), blurRadius: 8)],
      ),
      child: Icon(ic, size: size * .52, color: Colors.white),
    ),
  );
}

Widget ghostBtn(IconData ic, Color c, VoidCallback onTap) {
  return GestureDetector(
    onTap: onTap,
    child: Container(
      width: 32,
      height: 32,
      decoration: dec(color: op(c, .1), r: 10, border: op(c, .35)),
      child: Icon(ic, color: c, size: 17),
    ),
  );
}

Widget emptyState(
  IconData ic,
  String title,
  String sub, {
  String? act,
  VoidCallback? onAct,
}) {
  return Center(
    child: Padding(
      padding: const EdgeInsets.all(30),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 88,
            height: 88,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              gradient: LinearGradient(
                colors: [op(C.violet, .25), op(C.red, .2)],
              ),
              border: Border.all(color: C.line),
            ),
            child: Icon(ic, size: 40, color: C.violet),
          ),
          const SizedBox(height: 16),
          Text(
            title,
            style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w900),
          ),
          const SizedBox(height: 6),
          Text(
            sub,
            textAlign: TextAlign.center,
            style: const TextStyle(color: C.dim, fontSize: 13, height: 1.8),
          ),
          if (act != null) ...[
            const SizedBox(height: 16),
            SizedBox(
              width: 220,
              child: gradButton(act, Icons.explore_rounded, onAct),
            ),
          ],
        ],
      ),
    ),
  );
}

Widget sectionTitle(String t) {
  return Padding(
    padding: const EdgeInsets.fromLTRB(2, 16, 2, 10),
    child: Row(
      children: [
        Container(
          width: 4,
          height: 18,
          decoration: BoxDecoration(
            gradient: const LinearGradient(
              colors: C.fire,
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
            ),
            borderRadius: BorderRadius.circular(9),
          ),
        ),
        const SizedBox(width: 8),
        Text(
          t,
          style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w900),
        ),
      ],
    ),
  );
}

Future<T?> appSheet<T>(BuildContext c, WidgetBuilder b) {
  return showModalBottomSheet<T>(
    context: c,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: Colors.transparent,
    barrierColor: const Color(0xB3050710),
    builder: (x) {
      return Padding(
        padding: EdgeInsets.only(bottom: MediaQuery.of(x).viewInsets.bottom),
        child: Container(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.of(x).size.height * .86,
          ),
          decoration: const BoxDecoration(
            color: C.surface,
            borderRadius: BorderRadius.vertical(top: Radius.circular(26)),
            border: Border.fromBorderSide(BorderSide(color: C.line)),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const SizedBox(height: 10),
              Container(
                width: 44,
                height: 4,
                decoration: BoxDecoration(
                  color: C.line,
                  borderRadius: BorderRadius.circular(9),
                ),
              ),
              Flexible(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.fromLTRB(20, 14, 20, 26),
                  child: b(x),
                ),
              ),
            ],
          ),
        ),
      );
    },
  );
}

Widget progressBar(double frac, {List<Color> colors = C.fire, double h = 7}) {
  return ClipRRect(
    borderRadius: BorderRadius.circular(9),
    child: Container(
      height: h,
      color: op(C.line, .5),
      child: frac < 0
          ? Container(color: op(C.amber, .5))
          : TweenAnimationBuilder<double>(
              tween: Tween<double>(
                begin: 0,
                end: frac.clamp(0.0, 1.0).toDouble(),
              ),
              duration: const Duration(milliseconds: 400),
              builder: (_, v, __) {
                return Align(
                  alignment: Alignment.centerLeft,
                  child: FractionallySizedBox(
                    widthFactor: v.clamp(0.004, 1.0).toDouble(),
                    child: Container(
                      decoration: BoxDecoration(
                        gradient: grad(colors),
                        borderRadius: BorderRadius.circular(9),
                      ),
                    ),
                  ),
                );
              },
            ),
    ),
  );
}

Widget taskThumb(Task t, {int w = 360}) {
  if (!t.audio && t.thumb != null) {
    return Image.network(
      t.thumb!,
      fit: BoxFit.cover,
      cacheWidth: w,
      errorBuilder: (_, __, ___) => thumbFallback(t),
    );
  }
  return thumbFallback(t);
}

Widget thumbFallback(Task t) {
  return Container(
    decoration: BoxDecoration(
      gradient: LinearGradient(
        colors: t.audio
            ? [op(C.violet, .5), op(C.cyan, .3)]
            : [op(C.red, .4), op(C.orange, .25)],
      ),
    ),
    child: Icon(
      t.audio ? Icons.music_note_rounded : Icons.movie_rounded,
      color: Colors.white,
      size: 26,
    ),
  );
}

Widget qualityTile(
  IconData ic,
  List<Color> col,
  String title,
  String sub,
  VoidCallback onTap,
) {
  return Padding(
    padding: const EdgeInsets.only(bottom: 9),
    child: Material(
      color: C.card,
      borderRadius: BorderRadius.circular(14),
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          decoration: dec(color: C.card, r: 14),
          child: Row(
            children: [
              Icon(ic, color: col.first, size: 22),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: const TextStyle(
                        fontWeight: FontWeight.w800,
                        fontSize: 13,
                      ),
                    ),
                    Text(
                      sub,
                      style: const TextStyle(color: C.dim, fontSize: 11),
                    ),
                  ],
                ),
              ),
              circleBtn(Icons.download_rounded, col, 30, onTap),
            ],
          ),
        ),
      ),
    ),
  );
}

// ───────────────────────── الجذر ─────────────────────────

class Root extends StatefulWidget {
  const Root({super.key});
  @override
  State<Root> createState() => _RootState();
}

class _RootState extends State<Root> {
  int index = 0;

  @override
  void initState() {
    super.initState();
    tabIdx.addListener(onTab);
  }

  void onTab() {
    if (mounted) setState(() => index = tabIdx.value);
  }

  @override
  void dispose() {
    tabIdx.removeListener(onTab);
    super.dispose();
  }

  Future<void> onPop(bool didPop, Object? result) async {
    if (didPop) return;
    if (index == 1 && store.web != null) {
      final bool can = await store.web!.canGoBack();
      if (can) {
        unawaited(store.web!.goBack());
        return;
      }
    }
    if (index != 0) {
      setState(() => index = 0);
      tabIdx.value = 0;
      return;
    }
    unawaited(SystemNavigator.pop());
  }

  @override
  Widget build(BuildContext context) {
    const List<IconData> icons = [
      Icons.explore_rounded,
      Icons.public_rounded,
      Icons.download_rounded,
      Icons.video_library_rounded,
    ];
    const List<String> labels = ['استكشاف', 'المتصفح', 'التنزيلات', 'مكتبتي'];

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: onPop,
      child: Scaffold(
        extendBody: true,
        body: IndexedStack(
          index: index,
          children: const [
            HomePage(),
            BrowserPage(),
            DownloadsPage(),
            LibraryPage(),
          ],
        ),
        bottomNavigationBar: ListenableBuilder(
          listenable: store,
          builder: (_, __) {
            return SafeArea(
              top: false,
              child: Container(
                margin: const EdgeInsets.fromLTRB(14, 0, 14, 10),
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
                decoration: BoxDecoration(
                  color: op(C.card, .96),
                  borderRadius: BorderRadius.circular(24),
                  border: Border.all(color: C.line),
                  boxShadow: [
                    BoxShadow(
                      color: op(Colors.black, .5),
                      blurRadius: 20,
                      offset: const Offset(0, 6),
                    ),
                  ],
                ),
                child: Row(
                  children: List.generate(4, (k) {
                    final bool on = k == index;
                    final int badge = k == 2 ? store.badge : 0;
                    return Expanded(
                      child: GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onTap: () {
                          setState(() => index = k);
                          tabIdx.value = k;
                        },
                        child: AnimatedContainer(
                          duration: const Duration(milliseconds: 240),
                          padding: const EdgeInsets.symmetric(vertical: 7),
                          decoration: BoxDecoration(
                            gradient: on
                                ? LinearGradient(
                                    colors: [op(C.red, .22), op(C.violet, .18)],
                                  )
                                : null,
                            borderRadius: BorderRadius.circular(16),
                            border: on
                                ? Border.all(color: op(C.red, .4))
                                : null,
                          ),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Stack(
                                clipBehavior: Clip.none,
                                children: [
                                  ShaderMask(
                                    shaderCallback: (b) => LinearGradient(
                                      colors: on ? C.fire : [C.dim, C.dim],
                                    ).createShader(b),
                                    child: Icon(
                                      icons[k],
                                      size: 22,
                                      color: Colors.white,
                                    ),
                                  ),
                                  if (badge > 0)
                                    Positioned(
                                      top: -5,
                                      right: -9,
                                      child: Container(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 5,
                                          vertical: 1,
                                        ),
                                        decoration: BoxDecoration(
                                          color: C.green,
                                          borderRadius: BorderRadius.circular(
                                            9,
                                          ),
                                        ),
                                        child: Text(
                                          '$badge',
                                          style: const TextStyle(
                                            fontSize: 9,
                                            fontWeight: FontWeight.w900,
                                            color: Color(0xFF06281E),
                                          ),
                                        ),
                                      ),
                                    ),
                                ],
                              ),
                              const SizedBox(height: 3),
                              Text(
                                labels[k],
                                style: TextStyle(
                                  fontSize: 10,
                                  fontWeight: on
                                      ? FontWeight.w900
                                      : FontWeight.w600,
                                  color: on ? C.text : C.dim,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    );
                  }),
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}

// ───────────────────────── الاستكشاف ─────────────────────────

class HomePage extends StatefulWidget {
  const HomePage({super.key});
  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  final TextEditingController ctrl = TextEditingController();

  @override
  void dispose() {
    ctrl.dispose();
    super.dispose();
  }

  void submit(String q) {
    q = q.trim();
    if (q.isEmpty) return;
    if (q.contains('instagram.com') || RegExp(r'^https?://').hasMatch(q)) {
      unawaited(store.smartHandle(q));
      return;
    }
    final String? id = VideoId.parseVideoId(q);
    if (id != null) {
      openQuality(context, id);
    } else {
      unawaited(store.search(q));
    }
  }

  Future<void> paste() async {
    final ClipboardData? d = await Clipboard.getData('text/plain');
    final String t = d?.text?.trim() ?? '';
    if (t.isEmpty) {
      snack(
        'الحافظة فارغة — انسخ رابط فيديو أولًا',
        ic: Icons.content_paste_rounded,
        col: C.amber,
      );
      return;
    }
    await store.smartHandle(t);
  }

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      bottom: false,
      child: ListenableBuilder(
        listenable: store,
        builder: (_, __) {
          final bool searching = store.query != null;
          return CustomScrollView(
            slivers: [
              SliverToBoxAdapter(child: header()),
              SliverToBoxAdapter(child: searchField()),
              if (!searching && store.history.isNotEmpty)
                SliverToBoxAdapter(child: historyRow()),
              if (!searching) SliverToBoxAdapter(child: catsRow()),
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: Row(
                    children: [
                      Expanded(
                        child: sectionTitle(
                          searching
                              ? 'نتائج «${store.query}»'
                              : '${cats[store.catIndex].emoji} ${cats[store.catIndex].name}',
                        ),
                      ),
                      if (searching)
                        GestureDetector(
                          onTap: () {
                            ctrl.clear();
                            store.clearSearch();
                          },
                          child: chip('عودة ✕', C.cyan),
                        ),
                    ],
                  ),
                ),
              ),
              feedGrid(searching),
              const SliverToBoxAdapter(child: SizedBox(height: 120)),
            ],
          );
        },
      ),
    );
  }

  Widget header() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 4),
      child: Row(
        children: [
          Container(
            width: 44,
            height: 44,
            decoration: BoxDecoration(
              gradient: grad(C.fire),
              borderRadius: BorderRadius.circular(14),
              boxShadow: [BoxShadow(color: op(C.red, .45), blurRadius: 14)],
            ),
            child: const Icon(
              Icons.bolt_rounded,
              color: Colors.white,
              size: 26,
            ),
          ),
          const SizedBox(width: 12),
          const Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'لـقـطـة',
                  style: TextStyle(
                    fontSize: 23,
                    fontWeight: FontWeight.w900,
                    height: 1.1,
                  ),
                ),
                Text(
                  'يوتيوب · إنستغرام · أي موقع',
                  style: TextStyle(color: C.dim, fontSize: 11),
                ),
              ],
            ),
          ),
          IconButton(
            onPressed: paste,
            icon: const Icon(Icons.content_paste_go_rounded, color: C.cyan),
          ),
          IconButton(
            onPressed: () async {
              final ClipboardData? d = await Clipboard.getData('text/plain');
              final String t = d?.text?.trim() ?? '';
              showMethods(t.startsWith('http') ? t : '');
            },
            icon: const Icon(Icons.alt_route_rounded, color: C.amber),
          ),
          IconButton(
            onPressed: () => appSheet(context, (_) => const SettingsSheet()),
            icon: const Icon(Icons.tune_rounded, color: C.violet),
          ),
        ],
      ),
    );
  }

  Widget searchField() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
      child: Container(
        decoration: dec(color: C.card, r: 16),
        child: TextField(
          controller: ctrl,
          onSubmitted: submit,
          textInputAction: TextInputAction.search,
          style: const TextStyle(fontSize: 14),
          decoration: const InputDecoration(
            hintText: 'ابحث أو الصق رابط يوتيوب / إنستغرام…',
            hintStyle: TextStyle(color: C.dim, fontSize: 12.5),
            prefixIcon: Icon(Icons.search_rounded, color: C.red),
            border: InputBorder.none,
            contentPadding: EdgeInsets.symmetric(vertical: 14),
          ),
        ),
      ),
    );
  }

  Widget historyRow() {
    return SizedBox(
      height: 38,
      child: ListView(
        padding: const EdgeInsets.symmetric(horizontal: 16),
        scrollDirection: Axis.horizontal,
        children: [
          GestureDetector(
            onTap: store.clearHistory,
            child: Container(
              margin: const EdgeInsets.only(left: 6),
              padding: const EdgeInsets.symmetric(horizontal: 10),
              alignment: Alignment.center,
              decoration: dec(
                color: op(C.red, .12),
                r: 10,
                border: op(C.red, .3),
              ),
              child: const Icon(
                Icons.delete_sweep_rounded,
                color: C.red,
                size: 15,
              ),
            ),
          ),
          for (final String h in store.history)
            GestureDetector(
              onTap: () {
                ctrl.text = h;
                unawaited(store.search(h));
              },
              child: Container(
                margin: const EdgeInsets.only(left: 6),
                padding: const EdgeInsets.symmetric(horizontal: 12),
                alignment: Alignment.center,
                decoration: dec(color: C.card, r: 10),
                child: Text(
                  h,
                  style: const TextStyle(fontSize: 11, color: C.dim),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget catsRow() {
    return SizedBox(
      height: 44,
      child: ListView.separated(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
        scrollDirection: Axis.horizontal,
        itemCount: cats.length,
        separatorBuilder: (_, __) => const SizedBox(width: 8),
        itemBuilder: (_, k) {
          final bool on = k == store.catIndex;
          return GestureDetector(
            onTap: () => store.loadFeed(k),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 14),
              alignment: Alignment.center,
              decoration: BoxDecoration(
                gradient: on ? grad(C.fire) : null,
                color: on ? null : C.surface,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: on ? Colors.transparent : C.line),
              ),
              child: Text(
                '${cats[k].emoji} ${cats[k].name}',
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w800,
                  color: on ? Colors.white : C.dim,
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  Widget feedGrid(bool searching) {
    final bool loading = searching ? store.searchLoading : store.feedLoading;
    final String? error = searching ? store.searchError : store.feedError;
    final List<VideoItem> items = searching ? store.results : store.feed;
    final double w = MediaQuery.of(context).size.width;
    final int cols = w > 900 ? 4 : (w > 620 ? 3 : 2);
    final SliverGridDelegateWithFixedCrossAxisCount gd =
        SliverGridDelegateWithFixedCrossAxisCount(
          crossAxisCount: cols,
          childAspectRatio: .78,
          crossAxisSpacing: 12,
          mainAxisSpacing: 12,
        );

    if (loading) {
      return const SliverFillRemaining(
        child: Center(child: CircularProgressIndicator(color: C.red)),
      );
    }
    if (error != null) {
      return SliverFillRemaining(
        hasScrollBody: false,
        child: emptyState(
          Icons.wifi_off_rounded,
          'تعذر الجلب',
          error,
          act: 'إعادة المحاولة',
          onAct: () => searching
              ? store.search(store.query!)
              : store.loadFeed(store.catIndex, force: true),
        ),
      );
    }
    if (items.isEmpty) {
      return const SliverFillRemaining(
        hasScrollBody: false,
        child: Center(
          child: Text('لا نتائج', style: TextStyle(color: C.dim)),
        ),
      );
    }
    return SliverPadding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      sliver: SliverGrid(
        gridDelegate: gd,
        delegate: SliverChildBuilderDelegate(
          (_, k) => VideoCard(items[k]),
          childCount: items.length,
        ),
      ),
    );
  }
}

class VideoCard extends StatelessWidget {
  final VideoItem v;
  const VideoCard(this.v, {super.key});

  @override
  Widget build(BuildContext context) {
    return Material(
      color: C.surface,
      borderRadius: BorderRadius.circular(18),
      child: InkWell(
        borderRadius: BorderRadius.circular(18),
        onTap: () => openQuality(context, v.id),
        child: Container(
          decoration: dec(r: 18),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              AspectRatio(
                aspectRatio: 16 / 9,
                child: ClipRRect(
                  borderRadius: const BorderRadius.vertical(
                    top: Radius.circular(17),
                  ),
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      Image.network(
                        v.thumb,
                        fit: BoxFit.cover,
                        cacheWidth: 360,
                        errorBuilder: (_, __, ___) => Container(
                          color: C.card,
                          child: const Icon(Icons.movie_rounded, color: C.dim),
                        ),
                      ),
                      Positioned(
                        bottom: 5,
                        left: 5,
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 6,
                            vertical: 2,
                          ),
                          decoration: BoxDecoration(
                            color: op(Colors.black, .7),
                            borderRadius: BorderRadius.circular(6),
                          ),
                          child: Text(
                            fDur(v.duration),
                            style: const TextStyle(
                              fontSize: 10,
                              fontWeight: FontWeight.w800,
                              color: Colors.white,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(10, 8, 10, 8),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SizedBox(
                      height: 36,
                      child: Text(
                        v.title,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w800,
                          height: 1.4,
                        ),
                      ),
                    ),
                    const SizedBox(height: 4),
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            v.author,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(color: C.dim, fontSize: 10),
                          ),
                        ),
                        ListenableBuilder(
                          listenable: store,
                          builder: (_, __) {
                            if (store.busy.contains(v.id)) {
                              return const SizedBox(
                                width: 26,
                                height: 26,
                                child: Padding(
                                  padding: EdgeInsets.all(4),
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2.2,
                                    color: C.red,
                                  ),
                                ),
                              );
                            }
                            return circleBtn(
                              Icons.download_rounded,
                              C.fire,
                              26,
                              () => store.quickDownload(v.id),
                            );
                          },
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

void openQuality(BuildContext c, String id) =>
    appSheet(c, (_) => QualitySheet(id));

class QualitySheet extends StatefulWidget {
  final String id;
  const QualitySheet(this.id, {super.key});
  @override
  State<QualitySheet> createState() => _QualitySheetState();
}

class _QualitySheetState extends State<QualitySheet> {
  late Future<YtBundle> future = store.bundle(widget.id);

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<YtBundle>(
      future: future,
      builder: (_, s) {
        if (s.connectionState != ConnectionState.done) {
          return const Padding(
            padding: EdgeInsets.all(30),
            child: Center(child: CircularProgressIndicator(color: C.red)),
          );
        }
        if (s.hasError) {
          return emptyState(
            Icons.error_rounded,
            'خطأ',
            errText(s.error!),
            act: 'إعادة',
            onAct: () => setState(() => future = store.bundle(widget.id)),
          );
        }
        final YtBundle b = s.data!;
        final YtMeta v = b.video;
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(12),
                  child: SizedBox(
                    width: 110,
                    height: 64,
                    child: Image.network(
                      v.thumb,
                      fit: BoxFit.cover,
                      cacheWidth: 320,
                      errorBuilder: (_, __, ___) => Container(color: C.card),
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        v.title,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w900,
                          height: 1.4,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        '${v.author} • ${fDur(v.duration)}',
                        style: const TextStyle(color: C.dim, fontSize: 11),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            gradButton('تنزيل سريع بأفضل جودة', Icons.bolt_rounded, () {
              Navigator.pop(context);
              unawaited(store.quickDownload(v.id));
            }),
            sectionTitle('فيديو + صوت'),
            if (b.muxed.isEmpty)
              const Text(
                'لا توجد جودات مدمجة.',
                style: TextStyle(color: C.dim, fontSize: 12),
              ),
            for (final MuxedStreamInfo m in b.muxed)
              qualityTile(
                Icons.videocam_rounded,
                C.fire,
                '${m.qualityLabel} • ${m.container.name.toUpperCase()}',
                fSize(m.size.totalBytes),
                () {
                  Navigator.pop(context);
                  unawaited(store.enqueueYt(b, m, audio: false));
                },
              ),
            if (b.videoOnly.isNotEmpty)
              sectionTitle('جودات أعلى (فيديو + صوت بالدمج)'),
            for (final VideoOnlyStreamInfo vo
                in b.videoOnly
                    .where((x) => store.audioFor(b, x) != null)
                    .take(6))
              qualityTile(
                Icons.hd_rounded,
                C.mint,
                '${vo.qualityLabel} + صوت • ${vo.container.name.toUpperCase()}',
                fSize(
                  vo.size.totalBytes + store.audioFor(b, vo)!.size.totalBytes,
                ),
                () {
                  Navigator.pop(context);
                  unawaited(
                    store.enqueueYtMerged(b, vo, store.audioFor(b, vo)!),
                  );
                },
              ),
            sectionTitle('صوت فقط'),
            for (final AudioOnlyStreamInfo a in b.audio.take(2))
              qualityTile(
                Icons.graphic_eq_rounded,
                C.neon,
                '${a.bitrate.bitsPerSecond ~/ 1000}kbps • ${a.container.name.toUpperCase()}',
                fSize(a.size.totalBytes),
                () {
                  Navigator.pop(context);
                  unawaited(store.enqueueYt(b, a, audio: true));
                },
              ),
          ],
        );
      },
    );
  }
}

// ───────────────────────── المتصفح ─────────────────────────

const String sniffJs = r'''
(function(){
  if (window.__lq) return; window.__lq = 1;
  var seen = {};
  function rep(u){
    try {
      u = new URL(u, location.href).href;
      if (u.indexOf('http') !== 0 || seen[u]) return;
      if (!/\.(m3u8|mp4|webm|mov|m4v|m4a)(\?|#|$)/i.test(u) &&
          u.indexOf('videoplayback') < 0 && u.indexOf('googlevideo') < 0) return;
      seen[u] = 1;
      Lq.postMessage(JSON.stringify({url:u, title:document.title, page:location.href}));
    } catch(e){}
  }
  var oo = XMLHttpRequest.prototype.open;
  XMLHttpRequest.prototype.open = function(m,u){ rep(u); return oo.apply(this, arguments); };
  var of = window.fetch;
  if (of) window.fetch = function(i){ try { rep(typeof i === 'string' ? i : i.url); } catch(e){} return of.apply(this, arguments); };
  function scan(){
    try {
      performance.getEntriesByType('resource').forEach(function(e){ rep(e.name); });
      document.querySelectorAll('video, source').forEach(function(v){
        if (v.src) rep(v.src);
        if (v.currentSrc) rep(v.currentSrc);
      });
      document.querySelectorAll('meta[property="og:video"],meta[property="og:video:secure_url"],meta[property="og:video:url"]').forEach(function(m){
        var c = m.getAttribute('content'); if (c) rep(c);
      });
    } catch(e){}
  }
  setInterval(scan, 1500); scan();
})();
''';

class BrowserPage extends StatefulWidget {
  const BrowserPage({super.key});
  @override
  State<BrowserPage> createState() => _BrowserPageState();
}

class _BrowserPageState extends State<BrowserPage> {
  WebViewController? controller;
  final TextEditingController urlCtrl = TextEditingController();
  String? current, ytId;
  int progress = 100;
  final List<Detected> detections = [];

  bool get supported => Platform.isAndroid || Platform.isIOS;

  static const List<List<dynamic>> links = [
    [
      'يوتيوب',
      'https://m.youtube.com',
      Icons.play_circle_fill_rounded,
      [Color(0xFFFF0033), Color(0xFFB3001B)],
    ],
    [
      'إنستغرام',
      'https://www.instagram.com',
      Icons.camera_alt_rounded,
      [Color(0xFFF58529), Color(0xFFDD2A7B)],
    ],
    [
      'فيسبوك',
      'https://m.facebook.com',
      Icons.facebook_rounded,
      [Color(0xFF1877F2), Color(0xFF0B4FBF)],
    ],
    [
      'تيك توك',
      'https://www.tiktok.com',
      Icons.music_note_rounded,
      [Color(0xFF25F4EE), Color(0xFFFE2C55)],
    ],
    [
      'إكس',
      'https://x.com',
      Icons.tag_rounded,
      [Color(0xFF444444), Color(0xFF000000)],
    ],
    [
      'ديلي موشن',
      'https://www.dailymotion.com',
      Icons.ondemand_video_rounded,
      [Color(0xFF0066DC), Color(0xFF003C8F)],
    ],
  ];

  @override
  void initState() {
    super.initState();
    if (!supported) return;
    try {
      controller = WebViewController()
        ..setJavaScriptMode(JavaScriptMode.unrestricted)
        ..setBackgroundColor(C.bg)
        ..setUserAgent(uaMobile)
        ..addJavaScriptChannel('Lq', onMessageReceived: onSniff)
        ..setNavigationDelegate(
          NavigationDelegate(
            onPageStarted: (u) {
              setState(() {
                detections.clear();
                current = u;
                ytId = VideoId.parseVideoId(u);
                urlCtrl.text = u;
              });
            },
            onProgress: (p) {
              if (mounted) setState(() => progress = p);
            },
            onUrlChange: (x) {
              final String u = x.url ?? '';
              if (mounted) {
                setState(() {
                  current = u;
                  ytId = VideoId.parseVideoId(u);
                  urlCtrl.text = u;
                });
              }
            },
            onPageFinished: (_) {
              unawaited(
                controller?.runJavaScript(sniffJs) ?? Future<void>.value(),
              );
              if (mounted) setState(() => progress = 100);
            },
          ),
        );
      store.web = controller;
      if (store.pendingUrl != null) {
        final String u = store.pendingUrl!;
        store.pendingUrl = null;
        unawaited(controller!.loadRequest(Uri.parse(u)));
      }
    } catch (_) {
      controller = null;
    }
  }

  void onSniff(JavaScriptMessage m) {
    try {
      final Map<String, dynamic> j =
          jsonDecode(m.message) as Map<String, dynamic>;
      final Detected d = Detected(
        j['url'] as String? ?? '',
        j['title'] as String? ?? 'فيديو',
        j['page'] as String? ?? '',
      );
      if (d.url.isEmpty) return;
      if (detections.any((x) => x.url == d.url)) return;
      final bool isYtStream =
          d.url.contains('googlevideo') || d.url.contains('videoplayback');
      if (isYtStream && ytId != null) return;
      setState(() {
        detections.insert(0, d);
        if (detections.length > 25) detections.removeLast();
      });
    } catch (_) {}
  }

  void load(String input) {
    String u = input.trim();
    if (u.isEmpty) return;
    if (u.contains('instagram.com') || !supported) {
      unawaited(store.smartHandle(u));
      return;
    }
    if (!RegExp(r'^https?://').hasMatch(u)) {
      if (u.contains('.') && !u.contains(' ')) {
        u = 'https://$u';
      } else {
        u = 'https://www.google.com/search?q=${Uri.encodeComponent(u)}';
      }
    }
    setState(() => current = u);
    unawaited(controller?.loadRequest(Uri.parse(u)) ?? Future<void>.value());
  }

  void goHome() {
    setState(() {
      current = null;
      ytId = null;
      detections.clear();
      urlCtrl.clear();
    });
    unawaited(
      controller?.loadRequest(Uri.parse('about:blank')) ?? Future<void>.value(),
    );
  }

  void downloadBest(List<Detected> list) {
    if (ytId != null) {
      unawaited(store.quickDownload(ytId!));
      return;
    }
    if (list.isEmpty) return;
    Detected d = list.first;
    for (final x in list) {
      if (x.kind != 'HLS') {
        d = x;
        break;
      }
    }
    if (d.kind == 'HLS') {
      unawaited(store.downloadSniffedHls(d));
    } else {
      String ext = 'mp4';
      if (d.kind == 'WEBM') ext = 'webm';
      if (d.kind == 'M4A') ext = 'm4a';
      unawaited(
        store.enqueueDirect(
          title: d.title.isEmpty ? Uri.parse(d.url).host : d.title,
          url: d.url,
          referer: d.page,
          ext: ext,
        ),
      );
    }
  }

  @override
  void dispose() {
    urlCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!supported || controller == null) return fallbackView();

    final bool hasHls = detections.any((d) => d.kind == 'HLS');
    final List<Detected> list = detections
        .where((d) => !(hasHls && d.kind == 'TS'))
        .toList();
    final bool showPill = ytId != null || list.isNotEmpty;

    return SafeArea(
      bottom: false,
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(10, 8, 10, 6),
            child: Row(
              children: [
                IconButton(
                  onPressed: () async {
                    if (await controller!.canGoBack())
                      unawaited(controller!.goBack());
                  },
                  icon: const Icon(
                    Icons.arrow_back_rounded,
                    color: C.dim,
                    size: 20,
                  ),
                ),
                Expanded(
                  child: Container(
                    height: 40,
                    decoration: dec(color: C.card, r: 12),
                    child: Directionality(
                      textDirection: TextDirection.ltr,
                      child: TextField(
                        controller: urlCtrl,
                        onSubmitted: load,
                        style: const TextStyle(fontSize: 12),
                        decoration: const InputDecoration(
                          hintText: 'رابط أو بحث…',
                          hintStyle: TextStyle(color: C.dim, fontSize: 12),
                          border: InputBorder.none,
                          contentPadding: EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 10,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
                IconButton(
                  onPressed: () => controller?.reload(),
                  icon: const Icon(
                    Icons.refresh_rounded,
                    color: C.dim,
                    size: 20,
                  ),
                ),
                IconButton(
                  onPressed: goHome,
                  icon: const Icon(Icons.home_rounded, color: C.dim, size: 20),
                ),
              ],
            ),
          ),
          if (progress < 100)
            Directionality(
              textDirection: TextDirection.ltr,
              child: progressBar(progress / 100, colors: C.neon, h: 2.5),
            ),
          Expanded(
            child: Stack(
              children: [
                Positioned.fill(child: WebViewWidget(controller: controller!)),
                if (current == null) Positioned.fill(child: quickLinks()),
                Positioned(
                  bottom: 110,
                  left: 0,
                  right: 0,
                  child: AnimatedSlide(
                    offset: showPill ? Offset.zero : const Offset(0, 1.6),
                    duration: const Duration(milliseconds: 300),
                    curve: Curves.easeOutBack,
                    child: Center(
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 6,
                          vertical: 6,
                        ),
                        decoration: BoxDecoration(
                          gradient: grad(ytId != null ? C.fire : C.neon),
                          borderRadius: BorderRadius.circular(99),
                          boxShadow: [
                            BoxShadow(color: op(C.red, .4), blurRadius: 18),
                          ],
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            GestureDetector(
                              onTap: () => downloadBest(list),
                              child: Padding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 14,
                                  vertical: 7,
                                ),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    const Icon(
                                      Icons.bolt_rounded,
                                      color: Colors.white,
                                      size: 20,
                                    ),
                                    const SizedBox(width: 6),
                                    Text(
                                      ytId != null
                                          ? 'تنزيل سريع'
                                          : 'تنزيل (${list.length})',
                                      style: const TextStyle(
                                        color: Colors.white,
                                        fontWeight: FontWeight.w900,
                                        fontSize: 13,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                            if (ytId == null && list.isNotEmpty)
                              GestureDetector(
                                onTap: () => appSheet(
                                  context,
                                  (_) => DetectedSheet(list),
                                ),
                                child: Container(
                                  width: 32,
                                  height: 32,
                                  decoration: BoxDecoration(
                                    color: op(Colors.white, .2),
                                    shape: BoxShape.circle,
                                  ),
                                  child: const Icon(
                                    Icons.list_rounded,
                                    color: Colors.white,
                                    size: 18,
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget quickLinks() {
    return Container(
      color: C.bg,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(18, 20, 18, 120),
        children: [
          const Text(
            'تصفّح أي موقع 🌐',
            style: TextStyle(fontSize: 21, fontWeight: FontWeight.w900),
          ),
          const SizedBox(height: 6),
          const Text(
            'شغّل الفيديو ليُكتشف تلقائيًا.\nإنستغرام: الصق رابط المنشور أو الريل في الشريط بالأعلى ليُنزّل مباشرة.',
            style: TextStyle(color: C.dim, fontSize: 12.5, height: 1.8),
          ),
          const SizedBox(height: 18),
          GridView.count(
            crossAxisCount: 3,
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            mainAxisSpacing: 12,
            crossAxisSpacing: 10,
            childAspectRatio: .95,
            children: [
              for (final List<dynamic> l in links)
                GestureDetector(
                  onTap: () => load(l[1] as String),
                  child: Column(
                    children: [
                      Container(
                        width: 52,
                        height: 52,
                        decoration: BoxDecoration(
                          gradient: grad(l[3] as List<Color>),
                          borderRadius: BorderRadius.circular(16),
                        ),
                        child: Icon(
                          l[2] as IconData,
                          color: Colors.white,
                          size: 25,
                        ),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        l[0] as String,
                        style: const TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ],
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }

  Widget fallbackView() {
    return SafeArea(
      child: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(24, 30, 24, 120),
          child: Column(
            children: [
              const Icon(Icons.public_rounded, color: C.violet, size: 60),
              const SizedBox(height: 14),
              const Text(
                'الصق رابط فيديو',
                style: TextStyle(fontSize: 18, fontWeight: FontWeight.w900),
              ),
              const SizedBox(height: 6),
              const Text(
                'المتصفح المدمج يعمل على أندرويد و iOS.\nهنا: الصق رابط يوتيوب أو إنستغرام للتنزيل مباشرة.',
                textAlign: TextAlign.center,
                style: TextStyle(color: C.dim, fontSize: 12.5, height: 1.8),
              ),
              const SizedBox(height: 16),
              Container(
                decoration: dec(color: C.card, r: 14),
                child: TextField(
                  controller: urlCtrl,
                  onSubmitted: load,
                  decoration: const InputDecoration(
                    hintText: 'الصق الرابط…',
                    hintStyle: TextStyle(color: C.dim),
                    prefixIcon: Icon(Icons.link_rounded, color: C.cyan),
                    border: InputBorder.none,
                    contentPadding: EdgeInsets.symmetric(vertical: 14),
                  ),
                ),
              ),
              const SizedBox(height: 12),
              gradButton(
                'تنزيل / فتح',
                Icons.download_rounded,
                () => load(urlCtrl.text),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class DetectedSheet extends StatelessWidget {
  final List<Detected> items;
  const DetectedSheet(this.items, {super.key});

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'الفيديوهات المكتشفة (${items.length})',
          style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w900),
        ),
        const SizedBox(height: 12),
        for (final Detected d in items)
          Padding(
            padding: const EdgeInsets.only(bottom: 9),
            child: Material(
              color: C.card,
              borderRadius: BorderRadius.circular(13),
              child: InkWell(
                borderRadius: BorderRadius.circular(13),
                onTap: () {
                  Navigator.pop(context);
                  if (d.kind == 'HLS') {
                    appSheet(context, (_) => HlsSheet(d.url, d.title, d.page));
                  } else {
                    String ext = 'mp4';
                    if (d.kind == 'WEBM') ext = 'webm';
                    if (d.kind == 'M4A') ext = 'm4a';
                    unawaited(
                      store.enqueueDirect(
                        title: d.title.isEmpty
                            ? Uri.parse(d.url).host
                            : d.title,
                        url: d.url,
                        referer: d.page,
                        ext: ext,
                      ),
                    );
                  }
                },
                child: Container(
                  padding: const EdgeInsets.all(11),
                  decoration: dec(color: C.card, r: 13),
                  child: Row(
                    children: [
                      chip(d.kind, d.kind == 'HLS' ? C.amber : C.cyan),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          d.title.isEmpty ? d.url : d.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                      const Icon(
                        Icons.download_rounded,
                        color: C.red,
                        size: 19,
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }
}

class HlsSheet extends StatefulWidget {
  final String url, title;
  final String? page;
  const HlsSheet(this.url, this.title, this.page, {super.key});
  @override
  State<HlsSheet> createState() => _HlsSheetState();
}

class _HlsSheetState extends State<HlsSheet> {
  late String target = widget.url;
  late String quality = 'HLS';
  late Future<HlsInfo> future = store.resolveHls(target, widget.page);

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<HlsInfo>(
      future: future,
      builder: (_, s) {
        if (s.connectionState != ConnectionState.done) {
          return const Padding(
            padding: EdgeInsets.all(30),
            child: Center(child: CircularProgressIndicator(color: C.red)),
          );
        }
        if (s.hasError) {
          return emptyState(
            Icons.error_rounded,
            'خطأ',
            errText(s.error!),
            act: 'إعادة',
            onAct: () =>
                setState(() => future = store.resolveHls(target, widget.page)),
          );
        }
        final HlsInfo i = s.data!;
        if (i.master) {
          return Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'جودات البث',
                style: TextStyle(fontSize: 15, fontWeight: FontWeight.w900),
              ),
              const SizedBox(height: 10),
              for (final HlsVariant v in i.variants)
                qualityTile(
                  Icons.layers_rounded,
                  C.mint,
                  '${v.label} • HLS',
                  '${v.bandwidth ~/ 1000}k',
                  () {
                    setState(() {
                      target = v.url;
                      quality = v.label;
                      future = store.resolveHls(v.url, widget.page);
                    });
                  },
                ),
            ],
          );
        }
        if (i.encrypted)
          return emptyState(
            Icons.lock_rounded,
            'محتوى محمي',
            'هذا البث مشفّر ولا يمكن تنزيله.',
          );
        if (i.live)
          return emptyState(
            Icons.sensors_rounded,
            'بث مباشر',
            'التنزيل متاح للفيديوهات المسجلة فقط.',
          );
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              widget.title,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w900),
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                chip(quality, C.amber),
                const SizedBox(width: 8),
                chip('${i.segments} مقطع', C.cyan),
                const SizedBox(width: 8),
                chip(i.ext.toUpperCase(), C.violet),
              ],
            ),
            const SizedBox(height: 14),
            gradButton('تنزيل الآن', Icons.download_rounded, () {
              Navigator.pop(context);
              unawaited(
                store.enqueueHls(
                  title: widget.title,
                  info: i,
                  referer: widget.page,
                  q: quality,
                ),
              );
            }),
          ],
        );
      },
    );
  }
}

// ───────────────────────── التنزيلات ─────────────────────────

class DownloadsPage extends StatelessWidget {
  const DownloadsPage({super.key});

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      bottom: false,
      child: ListenableBuilder(
        listenable: store,
        builder: (_, __) {
          final List<Task> a = store.active;
          final List<Task> d = store.completed;
          if (a.isEmpty && d.isEmpty) {
            return emptyState(
              Icons.download_for_offline_rounded,
              'لا تنزيلات بعد',
              'ابحث أو الصق رابطًا واضغط تنزيل.',
              act: 'استكشف',
              onAct: () => tabIdx.value = 0,
            );
          }
          final bool anyRunning = a.any(
            (t) => t.running || t.state == TS.queued,
          );
          final bool anyPaused = a.any((t) => t.state == TS.paused);
          return ListView(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 120),
            children: [
              Row(
                children: [
                  const Expanded(
                    child: Text(
                      'التنزيلات',
                      style: TextStyle(
                        fontSize: 23,
                        fontWeight: FontWeight.w900,
                      ),
                    ),
                  ),
                  if (store.totalSpeed > 0)
                    chip('⚡ ${fSpeed(store.totalSpeed)}', C.green),
                  const SizedBox(width: 8),
                  if (anyRunning)
                    IconButton(
                      onPressed: store.pauseAll,
                      icon: const Icon(
                        Icons.pause_circle_outline_rounded,
                        color: C.amber,
                      ),
                    )
                  else if (anyPaused)
                    IconButton(
                      onPressed: store.resumeAll,
                      icon: const Icon(
                        Icons.play_circle_outline_rounded,
                        color: C.green,
                      ),
                    ),
                ],
              ),
              if (a.isNotEmpty) sectionTitle('نشطة'),
              for (final Task t in a) TaskCard(t),
              if (d.isNotEmpty) sectionTitle('مكتملة (${d.length})'),
              for (final Task t in d)
                Dismissible(
                  key: ValueKey<String>('d${t.id}'),
                  direction: DismissDirection.horizontal,
                  background: Container(
                    margin: const EdgeInsets.only(bottom: 10),
                    alignment: Alignment.center,
                    decoration: dec(color: op(C.red, .15), r: 16),
                    child: const Icon(Icons.delete_rounded, color: C.red),
                  ),
                  onDismissed: (_) => store.deleteWithUndo(t),
                  child: TaskCard(t),
                ),
            ],
          );
        },
      ),
    );
  }
}

class TaskCard extends StatelessWidget {
  final Task t;
  const TaskCard(this.t, {super.key});

  @override
  Widget build(BuildContext context) {
    final String label = tsLabel[t.state] ?? '';
    final Color col = tsColor[t.state] ?? C.dim;
    final String stats = t.hls
        ? 'مقطع ${t.segIndex}/${t.segCount}'
        : '${fSize(t.received)}${t.total > 0 ? ' / ${fSize(t.total)}' : ''}';

    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.all(12),
      decoration: dec(r: 18, border: t.running ? op(C.red, .35) : null),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(11),
                child: SizedBox(
                  width: 48,
                  height: 48,
                  child: taskThumb(t, w: 120),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      t.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontWeight: FontWeight.w800,
                        fontSize: 13,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Wrap(
                      spacing: 6,
                      children: [chip(t.quality, C.violet), chip(label, col)],
                    ),
                  ],
                ),
              ),
              if (t.isDone) ...[
                circleBtn(
                  Icons.play_arrow_rounded,
                  C.mint,
                  34,
                  () =>
                      openPlayer(path: t.path, title: t.title, audio: t.audio),
                ),
                const SizedBox(width: 5),
                ghostBtn(
                  Icons.open_in_new_rounded,
                  C.cyan,
                  () => openExt(t.path),
                ),
                const SizedBox(width: 5),
                ghostBtn(
                  Icons.delete_outline_rounded,
                  C.red,
                  () => store.deleteWithUndo(t),
                ),
              ] else if (t.state == TS.failed) ...[
                ghostBtn(Icons.refresh_rounded, C.cyan, () => store.retry(t)),
                const SizedBox(width: 5),
                ghostBtn(Icons.close_rounded, C.red, () => store.cancel(t)),
              ] else ...[
                circleBtn(
                  t.running || t.state == TS.queued
                      ? Icons.pause_rounded
                      : Icons.play_arrow_rounded,
                  t.running || t.state == TS.queued
                      ? [C.amber, C.orange]
                      : C.mint,
                  34,
                  () => t.running || t.state == TS.queued
                      ? store.pause(t)
                      : store.resume(t),
                ),
                const SizedBox(width: 5),
                ghostBtn(Icons.close_rounded, C.red, () => store.cancel(t)),
              ],
            ],
          ),
          if (!t.isDone) ...[
            const SizedBox(height: 10),
            Directionality(
              textDirection: TextDirection.ltr,
              child: progressBar(
                t.state == TS.failed ? 0 : t.frac,
                colors: t.state == TS.paused ? [C.amber, C.orange] : C.fire,
              ),
            ),
            const SizedBox(height: 6),
            Directionality(
              textDirection: TextDirection.ltr,
              child: Row(
                children: [
                  Text(
                    stats,
                    style: const TextStyle(color: C.dim, fontSize: 11),
                  ),
                  const Spacer(),
                  if (t.running)
                    Text(
                      fSpeed(t.speed),
                      style: const TextStyle(
                        color: C.green,
                        fontSize: 11,
                        fontWeight: FontWeight.w800,
                      ),
                    )
                  else if (t.state == TS.failed && t.error != null)
                    Flexible(
                      child: Text(
                        t.error!,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(color: C.red, fontSize: 11),
                      ),
                    ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }
}

// ───────────────────────── المكتبة ─────────────────────────

class LibraryPage extends StatefulWidget {
  const LibraryPage({super.key});
  @override
  State<LibraryPage> createState() => _LibraryPageState();
}

class _LibraryPageState extends State<LibraryPage> {
  String filter = '';

  Future<void> renameFlow(Task t) async {
    final TextEditingController c = TextEditingController(text: t.title);
    final String? name = await showDialog<String>(
      context: context,
      builder: (x) => AlertDialog(
        title: const Text(
          'إعادة تسمية',
          style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800),
        ),
        content: TextField(
          controller: c,
          autofocus: true,
          decoration: const InputDecoration(hintText: 'الاسم الجديد'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(x),
            child: const Text('إلغاء', style: TextStyle(color: C.dim)),
          ),
          TextButton(
            onPressed: () => Navigator.pop(x, c.text.trim()),
            child: const Text('حفظ', style: TextStyle(color: C.green)),
          ),
        ],
      ),
    );
    c.dispose();
    if (name != null && name.isNotEmpty) {
      final bool ok = await store.rename(t, name);
      snack(
        ok ? 'تمت إعادة التسمية' : 'تعذرت إعادة التسمية',
        ic: ok ? Icons.check_circle_rounded : Icons.error_rounded,
        col: ok ? C.green : C.red,
      );
    }
  }

  void itemSheet(Task t) {
    appSheet(context, (c) {
      return Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            t.title,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 15),
          ),
          const SizedBox(height: 4),
          Text(
            '${fSize(t.total)} • ${t.quality} • ${fDate(t.finished ?? t.created)}',
            style: const TextStyle(color: C.dim, fontSize: 11),
          ),
          const SizedBox(height: 12),
          sheetAction(Icons.play_arrow_rounded, C.green, 'تشغيل', () {
            Navigator.pop(c);
            openPlayer(path: t.path, title: t.title, audio: t.audio);
          }),
          sheetAction(
            Icons.drive_file_rename_outline_rounded,
            C.amber,
            'إعادة تسمية',
            () {
              Navigator.pop(c);
              unawaited(renameFlow(t));
            },
          ),
          sheetAction(
            Icons.folder_open_rounded,
            C.violet,
            'فتح بمشغل خارجي',
            () {
              Navigator.pop(c);
              unawaited(openExt(t.path));
            },
          ),
          sheetAction(Icons.copy_rounded, C.cyan, 'نسخ مسار الملف', () {
            Navigator.pop(c);
            unawaited(Clipboard.setData(ClipboardData(text: t.path)));
            snack('نُسخ المسار', ic: Icons.copy_rounded, col: C.cyan);
          }),
          sheetAction(Icons.delete_rounded, C.red, 'حذف (مع تراجع)', () {
            Navigator.pop(c);
            store.deleteWithUndo(t);
          }),
        ],
      );
    });
  }

  Widget sheetAction(IconData i, Color c, String l, VoidCallback onTap) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Material(
        color: C.card,
        borderRadius: BorderRadius.circular(13),
        child: InkWell(
          borderRadius: BorderRadius.circular(13),
          onTap: onTap,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            decoration: dec(color: C.card, r: 13),
            child: Row(
              children: [
                Icon(i, color: c, size: 20),
                const SizedBox(width: 12),
                Text(
                  l,
                  style: const TextStyle(
                    fontWeight: FontWeight.w800,
                    fontSize: 13,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      bottom: false,
      child: ListenableBuilder(
        listenable: store,
        builder: (_, __) {
          final List<Task> all = store.completed;
          final List<Task> items =
              all
                  .where(
                    (t) =>
                        filter.isEmpty ||
                        t.title.toLowerCase().contains(filter.toLowerCase()),
                  )
                  .toList()
                ..sort(
                  (a, b) => (b.finished ?? b.created).compareTo(
                    a.finished ?? a.created,
                  ),
                );
          final int size = all.fold<int>(0, (s, t) => s + math.max(0, t.total));

          return Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
                child: Row(
                  children: [
                    const Expanded(
                      child: Text(
                        'مكتبتي',
                        style: TextStyle(
                          fontSize: 23,
                          fontWeight: FontWeight.w900,
                        ),
                      ),
                    ),
                    chip('${all.length} • ${fSize(size)}', C.green),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
                child: Container(
                  decoration: dec(color: C.card, r: 14),
                  child: TextField(
                    onChanged: (v) => setState(() => filter = v),
                    style: const TextStyle(fontSize: 13),
                    decoration: const InputDecoration(
                      hintText: 'ابحث في مكتبتك…',
                      hintStyle: TextStyle(color: C.dim, fontSize: 12.5),
                      prefixIcon: Icon(
                        Icons.filter_list_rounded,
                        color: C.violet,
                        size: 20,
                      ),
                      border: InputBorder.none,
                      contentPadding: EdgeInsets.symmetric(vertical: 12),
                    ),
                  ),
                ),
              ),
              Expanded(
                child: all.isEmpty
                    ? emptyState(
                        Icons.video_library_rounded,
                        'مكتبتك فارغة',
                        'كل ما يكتمل يظهر هنا ويعمل بلا إنترنت.',
                        act: 'ابدأ التنزيل',
                        onAct: () => tabIdx.value = 0,
                      )
                    : ListView.builder(
                        padding: const EdgeInsets.fromLTRB(16, 8, 16, 120),
                        itemCount: items.length,
                        itemBuilder: (_, k) {
                          final Task t = items[k];
                          return Dismissible(
                            key: ValueKey<String>('l${t.id}'),
                            background: Container(
                              margin: const EdgeInsets.only(bottom: 10),
                              alignment: Alignment.center,
                              decoration: dec(color: op(C.red, .15), r: 16),
                              child: const Icon(
                                Icons.delete_rounded,
                                color: C.red,
                              ),
                            ),
                            onDismissed: (_) => store.deleteWithUndo(t),
                            child: Container(
                              margin: const EdgeInsets.only(bottom: 10),
                              child: Material(
                                color: C.surface,
                                borderRadius: BorderRadius.circular(16),
                                child: InkWell(
                                  borderRadius: BorderRadius.circular(16),
                                  onTap: () => openPlayer(
                                    path: t.path,
                                    title: t.title,
                                    audio: t.audio,
                                  ),
                                  onLongPress: () => itemSheet(t),
                                  child: Container(
                                    padding: const EdgeInsets.all(10),
                                    decoration: dec(r: 16),
                                    child: Row(
                                      children: [
                                        ClipRRect(
                                          borderRadius: BorderRadius.circular(
                                            11,
                                          ),
                                          child: SizedBox(
                                            width: 84,
                                            height: 50,
                                            child: taskThumb(t, w: 200),
                                          ),
                                        ),
                                        const SizedBox(width: 11),
                                        Expanded(
                                          child: Column(
                                            crossAxisAlignment:
                                                CrossAxisAlignment.start,
                                            children: [
                                              Text(
                                                t.title,
                                                maxLines: 1,
                                                overflow: TextOverflow.ellipsis,
                                                style: const TextStyle(
                                                  fontWeight: FontWeight.w800,
                                                  fontSize: 13,
                                                ),
                                              ),
                                              const SizedBox(height: 4),
                                              Text(
                                                '${fSize(t.total)} • ${t.quality}',
                                                style: const TextStyle(
                                                  color: C.dim,
                                                  fontSize: 11,
                                                ),
                                              ),
                                            ],
                                          ),
                                        ),
                                        circleBtn(
                                          Icons.play_arrow_rounded,
                                          C.mint,
                                          32,
                                          () => openPlayer(
                                            path: t.path,
                                            title: t.title,
                                            audio: t.audio,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          );
                        },
                      ),
              ),
            ],
          );
        },
      ),
    );
  }
}

// ───────────────────────── المشغّل ─────────────────────────

class PlayerPage extends StatefulWidget {
  final String? path, url;
  final String title;
  final bool audio;
  const PlayerPage({
    super.key,
    this.path,
    this.url,
    required this.title,
    this.audio = false,
  });
  @override
  State<PlayerPage> createState() => _PlayerPageState();
}

class _PlayerPageState extends State<PlayerPage> {
  VideoPlayerController? c;
  bool ready = false, failed = false, showUi = true;
  double speed = 1;
  Timer? hideTimer;

  @override
  void initState() {
    super.initState();
    unawaited(initPlayer());
  }

  Future<void> initPlayer() async {
    try {
      final VideoPlayerController x = widget.path != null
          ? VideoPlayerController.file(File(widget.path!))
          : VideoPlayerController.networkUrl(Uri.parse(widget.url!));
      c = x;
      await x.initialize();
      x.addListener(tick);
      await x.play();
      if (!mounted) return;
      setState(() => ready = true);
      scheduleHide();
    } catch (_) {
      if (mounted) setState(() => failed = true);
    }
  }

  void tick() {
    if (mounted) setState(() {});
  }

  void scheduleHide() {
    hideTimer?.cancel();
    hideTimer = Timer(const Duration(seconds: 3), () {
      if (mounted && (c?.value.isPlaying ?? false))
        setState(() => showUi = false);
    });
  }

  Future<void> togglePlay() async {
    final VideoPlayerController? x = c;
    if (x == null) return;
    if (x.value.isPlaying) {
      await x.pause();
    } else {
      await x.play();
      scheduleHide();
    }
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    hideTimer?.cancel();
    c?.removeListener(tick);
    unawaited(c?.dispose() ?? Future<void>.value());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final VideoPlayerValue? v = c?.value;
    final Duration dur = v?.duration ?? Duration.zero;
    final Duration pos = v?.position ?? Duration.zero;
    final double maxMs = math.max(1, dur.inMilliseconds).toDouble();
    final double posMs = math.min(pos.inMilliseconds.toDouble(), maxMs);
    final bool isAudioOnly = widget.audio || (v != null && v.aspectRatio <= 0);

    return Scaffold(
      backgroundColor: Colors.black,
      body: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: ready
            ? () {
                setState(() => showUi = !showUi);
                if (showUi) scheduleHide();
              }
            : null,
        child: failed
            ? failView()
            : (!ready
                  ? loadingView()
                  : playerView(v!, pos, dur, posMs, maxMs, isAudioOnly)),
      ),
    );
  }

  Widget loadingView() =>
      const Center(child: CircularProgressIndicator(color: C.red));

  Widget failView() {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(28),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.ondemand_video_rounded, color: C.amber, size: 60),
            const SizedBox(height: 14),
            Text(
              widget.title,
              textAlign: TextAlign.center,
              style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 15),
            ),
            const SizedBox(height: 8),
            const Text(
              'لا يمكن التشغيل داخل التطبيق هنا — افتحه بمشغل خارجي.',
              textAlign: TextAlign.center,
              style: TextStyle(color: C.dim, fontSize: 12.5, height: 1.7),
            ),
            const SizedBox(height: 16),
            if (widget.path != null)
              SizedBox(
                width: 240,
                child: gradButton(
                  'فتح بمشغل خارجي',
                  Icons.open_in_new_rounded,
                  () => openExt(widget.path!),
                  colors: C.neon,
                ),
              ),
            const SizedBox(height: 10),
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('رجوع', style: TextStyle(color: C.dim)),
            ),
          ],
        ),
      ),
    );
  }

  Widget playerView(
    VideoPlayerValue v,
    Duration pos,
    Duration dur,
    double posMs,
    double maxMs,
    bool isAudioOnly,
  ) {
    return Stack(
      children: [
        Center(
          child: isAudioOnly
              ? Container(
                  decoration: const BoxDecoration(
                    gradient: RadialGradient(
                      radius: 1.1,
                      colors: [Color(0xFF1B1440), Colors.black],
                    ),
                  ),
                  child: Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Container(
                          width: 120,
                          height: 120,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            gradient: grad(C.neon),
                            boxShadow: [
                              BoxShadow(
                                color: op(C.violet, .5),
                                blurRadius: 40,
                              ),
                            ],
                          ),
                          child: const Icon(
                            Icons.music_note_rounded,
                            color: Colors.white,
                            size: 56,
                          ),
                        ),
                        const SizedBox(height: 24),
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 30),
                          child: Text(
                            widget.title,
                            textAlign: TextAlign.center,
                            maxLines: 2,
                            style: const TextStyle(
                              fontWeight: FontWeight.w900,
                              fontSize: 15,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                )
              : AspectRatio(aspectRatio: v.aspectRatio, child: VideoPlayer(c!)),
        ),
        AnimatedOpacity(
          opacity: showUi ? 1 : 0,
          duration: const Duration(milliseconds: 250),
          child: IgnorePointer(
            ignoring: !showUi,
            child: Column(
              children: [
                topBar(),
                const Spacer(),
                if (!isAudioOnly) centerControls(),
                const Spacer(),
                bottomBar(pos, dur, posMs, maxMs, isAudioOnly),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget topBar() {
    return Container(
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Colors.black87, Colors.transparent],
        ),
      ),
      child: SafeArea(
        bottom: false,
        child: Row(
          children: [
            IconButton(
              onPressed: () => Navigator.pop(context),
              icon: const Icon(Icons.arrow_back_rounded, color: Colors.white),
            ),
            Expanded(
              child: Text(
                widget.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontWeight: FontWeight.w800,
                  fontSize: 14,
                ),
              ),
            ),
            if (widget.path != null)
              IconButton(
                onPressed: () => openExt(widget.path!),
                icon: const Icon(
                  Icons.open_in_new_rounded,
                  color: Colors.white,
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget centerControls() {
    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        seekBtn(Icons.replay_10_rounded, () {
          unawaited(c!.seekTo(c!.value.position - const Duration(seconds: 10)));
          scheduleHide();
        }),
        const SizedBox(width: 24),
        GestureDetector(
          onTap: togglePlay,
          child: Container(
            width: 66,
            height: 66,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              gradient: grad(C.fire),
              boxShadow: [BoxShadow(color: op(C.red, .5), blurRadius: 24)],
            ),
            child: Icon(
              (c?.value.isPlaying ?? false)
                  ? Icons.pause_rounded
                  : Icons.play_arrow_rounded,
              color: Colors.white,
              size: 36,
            ),
          ),
        ),
        const SizedBox(width: 24),
        seekBtn(Icons.forward_10_rounded, () {
          unawaited(c!.seekTo(c!.value.position + const Duration(seconds: 10)));
          scheduleHide();
        }),
      ],
    );
  }

  Widget seekBtn(IconData i, VoidCallback onTap) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        width: 46,
        height: 46,
        decoration: BoxDecoration(
          color: op(Colors.white, .12),
          shape: BoxShape.circle,
        ),
        child: Icon(i, color: Colors.white, size: 24),
      ),
    );
  }

  Widget bottomBar(
    Duration pos,
    Duration dur,
    double posMs,
    double maxMs,
    bool isAudioOnly,
  ) {
    return Container(
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.bottomCenter,
          end: Alignment.topCenter,
          colors: [Colors.black87, Colors.transparent],
        ),
      ),
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 10),
          child: Directionality(
            textDirection: TextDirection.ltr,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                SliderTheme(
                  data: SliderTheme.of(context).copyWith(
                    trackHeight: 4,
                    activeTrackColor: C.red,
                    inactiveTrackColor: Colors.white24,
                    thumbColor: C.red,
                    thumbShape: const RoundSliderThumbShape(
                      enabledThumbRadius: 7,
                    ),
                  ),
                  child: Slider(
                    value: posMs,
                    max: maxMs,
                    onChanged: (x) {
                      unawaited(
                        c?.seekTo(Duration(milliseconds: x.toInt())) ??
                            Future<void>.value(),
                      );
                      scheduleHide();
                    },
                  ),
                ),
                Row(
                  children: [
                    Text(
                      '${fDur(pos)} / ${fDur(dur)}',
                      style: const TextStyle(
                        color: Colors.white70,
                        fontSize: 11,
                      ),
                    ),
                    const Spacer(),
                    if (isAudioOnly)
                      circleBtn(
                        (c?.value.isPlaying ?? false)
                            ? Icons.pause_rounded
                            : Icons.play_arrow_rounded,
                        C.fire,
                        40,
                        togglePlay,
                      ),
                    if (isAudioOnly) const Spacer(),
                    PopupMenuButton<double>(
                      initialValue: speed,
                      color: C.card,
                      onSelected: (s) {
                        setState(() => speed = s);
                        unawaited(
                          c?.setPlaybackSpeed(s) ?? Future<void>.value(),
                        );
                      },
                      itemBuilder: (_) => [
                        for (final double s in [0.5, 1.0, 1.25, 1.5, 2.0])
                          PopupMenuItem<double>(
                            value: s,
                            child: Text(
                              '${s}x',
                              style: const TextStyle(fontSize: 13),
                            ),
                          ),
                      ],
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 6,
                        ),
                        decoration: BoxDecoration(
                          color: op(Colors.white, .12),
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: Text(
                          '${speed}x',
                          style: const TextStyle(
                            color: Colors.white,
                            fontWeight: FontWeight.w800,
                            fontSize: 12,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

// ───────────────────────── طرق التنزيل ─────────────────────────

void showMethods([String url = '']) {
  final BuildContext? c = navKey.currentState?.overlay?.context;
  if (c == null) return;
  unawaited(appSheet<void>(c, (_) => MethodsSheet(url)));
}

class MethodsSheet extends StatefulWidget {
  final String url;
  const MethodsSheet(this.url, {super.key});
  @override
  State<MethodsSheet> createState() => _MethodsSheetState();
}

class _MethodsSheetState extends State<MethodsSheet> {
  late final TextEditingController ctrl = TextEditingController(
    text: widget.url,
  );

  @override
  void dispose() {
    ctrl.dispose();
    super.dispose();
  }

  Future<void> run(String m) async {
    final String t = ctrl.text.trim();
    if (t.isEmpty) {
      snack('الصق الرابط أولًا', ic: Icons.link_off_rounded, col: C.amber);
      return;
    }
    Navigator.pop(context);
    await store.downloadVia(m, t);
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text(
          'اختر طريقة التنزيل',
          style: TextStyle(fontSize: 16, fontWeight: FontWeight.w900),
        ),
        const SizedBox(height: 12),
        Container(
          decoration: dec(color: C.card, r: 14),
          child: Directionality(
            textDirection: TextDirection.ltr,
            child: TextField(
              controller: ctrl,
              style: const TextStyle(fontSize: 12.5),
              decoration: InputDecoration(
                hintText: 'الصق رابط الفيديو…',
                hintStyle: const TextStyle(color: C.dim, fontSize: 12),
                prefixIcon: const Icon(
                  Icons.link_rounded,
                  color: C.cyan,
                  size: 20,
                ),
                suffixIcon: IconButton(
                  icon: const Icon(
                    Icons.content_paste_rounded,
                    color: C.violet,
                    size: 19,
                  ),
                  onPressed: () async {
                    final ClipboardData? d = await Clipboard.getData(
                      'text/plain',
                    );
                    if (d?.text != null)
                      setState(() => ctrl.text = d!.text!.trim());
                  },
                ),
                border: InputBorder.none,
                contentPadding: const EdgeInsets.symmetric(vertical: 13),
              ),
            ),
          ),
        ),
        const SizedBox(height: 14),
        qualityTile(
          Icons.auto_awesome_rounded,
          C.fire,
          'تلقائي (موصى به)',
          'يجرب الطرق بالترتيب حتى ينجح',
          () => run('auto'),
        ),
        qualityTile(
          Icons.bolt_rounded,
          C.neon,
          'المحرك الداخلي',
          'يوتيوب · إنستغرام · روابط مباشرة · HLS',
          () => run('builtin'),
        ),
        qualityTile(
          Icons.cloud_download_rounded,
          C.mint,
          'الخادم (محرك البوت)',
          'كل المنصات — يلزم رابط الخادم من الإعدادات',
          () => run('server'),
        ),
        qualityTile(
          Icons.send_rounded,
          [C.cyan, C.violet],
          'بوت تلكرام',
          'ينسخ الرابط ويفتح البوت لتلصقه',
          () => run('telegram'),
        ),
        qualityTile(
          Icons.public_rounded,
          [C.amber, C.orange],
          'المتصفح',
          'شغّل الفيديو ليُكتشف تلقائيًا',
          () => run('browser'),
        ),
      ],
    );
  }
}

class EnginesCard extends StatefulWidget {
  const EnginesCard({super.key});
  @override
  State<EnginesCard> createState() => _EnginesCardState();
}

class _EnginesCardState extends State<EnginesCard> {
  late final TextEditingController api = TextEditingController(
    text: store.apiUrl,
  );
  late final TextEditingController key = TextEditingController(
    text: store.apiKey,
  );
  late final TextEditingController bot = TextEditingController(
    text: store.botName,
  );

  @override
  void dispose() {
    api.dispose();
    key.dispose();
    bot.dispose();
    super.dispose();
  }

  Widget field(TextEditingController c, String hint, IconData ic) {
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      decoration: dec(color: C.card, r: 13),
      child: Directionality(
        textDirection: TextDirection.ltr,
        child: TextField(
          controller: c,
          style: const TextStyle(fontSize: 12),
          decoration: InputDecoration(
            hintText: hint,
            hintStyle: const TextStyle(color: C.dim, fontSize: 11.5),
            prefixIcon: Icon(ic, color: C.cyan, size: 18),
            border: InputBorder.none,
            contentPadding: const EdgeInsets.symmetric(vertical: 12),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        field(api, 'رابط الخادم  https://example.com/dl', Icons.dns_rounded),
        field(key, 'مفتاح الخادم (اختياري)', Icons.key_rounded),
        field(bot, 'اسم بوت تلكرام بدون @', Icons.send_rounded),
        const SizedBox(height: 4),
        gradButton('حفظ طرق التنزيل', Icons.save_rounded, () {
          store.setEngines(api.text, key.text, bot.text);
          snack('تم الحفظ', ic: Icons.check_circle_rounded, col: C.green);
        }, colors: C.mint),
      ],
    );
  }
}

// ───────────────────────── الإعدادات ─────────────────────────

class SettingsSheet extends StatelessWidget {
  const SettingsSheet({super.key});

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: store,
      builder: (_, __) {
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  width: 44,
                  height: 44,
                  decoration: BoxDecoration(
                    gradient: grad(C.fire),
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: const Icon(Icons.bolt_rounded, color: Colors.white),
                ),
                const SizedBox(width: 12),
                const Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'لقطة',
                        style: TextStyle(
                          fontSize: 19,
                          fontWeight: FontWeight.w900,
                        ),
                      ),
                      Text(
                        'الإصدار 5.5 — نسخة مستقرة',
                        style: TextStyle(color: C.dim, fontSize: 11),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            sectionTitle('جودة التنزيل السريع'),
            SegmentedButton<String>(
              segments: const [
                ButtonSegment<String>(value: 'best', label: Text('أعلى جودة')),
                ButtonSegment<String>(
                  value: 'balanced',
                  label: Text('متوازنة'),
                ),
                ButtonSegment<String>(value: 'audio', label: Text('صوت')),
              ],
              selected: {store.quality},
              onSelectionChanged: (s) => store.setQuality(s.first),
            ),
            sectionTitle('تنزيلات متزامنة'),
            SegmentedButton<int>(
              segments: const [
                ButtonSegment<int>(value: 1, label: Text('1')),
                ButtonSegment<int>(value: 2, label: Text('2')),
                ButtonSegment<int>(value: 3, label: Text('3')),
              ],
              selected: {store.concurrent},
              onSelectionChanged: (s) => store.setConcurrent(s.first),
            ),
            sectionTitle('طرق التنزيل الإضافية'),
            const EnginesCard(),
            sectionTitle('مجلد الحفظ'),
            Container(
              padding: const EdgeInsets.all(12),
              decoration: dec(color: C.card, r: 13),
              child: Row(
                children: [
                  const Icon(Icons.folder_rounded, color: C.amber, size: 20),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Directionality(
                      textDirection: TextDirection.ltr,
                      child: Text(
                        store.dir,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(color: C.dim, fontSize: 10),
                      ),
                    ),
                  ),
                  IconButton(
                    onPressed: () {
                      unawaited(
                        Clipboard.setData(ClipboardData(text: store.dir)),
                      );
                      snack(
                        'نُسخ مسار المجلد',
                        ic: Icons.copy_rounded,
                        col: C.cyan,
                      );
                    },
                    icon: const Icon(
                      Icons.copy_rounded,
                      color: C.cyan,
                      size: 18,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 12),
            gradButton(
              'تنظيف الملفات المؤقتة',
              Icons.cleaning_services_rounded,
              () async {
                final List<int> r = await store.cleanParts();
                snack(
                  r[0] == 0
                      ? 'لا توجد ملفات يتيمة'
                      : 'نُظّف ${r[0]} ملف (${fSize(r[1])})',
                  ic: Icons.cleaning_services_rounded,
                  col: C.green,
                );
              },
              colors: C.neon,
            ),
            const SizedBox(height: 10),
            gradButton(
              'مسح كل الملفات المكتملة',
              Icons.delete_sweep_rounded,
              () async {
                final bool ok = await confirmBox(
                  context,
                  'مسح المكتملة',
                  'سيُحذف كل ملفات المكتبة نهائيًا من الجهاز. متأكد؟',
                  'حذف الكل',
                );
                if (ok) {
                  await store.clearCompleted();
                  snack(
                    'مُسحت كل الملفات',
                    ic: Icons.delete_sweep_rounded,
                    col: C.amber,
                  );
                }
              },
              colors: [C.red, C.orange],
            ),
            const SizedBox(height: 14),
            const Text(
              '⚖️ نزّل فقط المحتوى الذي تملك حق تنزيله. تنزيل يوتيوب/إنستغرام قد يخالف شروط استخدامهما. '
              'إنستغرام يعمل مع المنشورات العامة فقط.',
              style: TextStyle(color: C.dim, fontSize: 11, height: 1.8),
            ),
          ],
        );
      },
    );
  }
}
