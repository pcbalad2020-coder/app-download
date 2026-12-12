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

const kVersion = '3.2.0';
const kMobileUA =
    'Mozilla/5.0 (Linux; Android 14; Pixel 8) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/124.0.0.0 Mobile Safari/537.36';
const kDownloadUA =
    'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/124.0.0.0 Safari/537.36';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  try {
    await store.init();
  } catch (_) {}
  runApp(const LaqtaApp());
}

/* ═══════════════ 1) الهوية البصرية ═══════════════ */

class C {
  static const bg = Color(0xFF0A0D1C);
  static const surface = Color(0xFF121631);
  static const surfaceHi = Color(0xFF1B2145);
  static const line = Color(0xFF262E5C);
  static const primary = Color(0xFFFF3D6E);
  static const ember = Color(0xFFFF7A3D);
  static const violet = Color(0xFF7C5CFF);
  static const cyan = Color(0xFF29D9FF);
  static const gold = Color(0xFFFFC24B);
  static const mint = Color(0xFF2BE0A6);
  static const danger = Color(0xFFFF5C5C);
  static const text = Color(0xFFF2F4FF);
  static const dim = Color(0xFF9AA3C7);
  static const scrim = Color(0xB3050710);
  static const fireGrad = [primary, ember];
  static const neonGrad = [violet, cyan];
  static const mintGrad = [mint, cyan];
}

ThemeData buildTheme() {
  final base = ThemeData.dark(useMaterial3: true);
  return base.copyWith(
    scaffoldBackgroundColor: C.bg,
    colorScheme: base.colorScheme.copyWith(
      primary: C.primary,
      secondary: C.violet,
      surface: C.surface,
      error: C.danger,
      onPrimary: Colors.white,
      onSurface: C.text,
    ),
    textTheme: GoogleFonts.cairoTextTheme(base.textTheme)
        .apply(bodyColor: C.text, displayColor: C.text),
    dividerColor: C.line,
    splashColor: C.primary.withValues(alpha: .08),
    highlightColor: C.violet.withValues(alpha: .06),
    snackBarTheme: SnackBarThemeData(
      backgroundColor: C.surfaceHi,
      behavior: SnackBarBehavior.floating,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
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
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(22)),
    ),
    progressIndicatorTheme: const ProgressIndicatorThemeData(color: C.primary),
  );
}

class AppScrollBehavior extends MaterialScrollBehavior {
  const AppScrollBehavior();
  @override
  Widget buildScrollbar(
    BuildContext context,
    Widget child,
    ScrollableDetails details,
  ) {
    return RawScrollbar(
      controller: details.controller,
      thickness: 5,
      radius: const Radius.circular(8),
      thumbColor: C.primary.withValues(alpha: .55),
      interactive: true,
      child: child,
    );
  }

  @override
  ScrollPhysics getScrollPhysics(BuildContext context) =>
      const BouncingScrollPhysics(parent: RangeMaintainingScrollPhysics());
}

class AppNav {
  static final nav = GlobalKey<NavigatorState>();
  static final messenger = GlobalKey<ScaffoldMessengerState>();
  static final tab = ValueNotifier<int>(0);
}

class LaqtaApp extends StatelessWidget {
  const LaqtaApp({super.key});
  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'لقطة — تنزيل الفيديو',
      debugShowCheckedModeBanner: false,
      navigatorKey: AppNav.nav,
      scaffoldMessengerKey: AppNav.messenger,
      locale: const Locale('ar'),
      supportedLocales: const [Locale('ar'), Locale('en')],
      localizationsDelegates: const [
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      theme: buildTheme(),
      scrollBehavior: const AppScrollBehavior(),
      home: const RootShell(),
    );
  }
}

/* ═══════════════ 2) أدوات ═══════════════ */

String fmtBytes(num b) {
  if (b <= 0) return '—';
  if (b < 1024) return '$b B';
  if (b < 1048576) return '${(b / 1024).toStringAsFixed(0)} KB';
  if (b < 1073741824) return '${(b / 1048576).toStringAsFixed(1)} MB';
  return '${(b / 1073741824).toStringAsFixed(2)} GB';
}

String fmtSpeed(double bps) => bps <= 0 ? '—' : '${fmtBytes(bps)}/s';

String fmtDur(Duration? d) {
  if (d == null) return 'مباشر';
  String two(int n) => n.toString().padLeft(2, '0');
  final h = d.inHours, m = d.inMinutes % 60, s = d.inSeconds % 60;
  return h > 0 ? '$h:${two(m)}:${two(s)}' : '${two(m)}:${two(s)}';
}

String fmtEta(double bps, int remaining) {
  if (bps <= 0 || remaining <= 0) return '—';
  final sec = (remaining / bps).ceil();
  if (sec < 60) return '$sec ث';
  if (sec < 3600) return '${(sec / 60).ceil()} د';
  return '${(sec / 3600).toStringAsFixed(1)} س';
}

String fmtDate(DateTime d) =>
    '${d.year}/${d.month.toString().padLeft(2, '0')}/${d.day.toString().padLeft(2, '0')} '
    '${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';

String sanitizeName(String s) {
  var r = s.replaceAll(RegExp(r'[\\/:*?"<>|\n\r\t]'), ' ').trim();
  if (r.length > 70) r = r.substring(0, 70).trim();
  return r.isEmpty ? 'video' : r;
}

Future<String> uniquePath(String dir, String base, String ext) async {
  var p = '$dir/$base.$ext';
  var i = 1;
  while (await File(p).exists()) {
    p = '$dir/$base ($i).$ext';
    i++;
  }
  return p;
}

final _mediaExt = RegExp(
  r'\.(m3u8|mp4|mpd|webm|mov|m4v|m4a|ts)(\?|#|$)',
  caseSensitive: false,
);

String extForKind(String k) => switch (k) {
  'TS' => 'ts',
  'WEBM' => 'webm',
  'M4A' => 'm4a',
  'HLS' => 'ts',
  _ => 'mp4',
};

String friendlyError(Object e) {
  if (e is SocketException || e is HttpException)
    return 'تحقق من اتصالك بالإنترنت';
  if (e is DioException) {
    switch (e.type) {
      case DioExceptionType.connectionTimeout:
      case DioExceptionType.receiveTimeout:
      case DioExceptionType.sendTimeout:
        return 'انتهت مهلة الاتصال — أعد المحاولة';
      case DioExceptionType.connectionError:
        return 'تعذر الاتصال بالخادم';
      case DioExceptionType.badResponse:
        final s = e.response?.statusCode ?? 0;
        if (s == 403) return 'انتهت صلاحية الرابط (403)';
        if (s == 404) return 'الملف غير موجود (404)';
        return 'خطأ من الخادم ($s)';
      default:
        return 'فشل الاتصال أثناء التنزيل';
    }
  }
  final t = e.runtimeType.toString();
  if (t.contains('RequestLimit'))
    return 'يوتيوب حدّ الطلبات مؤقتًا — انتظر قليلًا';
  if (t.contains('VideoUnavailable') || t.contains('VideoUnplayable')) {
    return 'الفيديو غير متاح (خاص/محذوف/مقيّد)';
  }
  if (e is String) return e;
  final s = e.toString().split('\n').first;
  return s.length > 120 ? '${s.substring(0, 120)}…' : s;
}

void appSnack(
  String msg, {
  String? action,
  VoidCallback? onAction,
  IconData icon = Icons.check_circle_rounded,
  Color color = C.mint,
}) {
  final m = AppNav.messenger.currentState;
  if (m == null) return;
  m.hideCurrentSnackBar();
  m.showSnackBar(
    SnackBar(
      duration: Duration(seconds: action != null ? 5 : 3),
      content: Row(
        children: [
          Icon(icon, color: color, size: 20),
          const SizedBox(width: 10),
          Expanded(
            child: Text(msg, maxLines: 2, overflow: TextOverflow.ellipsis),
          ),
        ],
      ),
      action: action != null
          ? SnackBarAction(
              label: action,
              textColor: C.cyan,
              onPressed: onAction ?? () {},
            )
          : null,
    ),
  );
}

Future<bool> confirmDialog(
  BuildContext context,
  String title,
  String body,
  String ok,
) async {
  final r = await showDialog<bool>(
    context: context,
    builder: (c) => AlertDialog(
      title: Text(
        title,
        style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 17),
      ),
      content: Text(
        body,
        style: const TextStyle(color: C.dim, fontSize: 13, height: 1.7),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(c, false),
          child: const Text('إلغاء', style: TextStyle(color: C.dim)),
        ),
        TextButton(
          onPressed: () => Navigator.pop(c, true),
          child: Text(
            ok,
            style: const TextStyle(
              color: C.danger,
              fontWeight: FontWeight.w800,
            ),
          ),
        ),
      ],
    ),
  );
  return r == true;
}

Future<String?> renameDialog(BuildContext context, String current) async {
  final ctrl = TextEditingController(text: current);
  final r = await showDialog<String>(
    context: context,
    builder: (c) => AlertDialog(
      title: const Text(
        'إعادة تسمية',
        style: TextStyle(fontWeight: FontWeight.w800, fontSize: 17),
      ),
      content: TextField(
        controller: ctrl,
        autofocus: true,
        style: const TextStyle(fontSize: 14),
        decoration: InputDecoration(
          hintText: 'الاسم الجديد',
          filled: true,
          fillColor: C.surfaceHi,
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(12),
            borderSide: const BorderSide(color: C.line),
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(c),
          child: const Text('إلغاء', style: TextStyle(color: C.dim)),
        ),
        TextButton(
          onPressed: () => Navigator.pop(c, ctrl.text.trim()),
          child: const Text(
            'حفظ',
            style: TextStyle(color: C.mint, fontWeight: FontWeight.w800),
          ),
        ),
      ],
    ),
  );
  ctrl.dispose();
  return r;
}

Future<void> openExternal(String path) async {
  try {
    if (Platform.isWindows) {
      await Process.run('cmd', ['/c', 'start', '', path]);
    } else if (Platform.isMacOS) {
      await Process.run('open', [path]);
    } else if (Platform.isLinux) {
      await Process.run('xdg-open', [path]);
    } else {
      final r = await OpenFilex.open(path);
      if (r.type != ResultType.done) {
        appSnack(
          'تعذر فتح الملف بمشغل خارجي',
          icon: Icons.error_rounded,
          color: C.danger,
        );
      }
    }
  } catch (_) {
    appSnack('تعذر فتح الملف', icon: Icons.error_rounded, color: C.danger);
  }
}

void openPlayer({
  String? path,
  String? url,
  required String title,
  bool audio = false,
}) {
  AppNav.nav.currentState?.push(
    MaterialPageRoute(
      builder: (_) =>
          PlayerPage(path: path, url: url, title: title, audioHint: audio),
    ),
  );
}

/* ═══════════════ 3) النماذج ═══════════════ */

enum TaskState { queued, downloading, paused, completed, failed }

class FeedVideo {
  final String id, title, author, thumb;
  final Duration? duration;
  const FeedVideo(this.id, this.title, this.author, this.thumb, this.duration);
}

class YtBundle {
  final Video video;
  final StreamManifest manifest;
  late final List<MuxedStreamInfo> muxed = List.of(manifest.muxed)
    ..sort(
      (a, b) => b.videoResolution.height.compareTo(a.videoResolution.height),
    );
  late final List<AudioOnlyStreamInfo> audio = List.of(manifest.audioOnly)
    ..sort((a, b) {
      int mp(AudioOnlyStreamInfo s) => s.container.name == 'm4a' ? 0 : 1;
      final c = mp(a).compareTo(mp(b));
      return c != 0
          ? c
          : b.bitrate.bitsPerSecond.compareTo(a.bitrate.bitsPerSecond);
    });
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
  final int segCount;
  final String ext, url;
  const HlsInfo({
    required this.master,
    required this.encrypted,
    required this.live,
    required this.variants,
    required this.init,
    required this.segCount,
    required this.ext,
    required this.url,
  });
}

class RangePart {
  int index, start, end, done;
  RangePart(this.index, this.start, this.end, this.done);
  Map<String, dynamic> toJson() => {
    'i': index,
    's': start,
    'e': end,
    'd': done,
  };
  static RangePart fromJson(Map<String, dynamic> j) =>
      RangePart(j['i'], j['s'], j['e'], j['d'] ?? 0);
}

class DownloadTask {
  String id, title, url, filePath, partPath, quality, ext;
  String? thumbUrl, videoId, pageUrl, error;
  int? itag;
  bool isAudio, isHls, multi;
  int totalBytes, receivedBytes, segCount, segIndex;
  TaskState state;
  DateTime createdAt;
  DateTime? completedAt;
  double speed = 0;
  CancelToken? token;
  final List<CancelToken> tokens = [];
  final List<RangePart> parts = [];
  bool pauseRequested = false, deleted = false, retried = false;
  int lastTick = 0;

  DownloadTask({
    required this.id,
    required this.title,
    required this.url,
    required this.filePath,
    required this.partPath,
    required this.quality,
    required this.ext,
    this.thumbUrl,
    this.videoId,
    this.pageUrl,
    this.itag,
    this.isAudio = false,
    this.isHls = false,
    this.multi = false,
    this.totalBytes = -1,
    this.receivedBytes = 0,
    this.segCount = 0,
    this.segIndex = 0,
    this.state = TaskState.queued,
    this.error,
    DateTime? createdAt,
    this.completedAt,
  }) : createdAt = createdAt ?? DateTime.now();

  bool get running => state == TaskState.downloading;
  bool get done => state == TaskState.completed;
  double get fraction => isHls
      ? (segCount > 0 ? segIndex / segCount : 0)
      : (totalBytes > 0 ? receivedBytes / totalBytes : -1);
  int get etaBytes => totalBytes > 0 ? totalBytes - receivedBytes : 0;

  Map<String, dynamic> toJson() => {
    'id': id,
    'title': title,
    'url': url,
    'filePath': filePath,
    'partPath': partPath,
    'quality': quality,
    'ext': ext,
    'thumbUrl': thumbUrl,
    'videoId': videoId,
    'pageUrl': pageUrl,
    'itag': itag,
    'isAudio': isAudio,
    'isHls': isHls,
    'multi': multi,
    'totalBytes': totalBytes,
    'receivedBytes': receivedBytes,
    'segCount': segCount,
    'segIndex': segIndex,
    'parts': parts.map((p) => p.toJson()).toList(),
    'state': done ? TaskState.completed.index : TaskState.paused.index,
    'createdAt': createdAt.toIso8601String(),
    'completedAt': completedAt?.toIso8601String(),
  };

  static DownloadTask fromJson(Map<String, dynamic> j) {
    final t = DownloadTask(
      id: j['id'],
      title: j['title'],
      url: j['url'],
      filePath: j['filePath'],
      partPath: j['partPath'],
      quality: j['quality'],
      ext: j['ext'],
      thumbUrl: j['thumbUrl'],
      videoId: j['videoId'],
      pageUrl: j['pageUrl'],
      itag: j['itag'],
      isAudio: j['isAudio'] ?? false,
      isHls: j['isHls'] ?? false,
      multi: j['multi'] ?? false,
      totalBytes: j['totalBytes'] ?? -1,
      receivedBytes: j['receivedBytes'] ?? 0,
      segCount: j['segCount'] ?? 0,
      segIndex: j['segIndex'] ?? 0,
      state: TaskState.values[j['state'] ?? 2],
      createdAt: DateTime.tryParse(j['createdAt'] ?? '') ?? DateTime.now(),
      completedAt: DateTime.tryParse(j['completedAt'] ?? ''),
    );
    for (final p in (j['parts'] as List? ?? [])) {
      t.parts.add(RangePart.fromJson(Map<String, dynamic>.from(p)));
    }
    return t;
  }
}

/* ═══════════════ 4) المتجر + المحرك ═══════════════ */

class Cat {
  final String label, emoji, query;
  const Cat(this.label, this.emoji, this.query);
}

const kCats = <Cat>[
  Cat('رائج', '🔥', 'ترند اليوم'),
  Cat('موسيقى', '🎵', 'أغاني عربية جديدة'),
  Cat('قرآن', '🕌', 'قرآن كريم تلاوة خاشعة'),
  Cat('رياضة', '⚽', 'ملخصات مباريات اليوم'),
  Cat('بودكاست', '🎙️', 'بودكاست عربي'),
  Cat('ألعاب', '🎮', 'ألعاب فيديو قيمنق'),
  Cat('تقنية', '💡', 'مراجعات تقنية عربية'),
];

class AppStore extends ChangeNotifier {
  YoutubeExplode? _yt;
  YoutubeExplode get yt => _yt ??= YoutubeExplode();
  Dio? _dio;
  Dio get dio => _dio ??= Dio(
    BaseOptions(
      connectTimeout: const Duration(seconds: 25),
      receiveTimeout: const Duration(seconds: 90),
      followRedirects: true,
      maxRedirects: 5,
      headers: {'User-Agent': kDownloadUA},
    ),
  );

  final List<DownloadTask> tasks = [];
  final quickBusy = <String>{};
  final List<String> searchHistory = [];
  String dirPath = '', _metaPath = '';
  int maxConcurrent = 2;
  int parallel = 3;
  String quickQuality = 'best';
  String? pendingBrowserUrl;
  WebViewController? webController;

  final _manifests = <String, StreamManifest>{};
  final _videos = <String, Video>{};
  final _feedCache = <String, List<FeedVideo>>{};

  List<FeedVideo> feed = [];
  bool feedLoading = false;
  String? feedError;
  Cat activeCat = kCats.first;

  List<FeedVideo> searchResults = [];
  bool searchLoading = false;
  String? searchError, searchQuery;

  Timer? _ticker, _saveTimer;

  List<DownloadTask> get activeTasks => tasks.where((t) => !t.done).toList();
  List<DownloadTask> get completedTasks => tasks.where((t) => t.done).toList();
  double get totalSpeed =>
      tasks.where((t) => t.running).fold<double>(0, (s, t) => s + t.speed);
  int get badgeCount =>
      tasks.where((t) => t.running || t.state == TaskState.queued).length;

  @override
  void dispose() {
    _ticker?.cancel();
    _saveTimer?.cancel();
    _yt?.close();
    _dio?.close();
    super.dispose();
  }

  Future<void> init() async {
    final support = await getApplicationSupportDirectory();
    _metaPath = '${support.path}/laqta_tasks.json';
    Directory base;
    if (Platform.isAndroid) {
      base =
          (await getExternalStorageDirectory()) ??
          await getApplicationDocumentsDirectory();
    } else {
      base = await getApplicationDocumentsDirectory();
    }
    final videosDir = Directory('${base.path}/Laqta');
    await videosDir.create(recursive: true);
    dirPath = videosDir.path;

    try {
      final f = File(_metaPath);
      if (await f.exists()) {
        final j = jsonDecode(await f.readAsString()) as Map<String, dynamic>;
        maxConcurrent = math.min(
          3,
          math.max(1, (j['maxConcurrent'] ?? 2) as int),
        );
        parallel = math.min(4, math.max(1, (j['parallel'] ?? 3) as int));
        quickQuality = (j['quickQuality'] ?? 'best') as String;
        for (final h in (j['searchHistory'] as List? ?? [])) {
          searchHistory.add(h as String);
        }
        for (final t in (j['tasks'] as List)) {
          final task = DownloadTask.fromJson(Map<String, dynamic>.from(t));
          if (task.done) {
            if (await File(task.filePath).exists()) tasks.add(task);
          } else {
            if (task.multi) {
              var sum = 0;
              for (final p in task.parts) {
                final pf = File('${task.partPath}.${p.index}');
                p.done = await pf.exists()
                    ? math.min(await pf.length(), p.end - p.start + 1)
                    : 0;
                sum += p.done;
              }
              task.receivedBytes = sum;
            } else {
              final part = File(task.partPath);
              if (await part.exists()) {
                if (!task.isHls) task.receivedBytes = await part.length();
              } else {
                task.receivedBytes = 0;
                task.segIndex = 0;
              }
            }
            task.state = TaskState.paused;
            tasks.add(task);
          }
        }
      }
    } catch (_) {}

    _ticker = Timer.periodic(const Duration(milliseconds: 600), (_) {
      var any = false;
      for (final t in tasks) {
        if (t.running) {
          any = true;
          if (t.multi) {
            t.receivedBytes = t.parts.fold<int>(0, (s, p) => s + p.done);
          }
          final delta = t.receivedBytes - t.lastTick;
          t.speed = delta / 0.6;
          t.lastTick = t.receivedBytes;
        } else {
          t.speed = 0;
        }
      }
      if (any) notifyListeners();
    });

    unawaited(loadFeed(kCats.first));
  }

  void _save() {
    _saveTimer?.cancel();
    _saveTimer = Timer(const Duration(milliseconds: 700), () async {
      try {
        await File(_metaPath).writeAsString(
          jsonEncode({
            'maxConcurrent': maxConcurrent,
            'parallel': parallel,
            'quickQuality': quickQuality,
            'searchHistory': searchHistory,
            'tasks': tasks.map((t) => t.toJson()).toList(),
          }),
        );
      } catch (_) {}
    });
  }

  void setMaxConcurrent(int n) {
    maxConcurrent = math.min(3, math.max(1, n));
    _save();
    _pump();
    notifyListeners();
  }

  void setParallel(int n) {
    parallel = math.min(4, math.max(1, n));
    _save();
    notifyListeners();
  }

  void setQuickQuality(String q) {
    quickQuality = q;
    _save();
    notifyListeners();
  }

  void _addHistory(String q) {
    q = q.trim();
    if (q.isEmpty) return;
    searchHistory.remove(q);
    searchHistory.insert(0, q);
    if (searchHistory.length > 12) searchHistory.removeLast();
    _save();
  }

  void clearHistory() {
    searchHistory.clear();
    _save();
    notifyListeners();
  }

  Future<void> loadFeed(Cat cat, {bool force = false}) async {
    activeCat = cat;
    feedError = null;
    if (!force && _feedCache.containsKey(cat.label)) {
      feed = _feedCache[cat.label]!;
      feedLoading = false;
      notifyListeners();
      return;
    }
    feedLoading = true;
    notifyListeners();
    try {
      final page = await yt.search.getVideos(cat.query);
      final list = <FeedVideo>[];
      for (final v in page) {
        list.add(
          FeedVideo(
            v.id.value,
            v.title,
            v.author,
            v.thumbnails.mediumResUrl,
            v.duration,
          ),
        );
        if (list.length >= 24) break;
      }
      _feedCache[cat.label] = list;
      if (activeCat == cat) feed = list;
    } catch (e) {
      feedError = friendlyError(e);
    }
    feedLoading = false;
    notifyListeners();
  }

  Future<void> runSearch(String q) async {
    q = q.trim();
    if (q.isEmpty) return;
    _addHistory(q);
    searchQuery = q;
    searchLoading = true;
    searchError = null;
    searchResults = [];
    notifyListeners();
    try {
      final page = await yt.search.getVideos(q);
      final list = <FeedVideo>[];
      for (final v in page) {
        list.add(
          FeedVideo(
            v.id.value,
            v.title,
            v.author,
            v.thumbnails.mediumResUrl,
            v.duration,
          ),
        );
        if (list.length >= 24) break;
      }
      searchResults = list;
    } catch (e) {
      searchError = friendlyError(e);
    }
    searchLoading = false;
    notifyListeners();
  }

  void clearSearch() {
    searchQuery = null;
    searchResults = [];
    searchError = null;
    notifyListeners();
  }

  Future<YtBundle> bundle(String id) async {
    final video = _videos[id] ?? await yt.videos.get(id);
    _videos[id] = video;
    final manifest =
        _manifests[id] ?? await yt.videos.streamsClient.getManifest(id);
    _manifests[id] = manifest;
    return YtBundle(video, manifest);
  }

  Future<List<FeedVideo>> playlistVideos(String url) async {
    final listId = Uri.tryParse(url)?.queryParameters['list'];
    if (listId == null || listId.isEmpty) throw 'رابط قائمة تشغيل غير صالح';
    final vids = await yt.playlists
        .getVideos(PlaylistId(listId))
        .take(60)
        .toList();
    return [
      for (final v in vids)
        FeedVideo(
          v.id.value,
          v.title,
          v.author,
          v.thumbnails.mediumResUrl,
          v.duration,
        ),
    ];
  }

  Future<int> downloadPlaylistVideos(List<FeedVideo> vids) async {
    var ok = 0;
    for (final v in vids) {
      try {
        final b = await bundle(v.id);
        StreamInfo? s;
        var audio = false;
        if (quickQuality == 'audio') {
          if (b.audio.isNotEmpty) {
            s = b.audio.first;
            audio = true;
          }
        } else {
          s = _pickMuxed(b.muxed);
          if (s == null && b.audio.isNotEmpty) {
            s = b.audio.first;
            audio = true;
          }
        }
        if (s != null) {
          await enqueueYoutube(b, s, audio: audio, silent: true);
          ok++;
        }
      } catch (_) {}
    }
    appSnack(
      'أُضيف $ok فيديو من القائمة إلى التنزيلات',
      icon: Icons.playlist_add_check_rounded,
      color: C.mint,
      action: 'عرض',
      onAction: () => AppNav.tab.value = 2,
    );
    return ok;
  }

  Future<void> smartHandle(String text, {bool forceBrowser = false}) async {
    text = text.trim();
    if (text.isEmpty) return;
    final url =
        RegExp(
          r'https?://[^\s]+',
          caseSensitive: false,
        ).firstMatch(text)?.group(0) ??
        text;
    final uri = Uri.tryParse(url);
    final listId = uri?.queryParameters['list'];
    final id = VideoId.parseVideoId(url);

    if (!forceBrowser && listId != null && listId.isNotEmpty && id == null) {
      final ctx = AppNav.nav.currentContext;
      if (ctx != null) showAppSheet(ctx, (_) => PlaylistSheet(url: url));
      return;
    }
    if (id != null && !forceBrowser) {
      await quickDownload(id);
      return;
    }
    if (!forceBrowser && _mediaExt.hasMatch(url)) {
      final kind = url.toLowerCase().contains('.m3u8') ? 'HLS' : 'MP4';
      await quickSniffDownload(
        Detected(url, 'فيديو مباشر', url),
        forcedKind: kind,
      );
      return;
    }
    if (RegExp(r'^https?://', caseSensitive: false).hasMatch(url)) {
      if (webController != null) {
        AppNav.tab.value = 1;
        unawaited(webController!.loadRequest(Uri.parse(url)));
        appSnack(
          'فُتح في المتصفح — شغّل الفيديو ليُكتشف تلقائيًا',
          icon: Icons.public_rounded,
          color: C.cyan,
        );
      } else {
        pendingBrowserUrl = url;
        AppNav.tab.value = 1;
      }
      return;
    }
    unawaited(runSearch(text));
  }

  MuxedStreamInfo? _pickMuxed(List<MuxedStreamInfo> m) {
    if (m.isEmpty) return null;
    if (quickQuality == 'balanced') {
      for (final s in m) {
        if (s.videoResolution.height <= 480) return s;
      }
      return m.last;
    }
    return m.first;
  }

  Future<void> quickDownload(String id) async {
    if (quickBusy.contains(id)) return;
    quickBusy.add(id);
    notifyListeners();
    unawaited(HapticFeedback.lightImpact());
    try {
      final b = await bundle(id);
      StreamInfo? s;
      var audio = false;
      if (quickQuality == 'audio') {
        if (b.audio.isNotEmpty) {
          s = b.audio.first;
          audio = true;
        }
      } else {
        s = _pickMuxed(b.muxed);
        if (s == null && b.audio.isNotEmpty) {
          s = b.audio.first;
          audio = true;
        }
      }
      if (s == null) {
        appSnack(
          'لا تتوفر صيغة قابلة للتنزيل لهذا الفيديو',
          icon: Icons.error_rounded,
          color: C.danger,
        );
        return;
      }
      await enqueueYoutube(b, s, audio: audio);
    } catch (e) {
      appSnack(friendlyError(e), icon: Icons.error_rounded, color: C.danger);
    } finally {
      quickBusy.remove(id);
      notifyListeners();
    }
  }

  Future<void> quickSniffDownload(Detected d, {String? forcedKind}) async {
    final kind = forcedKind ?? d.kind;
    try {
      if (kind == 'DASH') {
        appSnack(
          'صيغة DASH غير مدعومة — جرّب جودة أخرى من القائمة',
          icon: Icons.block_rounded,
          color: C.danger,
        );
        return;
      }
      if (kind == 'HLS') {
        var info = await resolveHls(d.url, d.page);
        var quality = 'HLS';
        if (info.master) {
          if (info.variants.isEmpty) throw 'لا جودات متاحة';
          quality = info.variants.first.label;
          info = await resolveHls(info.variants.first.url, d.page);
        }
        if (info.encrypted) throw 'البث محمي بالتشفير';
        if (info.live) throw 'بث مباشر غير مدعوم';
        await enqueueHls(
          title: d.title.isEmpty ? Uri.parse(d.url).host : d.title,
          info: info,
          pageUrl: d.page,
          quality: quality,
        );
      } else {
        await enqueueDirect(
          title: d.title.isEmpty ? Uri.parse(d.url).host : d.title,
          url: d.url,
          pageUrl: d.page,
          ext: extForKind(kind),
        );
      }
    } catch (e) {
      appSnack(friendlyError(e), icon: Icons.error_rounded, color: C.danger);
    }
  }

  String _newId() =>
      '${DateTime.now().microsecondsSinceEpoch}${math.Random().nextInt(999)}';

  Future<void> enqueueYoutube(
    YtBundle b,
    StreamInfo s, {
    required bool audio,
    bool silent = false,
  }) async {
    final v = b.video;
    final quality = audio
        ? '${(s is AudioOnlyStreamInfo ? s.bitrate.bitsPerSecond ~/ 1000 : 128)}kbps صوت'
        : (s is MuxedStreamInfo ? s.qualityLabel : 'فيديو');
    final ext = s.container.name;
    final path = await uniquePath(
      dirPath,
      '${sanitizeName(v.title)} [$quality]',
      ext,
    );
    final t = DownloadTask(
      id: _newId(),
      title: v.title,
      url: s.url.toString(),
      filePath: path,
      partPath: '$path.part',
      quality: quality,
      ext: ext,
      thumbUrl: v.thumbnails.highResUrl,
      videoId: v.id.value,
      itag: s.tag,
      isAudio: audio,
      totalBytes: s.size.totalBytes,
    );
    tasks.insert(0, t);
    _save();
    _pump();
    notifyListeners();
    if (!silent) {
      appSnack(
        'بدأ التنزيل: ${v.title}',
        icon: Icons.download_rounded,
        color: C.cyan,
        action: 'عرض',
        onAction: () => AppNav.tab.value = 2,
      );
    }
  }

  Future<void> enqueueDirect({
    required String title,
    required String url,
    String? pageUrl,
    String ext = 'mp4',
  }) async {
    final path = await uniquePath(dirPath, sanitizeName(title), ext);
    final t = DownloadTask(
      id: _newId(),
      title: title,
      url: url,
      filePath: path,
      partPath: '$path.part',
      quality: ext.toUpperCase(),
      ext: ext,
      pageUrl: pageUrl,
    );
    tasks.insert(0, t);
    _save();
    _pump();
    notifyListeners();
    appSnack(
      'أُضيف للتنزيلات: $title',
      icon: Icons.download_rounded,
      color: C.cyan,
      action: 'عرض',
      onAction: () => AppNav.tab.value = 2,
    );
  }

  Future<void> enqueueHls({
    required String title,
    required HlsInfo info,
    String? pageUrl,
    String quality = 'HLS',
  }) async {
    final path = await uniquePath(
      dirPath,
      '${sanitizeName(title)} [$quality]',
      info.ext,
    );
    final t = DownloadTask(
      id: _newId(),
      title: title,
      url: info.url,
      filePath: path,
      partPath: '$path.part',
      quality: quality,
      ext: info.ext,
      pageUrl: pageUrl,
      isHls: true,
      segCount: info.segCount,
    );
    tasks.insert(0, t);
    _save();
    _pump();
    notifyListeners();
    appSnack(
      'بدأ تنزيل البث المجزّأ (${info.segCount} مقطعًا)',
      icon: Icons.download_rounded,
      color: C.cyan,
      action: 'عرض',
      onAction: () => AppNav.tab.value = 2,
    );
  }

  Future<String> _fetchText(String url, String? referer) async {
    final r = await dio.get<String>(
      url,
      options: Options(
        responseType: ResponseType.plain,
        headers: {if (referer != null) 'Referer': referer},
        receiveTimeout: const Duration(seconds: 30),
      ),
    );
    return r.data ?? '';
  }

  Future<HlsInfo> resolveHls(String url, String? pageUrl) async {
    final text = await _fetchText(url, pageUrl);
    if (!text.contains('#EXTM3U')) throw 'ليست قائمة تشغيل صالحة';
    final base = Uri.parse(url);
    String resolve(String u) => base.resolve(u.trim()).toString();

    if (text.contains('#EXT-X-STREAM-INF')) {
      final lines = text.split('\n').map((l) => l.trim()).toList();
      final variants = <HlsVariant>[];
      for (var i = 0; i < lines.length; i++) {
        if (lines[i].startsWith('#EXT-X-STREAM-INF')) {
          final bw =
              int.tryParse(
                RegExp(r'BANDWIDTH=(\d+)').firstMatch(lines[i])?.group(1) ?? '',
              ) ??
              0;
          final res = RegExp(r'RESOLUTION=([\dx]+)')
              .firstMatch(lines[i])
              ?.group(1);
          var j = i + 1;
          while (j < lines.length &&
              (lines[j].isEmpty || lines[j].startsWith('#'))) {
            j++;
          }
          if (j < lines.length) {
            final label = res != null
                ? '${res.split('x').last}p'
                : '${bw ~/ 1000} kbps';
            variants.add(HlsVariant(resolve(lines[j]), label, bw));
          }
        }
      }
      variants.sort((a, b) => b.bandwidth.compareTo(a.bandwidth));
      return HlsInfo(
        master: true,
        encrypted: false,
        live: false,
        variants: variants,
        init: null,
        segCount: 0,
        ext: 'ts',
        url: url,
      );
    }

    final encrypted =
        text.contains('#EXT-X-KEY') && !text.contains('METHOD=NONE');
    final live = !text.contains('#EXT-X-ENDLIST');
    String? init;
    var segs = 0, fmp4 = false;
    for (final raw in text.split('\n')) {
      final l = raw.trim();
      if (l.startsWith('#EXT-X-MAP')) {
        final u = RegExp(r'URI="([^"]+)"').firstMatch(l)?.group(1);
        if (u != null) {
          init = resolve(u);
          fmp4 = true;
        }
      } else if (l.isNotEmpty && !l.startsWith('#')) {
        segs++;
        if (l.contains('.m4s') || l.contains('.mp4')) fmp4 = true;
      }
    }
    return HlsInfo(
      master: false,
      encrypted: encrypted,
      live: live,
      variants: const [],
      init: init,
      segCount: segs,
      ext: fmp4 ? 'mp4' : 'ts',
      url: url,
    );
  }

  void _pump() {
    final running = tasks.where((t) => t.running).length;
    var slots = maxConcurrent - running;
    for (final t in tasks) {
      if (slots <= 0) break;
      if (t.state == TaskState.queued) {
        slots--;
        t.token = CancelToken();
        t.tokens.clear();
        t.pauseRequested = false;
        t.error = null;
        t.state = TaskState.downloading;
        t.lastTick = t.receivedBytes;
        unawaited(_run(t));
      }
    }
    notifyListeners();
  }

  void _cancelAllTokens(DownloadTask t) {
    t.token?.cancel('stop');
    for (final tok in t.tokens) {
      tok.cancel('stop');
    }
  }

  Future<void> _run(DownloadTask t) async {
    try {
      if (t.isHls) {
        await _runHls(t);
      } else {
        await _runDirect(t);
      }
      await _finalize(t);
    } catch (e) {
      if (t.deleted) return;
      final cancelled =
          t.pauseRequested ||
          (e is DioException && e.type == DioExceptionType.cancel) ||
          e == 'paused';
      if (cancelled) {
        t.state = TaskState.paused;
      } else if (e is DioException &&
          e.response?.statusCode == 403 &&
          t.videoId != null &&
          !t.retried) {
        t.retried = true;
        try {
          _manifests.remove(t.videoId);
          final m = await yt.videos.streamsClient.getManifest(t.videoId!);
          _manifests[t.videoId!] = m;
          final all = <StreamInfo>[...m.muxed, ...m.audioOnly];
          final match = all.where((s) => s.tag == t.itag).toList();
          if (match.isNotEmpty) {
            t.url = match.first.url.toString();
            notifyListeners();
            return await _run(t);
          }
        } catch (_) {}
        t.state = TaskState.failed;
        t.error = 'انتهت صلاحية الرابط — أعد المحاولة';
      } else {
        t.state = TaskState.failed;
        t.error = friendlyError(e);
      }
    }
    t.speed = 0;
    _save();
    notifyListeners();
    _pump();
  }

  Future<void> _runDirect(DownloadTask t) async {
    final headers = <String, String>{
      'User-Agent': kDownloadUA,
      if (t.pageUrl != null) 'Referer': t.pageUrl!,
    };
    final part = File(t.partPath);
    final hasOldPart = await part.exists() && await part.length() > 0;

    if (t.multi && t.parts.isNotEmpty) {
      await _runMulti(t, t.totalBytes, headers);
      return;
    }

    final probe = await dio.get<ResponseBody>(
      t.url,
      cancelToken: t.token,
      options: Options(
        responseType: ResponseType.stream,
        headers: {...headers, 'Range': 'bytes=0-0'},
        validateStatus: (s) => s != null && s >= 200 && s < 400,
      ),
    );

    if (probe.statusCode == 200) {
      await _consumeFull(t, probe, part);
      return;
    }

    final cr = probe.headers.value('content-range') ?? '';
    final total = int.tryParse(cr.split('/').last) ?? -1;
    if (total > 0) t.totalBytes = total;
    await probe.data!.stream.drain<void>();

    if (!hasOldPart && parallel > 1 && total > 2 * 1024 * 1024) {
      try {
        await _runMulti(t, total, headers);
        return;
      } catch (e) {
        final cancelled =
            t.pauseRequested ||
            t.deleted ||
            (e is DioException && e.type == DioExceptionType.cancel) ||
            e == 'paused';
        final is403 = e is DioException && e.response?.statusCode == 403;
        if (cancelled || is403) rethrow;
        await _cleanParts(t);
        t.multi = false;
        t.parts.clear();
        t.receivedBytes = 0;
      }
    }
    await _runSingleRange(t, headers);
  }

  Future<void> _consumeFull(
    DownloadTask t,
    Response<ResponseBody> res,
    File part,
  ) async {
    if (await part.exists()) await part.delete();
    final cl = int.tryParse(res.headers.value('content-length') ?? '') ?? -1;
    if (cl > 0) t.totalBytes = cl;
    t.receivedBytes = 0;
    t.lastTick = 0;
    final raf = await part.open(mode: FileMode.append);
    try {
      await for (final chunk in res.data!.stream) {
        if (t.pauseRequested || t.deleted) {
          t.token?.cancel();
          throw 'paused';
        }
        await raf.writeFrom(chunk);
        t.receivedBytes += chunk.length;
      }
    } finally {
      await raf.close();
    }
  }

  Future<void> _runSingleRange(
    DownloadTask t,
    Map<String, String> headers,
  ) async {
    final part = File(t.partPath);
    var existing = await part.exists() ? await part.length() : 0;
    var attempt = 0;
    while (true) {
      if (t.pauseRequested || t.deleted) throw 'paused';
      try {
        final res = await dio.get<ResponseBody>(
          t.url,
          cancelToken: t.token,
          options: Options(
            responseType: ResponseType.stream,
            headers: {
              ...headers,
              if (existing > 0) 'Range': 'bytes=$existing-',
            },
            validateStatus: (s) => s != null && s >= 200 && s < 400,
          ),
        );
        if (existing > 0 && res.statusCode != 206) {
          existing = 0;
          if (await part.exists()) await part.delete();
        }
        final cl =
            int.tryParse(res.headers.value('content-length') ?? '') ?? -1;
        if (res.statusCode == 206) {
          final cr = res.headers.value('content-range') ?? '';
          final total = int.tryParse(cr.split('/').last);
          if (total != null && total > 0) {
            t.totalBytes = total;
          } else if (cl > 0) {
            t.totalBytes = cl + existing;
          }
        } else if (cl > 0) {
          t.totalBytes = cl;
        }
        t.receivedBytes = existing;
        t.lastTick = existing;
        final raf = await part.open(mode: FileMode.append);
        try {
          await for (final chunk in res.data!.stream) {
            if (t.pauseRequested || t.deleted) {
              t.token?.cancel();
              throw 'paused';
            }
            await raf.writeFrom(chunk);
            t.receivedBytes += chunk.length;
            existing = t.receivedBytes;
          }
        } finally {
          await raf.close();
        }
        return;
      } on DioException catch (e) {
        if (e.type == DioExceptionType.cancel || t.pauseRequested || t.deleted)
          rethrow;
        if (e.response?.statusCode == 403) rethrow;
        attempt++;
        if (attempt > 3) rethrow;
        await Future<void>.delayed(Duration(seconds: attempt * 2));
        existing = await part.exists() ? await part.length() : 0;
      }
    }
  }

  Future<void> _cleanParts(DownloadTask t) async {
    for (final p in t.parts) {
      final f = File('${t.partPath}.${p.index}');
      if (await f.exists()) await f.delete().catchError((_) => f);
    }
  }

  Future<void> _runMulti(
    DownloadTask t,
    int total,
    Map<String, String> headers,
  ) async {
    t.multi = true;
    final n = math.min(4, math.max(1, parallel));
    if (t.parts.isEmpty) {
      final chunk = (total / n).ceil();
      for (var i = 0; i < n; i++) {
        final start = i * chunk;
        final end = math.min(total - 1, start + chunk - 1);
        if (start <= end) t.parts.add(RangePart(i, start, end, 0));
      }
    }
    for (final p in t.parts) {
      final f = File('${t.partPath}.${p.index}');
      final len = p.end - p.start + 1;
      p.done = await f.exists() ? math.min(await f.length(), len) : 0;
    }
    t.receivedBytes = t.parts.fold<int>(0, (s, p) => s + p.done);
    t.lastTick = t.receivedBytes;

    Future<void> worker(RangePart p) async {
      try {
        await _multiWorker(t, p, headers);
      } catch (e) {
        _cancelAllTokens(t);
        rethrow;
      }
    }

    await Future.wait([for (final p in t.parts) worker(p)]);

    final out = File(t.partPath);
    if (await out.exists()) await out.delete();
    final sink = out.openWrite();
    try {
      for (final p in t.parts) {
        await sink.addStream(File('${t.partPath}.${p.index}').openRead());
      }
    } finally {
      await sink.close();
    }
    await _cleanParts(t);
    t.parts.clear();
    t.multi = false;
    t.receivedBytes = total;
  }

  Future<void> _multiWorker(
    DownloadTask t,
    RangePart p,
    Map<String, String> headers,
  ) async {
    final f = File('${t.partPath}.${p.index}');
    final len = p.end - p.start + 1;
    var attempt = 0;
    while (p.done < len) {
      if (t.pauseRequested || t.deleted) throw 'paused';
      final token = CancelToken();
      t.tokens.add(token);
      try {
        final from = p.start + p.done;
        final res = await dio.get<ResponseBody>(
          t.url,
          cancelToken: token,
          options: Options(
            responseType: ResponseType.stream,
            headers: {...headers, 'Range': 'bytes=$from-${p.end}'},
            validateStatus: (s) => s == 206 || s == 200,
          ),
        );
        final full = res.statusCode == 200;
        var abs = full ? 0 : from;
        final raf = await f.open(mode: FileMode.append);
        try {
          await for (final chunk in res.data!.stream) {
            if (t.pauseRequested || t.deleted) {
              token.cancel();
              throw 'paused';
            }
            var data = chunk;
            if (abs < from) {
              final skip = math.min(chunk.length, from - abs);
              abs += skip;
              data = chunk.sublist(skip);
              if (data.isEmpty) continue;
            }
            final take = math.min(data.length, (p.end + 1) - abs);
            if (take < data.length) data = data.sublist(0, take);
            if (data.isEmpty) break;
            await raf.writeFrom(data);
            p.done += data.length;
            abs += data.length;
            if (abs > p.end) break;
          }
        } finally {
          await raf.close();
        }
        t.tokens.remove(token);
        attempt = 0;
        if (p.done >= len) return;
      } on DioException catch (e) {
        t.tokens.remove(token);
        if (e.type == DioExceptionType.cancel || t.pauseRequested || t.deleted)
          rethrow;
        if (e.response?.statusCode == 403) rethrow;
        attempt++;
        if (attempt > 3) rethrow;
        await Future<void>.delayed(Duration(seconds: attempt * 2));
        p.done = await f.exists() ? math.min(await f.length(), len) : p.done;
      } catch (e) {
        t.tokens.remove(token);
        rethrow;
      }
    }
  }

  Future<void> _runHls(DownloadTask t) async {
    final info = await resolveHls(t.url, t.pageUrl);
    if (info.master) throw 'رابط رئيسي غير صالح للتنزيل المباشر';
    if (info.encrypted) throw 'البث محمي بالتشفير ولا يمكن تنزيله';
    if (info.live) throw 'بث مباشر — التنزيل للفيديوهات المسجلة فقط';

    final text = await _fetchText(t.url, t.pageUrl);
    final base = Uri.parse(t.url);
    final segs = <String>[];
    for (final raw in text.split('\n')) {
      final l = raw.trim();
      if (l.isNotEmpty && !l.startsWith('#'))
        segs.add(base.resolve(l).toString());
    }
    t.segCount = segs.length;
    final part = File(t.partPath);
    if (t.segIndex > 0 && !await part.exists()) t.segIndex = 0;
    if (t.segIndex == 0) {
      if (await part.exists()) await part.delete();
      t.receivedBytes = 0;
      if (info.init != null) {
        final r = await dio.get<List<int>>(
          info.init!,
          cancelToken: t.token,
          options: Options(
            responseType: ResponseType.bytes,
            headers: {if (t.pageUrl != null) 'Referer': t.pageUrl!},
          ),
        );
        await part.writeAsBytes(r.data!, flush: false);
        t.receivedBytes += r.data!.length;
      }
    }
    t.lastTick = t.receivedBytes;
    final raf = await part.open(mode: FileMode.append);
    try {
      for (var i = t.segIndex; i < segs.length; i++) {
        if (t.pauseRequested || t.deleted) throw 'paused';
        final r = await dio.get<List<int>>(
          segs[i],
          cancelToken: t.token,
          options: Options(
            responseType: ResponseType.bytes,
            headers: {if (t.pageUrl != null) 'Referer': t.pageUrl!},
            receiveTimeout: const Duration(seconds: 45),
          ),
        );
        await raf.writeFrom(r.data!);
        t.receivedBytes += r.data!.length;
        t.segIndex = i + 1;
      }
    } finally {
      await raf.close();
    }
    t.totalBytes = t.receivedBytes;
  }

  Future<void> _finalize(DownloadTask t) async {
    final part = File(t.partPath);
    if (!await part.exists()) throw 'اختفى الملف المؤقت';
    var target = t.filePath;
    if (await File(target).exists()) {
      final dot = t.filePath.lastIndexOf('.');
      target = await uniquePath(
        dirPath,
        t.filePath.substring(dirPath.length + 1, dot),
        t.ext,
      );
    }
    await part.rename(target);
    t.filePath = target;
    t.state = TaskState.completed;
    t.completedAt = DateTime.now();
    if (t.totalBytes <= 0) t.totalBytes = await File(target).length();
    t.receivedBytes = t.totalBytes;
    unawaited(HapticFeedback.mediumImpact());
    appSnack(
      'اكتمل: ${t.title}',
      icon: Icons.check_circle_rounded,
      color: C.mint,
      action: 'تشغيل',
      onAction: () =>
          openPlayer(path: t.filePath, title: t.title, audio: t.isAudio),
    );
  }

  void pause(DownloadTask t) {
    if (t.state == TaskState.queued) {
      t.state = TaskState.paused;
    } else if (t.running) {
      t.pauseRequested = true;
      t.state = TaskState.paused;
      _cancelAllTokens(t);
    }
    t.speed = 0;
    _save();
    notifyListeners();
    _pump();
  }

  void resume(DownloadTask t) {
    if (t.state == TaskState.paused || t.state == TaskState.failed) {
      t.error = null;
      t.state = TaskState.queued;
      _save();
      _pump();
    }
  }

  void retry(DownloadTask t) {
    t.retried = false;
    resume(t);
  }

  void pauseAll() {
    for (final t in activeTasks) {
      pause(t);
    }
  }

  void resumeAll() {
    for (final t in tasks) {
      if (t.state == TaskState.paused) t.state = TaskState.queued;
    }
    _save();
    _pump();
  }

  void cancelActive(DownloadTask t) {
    t.deleted = true;
    t.pauseRequested = true;
    _cancelAllTokens(t);
    tasks.remove(t);
    unawaited(() async {
      final part = File(t.partPath);
      if (await part.exists()) await part.delete().catchError((_) => part);
      for (final p in t.parts) {
        final f = File('${t.partPath}.${p.index}');
        if (await f.exists()) await f.delete().catchError((_) => f);
      }
    }());
    _save();
    notifyListeners();
    _pump();
    appSnack(
      'أُلغي التنزيل وحُذف الملف المؤقت',
      icon: Icons.delete_sweep_rounded,
      color: C.gold,
    );
  }

  void deleteWithUndo(DownloadTask t) {
    final index = tasks.indexOf(t);
    tasks.remove(t);
    _save();
    notifyListeners();
    var undone = false;
    final purge = Timer(const Duration(seconds: 5), () {
      if (undone) return;
      unawaited(
        File(t.filePath).exists().then((e) {
          if (e)
            unawaited(
              File(t.filePath).delete().catchError((_) => File(t.filePath)),
            );
        }),
      );
    });
    appSnack(
      'حُذف: ${t.title}',
      icon: Icons.delete_rounded,
      color: C.gold,
      action: 'تراجع',
      onAction: () {
        undone = true;
        purge.cancel();
        tasks.insert(math.min(math.max(0, index), tasks.length), t);
        _save();
        notifyListeners();
      },
    );
  }

  Future<void> clearCompleted() async {
    for (final t in completedTasks) {
      tasks.remove(t);
      final f = File(t.filePath);
      if (await f.exists()) await f.delete().catchError((_) => f);
    }
    _save();
    notifyListeners();
  }

  Future<bool> renameTask(DownloadTask t, String newName) async {
    newName = sanitizeName(newName);
    if (newName.isEmpty) return false;
    final newPath = await uniquePath(dirPath, newName, t.ext);
    final old = File(t.filePath);
    if (await old.exists()) await old.rename(newPath);
    t.filePath = newPath;
    t.partPath = '$newPath.part';
    t.title = newName;
    _save();
    notifyListeners();
    return true;
  }

  Future<(int, int)> cleanOrphanParts() async {
    var count = 0, bytes = 0;
    final owned = <String>{};
    for (final t in tasks) {
      owned.add(t.partPath);
      for (final p in t.parts) {
        owned.add('${t.partPath}.${p.index}');
      }
    }
    try {
      await for (final e in Directory(dirPath).list()) {
        if (e is File &&
            (e.path.endsWith('.part') ||
                RegExp(r'\.part\.\d+$').hasMatch(e.path)) &&
            !owned.contains(e.path)) {
          bytes += await e.length();
          await e.delete().catchError((_) => e);
          count++;
        }
      }
    } catch (_) {}
    return (count, bytes);
  }
}

final store = AppStore();

/* ═══════════════ 5) ودجت مشتركة ═══════════════ */

class Appear extends StatefulWidget {
  final int index;
  final Widget child;
  const Appear({super.key, required this.index, required this.child});
  @override
  State<Appear> createState() => _AppearState();
}

class _AppearState extends State<Appear> {
  bool on = false;
  @override
  void initState() {
    super.initState();
    Future.delayed(Duration(milliseconds: 40 + (widget.index % 8) * 60), () {
      if (mounted) setState(() => on = true);
    });
  }

  @override
  Widget build(BuildContext context) => AnimatedOpacity(
    opacity: on ? 1 : 0,
    duration: const Duration(milliseconds: 420),
    curve: Curves.easeOutCubic,
    child: AnimatedSlide(
      offset: on ? Offset.zero : const Offset(0, .08),
      duration: const Duration(milliseconds: 420),
      curve: Curves.easeOutCubic,
      child: widget.child,
    ),
  );
}

class _SlideGrad extends GradientTransform {
  final double t;
  const _SlideGrad(this.t);
  @override
  Matrix4? transform(Rect bounds, {TextDirection? textDirection}) =>
      Matrix4.translationValues((t * 2 - 1) * bounds.width * 1.2, 0, 0);
}

class Shimmer extends StatefulWidget {
  final double? width, height;
  final double radius;
  const Shimmer({super.key, this.width, this.height, this.radius = 14});
  @override
  State<Shimmer> createState() => _ShimmerState();
}

class _ShimmerState extends State<Shimmer> with SingleTickerProviderStateMixin {
  late final AnimationController c = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1300),
  )..repeat();
  @override
  void dispose() {
    c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: c,
    builder: (_, __) => ShaderMask(
      blendMode: BlendMode.srcATop,
      shaderCallback: (b) => LinearGradient(
        colors: const [C.surface, Color(0xFF232A55), C.surface],
        stops: const [.35, .5, .65],
        transform: _SlideGrad(c.value),
      ).createShader(b),
      child: Container(
        width: widget.width,
        height: widget.height,
        decoration: BoxDecoration(
          color: C.surface,
          borderRadius: BorderRadius.circular(widget.radius),
        ),
      ),
    ),
  );
}

class PulseBar extends StatefulWidget {
  final List<Color> colors;
  const PulseBar({super.key, required this.colors});
  @override
  State<PulseBar> createState() => _PulseBarState();
}

class _PulseBarState extends State<PulseBar>
    with SingleTickerProviderStateMixin {
  late final AnimationController c = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 900),
  )..repeat(reverse: true);
  @override
  void dispose() {
    c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: c,
    builder: (_, __) => Opacity(
      opacity: .35 + c.value * .55,
      child: Container(
        decoration: BoxDecoration(
          gradient: LinearGradient(colors: widget.colors),
          borderRadius: BorderRadius.circular(99),
        ),
      ),
    ),
  );
}

class GradientBar extends StatelessWidget {
  final double fraction;
  final List<Color> colors;
  final double height;
  const GradientBar({
    super.key,
    required this.fraction,
    this.colors = C.fireGrad,
    this.height = 7,
  });
  @override
  Widget build(BuildContext context) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(99),
      child: Container(
        height: height,
        color: C.line.withValues(alpha: .55),
        child: fraction < 0
            ? PulseBar(colors: colors)
            : TweenAnimationBuilder<double>(
                tween: Tween<double>(
                  begin: 0,
                  end: fraction.clamp(0.0, 1.0).toDouble(),
                ),
                duration: const Duration(milliseconds: 420),
                curve: Curves.easeOut,
                builder: (_, v, __) => Align(
                  alignment: Alignment.centerLeft,
                  child: FractionallySizedBox(
                    widthFactor: v.clamp(0.004, 1.0).toDouble(),
                    child: Container(
                      decoration: BoxDecoration(
                        gradient: LinearGradient(colors: colors),
                        borderRadius: BorderRadius.circular(99),
                        boxShadow: [
                          BoxShadow(
                            color: colors.first.withValues(alpha: .5),
                            blurRadius: 8,
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
      ),
    );
  }
}

class GlowBg extends StatelessWidget {
  const GlowBg({super.key});
  @override
  Widget build(BuildContext context) => IgnorePointer(
    child: Stack(
      children: [
        Positioned(
          top: -140,
          right: -90,
          child: _glow(320, C.violet.withValues(alpha: .28)),
        ),
        Positioned(
          top: 60,
          left: -120,
          child: _glow(280, C.primary.withValues(alpha: .20)),
        ),
      ],
    ),
  );
  Widget _glow(double s, Color c) => Container(
    width: s,
    height: s,
    decoration: BoxDecoration(
      shape: BoxShape.circle,
      gradient: RadialGradient(colors: [c, c.withValues(alpha: 0)]),
    ),
  );
}

class SheetShell extends StatelessWidget {
  final Widget child;
  const SheetShell({super.key, required this.child});
  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.only(
        bottom: MediaQuery.of(context).viewInsets.bottom,
      ),
      child: Container(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.of(context).size.height * .86,
        ),
        decoration: const BoxDecoration(
          color: C.surface,
          borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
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
                borderRadius: BorderRadius.circular(99),
              ),
            ),
            Flexible(
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(20, 14, 20, 26),
                child: child,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

Future<T?> showAppSheet<T>(BuildContext context, WidgetBuilder builder) {
  return showModalBottomSheet<T>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: Colors.transparent,
    barrierColor: C.scrim,
    builder: (c) => SheetShell(child: builder(c)),
  );
}

class GradientCircle extends StatelessWidget {
  final IconData icon;
  final List<Color> colors;
  final double size;
  final VoidCallback? onTap;
  const GradientCircle({
    super.key,
    required this.icon,
    this.colors = C.fireGrad,
    this.size = 34,
    this.onTap,
  });
  @override
  Widget build(BuildContext context) => GestureDetector(
    onTap: onTap,
    child: Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        gradient: LinearGradient(
          colors: colors,
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        boxShadow: [
          BoxShadow(
            color: colors.first.withValues(alpha: .4),
            blurRadius: 10,
            offset: const Offset(0, 3),
          ),
        ],
      ),
      child: Icon(icon, size: size * .52, color: Colors.white),
    ),
  );
}

class ChipTag extends StatelessWidget {
  final String text;
  final Color color;
  const ChipTag(this.text, this.color, {super.key});
  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
    decoration: BoxDecoration(
      color: color.withValues(alpha: .14),
      borderRadius: BorderRadius.circular(8),
      border: Border.all(color: color.withValues(alpha: .4)),
    ),
    child: Text(
      text,
      style: TextStyle(
        color: color,
        fontSize: 10.5,
        fontWeight: FontWeight.w800,
      ),
    ),
  );
}

class EmptyState extends StatelessWidget {
  final IconData icon;
  final String title, sub;
  final String? action;
  final VoidCallback? onAction;
  const EmptyState({
    super.key,
    required this.icon,
    required this.title,
    required this.sub,
    this.action,
    this.onAction,
  });
  @override
  Widget build(BuildContext context) => Center(
    child: Padding(
      padding: const EdgeInsets.all(30),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 92,
            height: 92,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              gradient: LinearGradient(
                colors: [
                  C.violet.withValues(alpha: .25),
                  C.primary.withValues(alpha: .2),
                ],
              ),
              border: Border.all(color: C.line),
            ),
            child: Icon(icon, size: 42, color: C.violet),
          ),
          const SizedBox(height: 18),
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
          if (action != null) ...[
            const SizedBox(height: 18),
            GestureDetector(
              onTap: onAction,
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 22,
                  vertical: 11,
                ),
                decoration: BoxDecoration(
                  gradient: const LinearGradient(colors: C.fireGrad),
                  borderRadius: BorderRadius.circular(14),
                  boxShadow: [
                    BoxShadow(
                      color: C.primary.withValues(alpha: .35),
                      blurRadius: 14,
                    ),
                  ],
                ),
                child: Text(
                  action!,
                  style: const TextStyle(
                    color: Colors.white,
                    fontWeight: FontWeight.w800,
                    fontSize: 13,
                  ),
                ),
              ),
            ),
          ],
        ],
      ),
    ),
  );
}

class ErrorPane extends StatelessWidget {
  final String msg;
  final VoidCallback onRetry;
  const ErrorPane({super.key, required this.msg, required this.onRetry});
  @override
  Widget build(BuildContext context) => EmptyState(
    icon: Icons.wifi_off_rounded,
    title: 'تعذر الجلب',
    sub: msg,
    action: 'إعادة المحاولة',
    onAction: onRetry,
  );
}

class SectionTitle extends StatelessWidget {
  final String text;
  final Widget? trailing;
  const SectionTitle(this.text, {super.key, this.trailing});
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(2, 18, 2, 10),
    child: Row(
      children: [
        Container(
          width: 4,
          height: 18,
          decoration: BoxDecoration(
            gradient: const LinearGradient(
              colors: C.fireGrad,
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
            ),
            borderRadius: BorderRadius.circular(99),
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            text,
            style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w900),
          ),
        ),
        if (trailing != null) trailing!,
      ],
    ),
  );
}

class SmartThumb extends StatelessWidget {
  final DownloadTask task;
  final int cacheWidth;
  const SmartThumb({super.key, required this.task, this.cacheWidth = 360});
  @override
  Widget build(BuildContext context) {
    if (!task.isAudio && task.thumbUrl != null) {
      return Image.network(
        task.thumbUrl!,
        fit: BoxFit.cover,
        cacheWidth: cacheWidth,
        errorBuilder: (_, __, ___) => _grad(),
      );
    }
    return _grad();
  }

  Widget _grad() => Container(
    decoration: BoxDecoration(
      gradient: LinearGradient(
        colors: task.isAudio
            ? [C.violet.withValues(alpha: .5), C.cyan.withValues(alpha: .3)]
            : [C.primary.withValues(alpha: .4), C.ember.withValues(alpha: .25)],
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
      ),
    ),
    child: Icon(
      task.isAudio ? Icons.music_note_rounded : Icons.movie_rounded,
      color: Colors.white,
      size: 26,
    ),
  );
}

/* ═══════════════ 6) الجذر + التنقل ═══════════════ */

class RootShell extends StatefulWidget {
  const RootShell({super.key});
  @override
  State<RootShell> createState() => _RootShellState();
}

class _RootShellState extends State<RootShell> {
  int index = 0;
  @override
  void initState() {
    super.initState();
    AppNav.tab.addListener(_onTab);
  }

  void _onTab() {
    if (mounted) setState(() => index = AppNav.tab.value);
  }

  @override
  void dispose() {
    AppNav.tab.removeListener(_onTab);
    super.dispose();
  }

  Future<void> _onPop(bool didPop, Object? result) async {
    if (didPop) return;
    if (index == 1 && store.webController != null) {
      final can = await store.webController!.canGoBack();
      if (can) {
        unawaited(store.webController!.goBack());
        return;
      }
    }
    if (index != 0) {
      setState(() => index = 0);
      AppNav.tab.value = 0;
      return;
    }
    unawaited(SystemNavigator.pop());
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: _onPop,
      child: Scaffold(
        extendBody: true,
        body: IndexedStack(
          index: index,
          children: const [
            HomeTab(),
            BrowserTab(),
            DownloadsTab(),
            LibraryTab(),
          ],
        ),
        bottomNavigationBar: _navBar(),
      ),
    );
  }

  Widget _navBar() {
    const items = [
      (Icons.explore_rounded, 'استكشاف'),
      (Icons.public_rounded, 'المتصفح'),
      (Icons.download_rounded, 'التنزيلات'),
      (Icons.video_library_rounded, 'مكتبتي'),
    ];
    return ListenableBuilder(
      listenable: store,
      builder: (_, __) => SafeArea(
        top: false,
        child: Container(
          margin: const EdgeInsets.fromLTRB(14, 0, 14, 10),
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
          decoration: BoxDecoration(
            color: C.surfaceHi.withValues(alpha: .96),
            borderRadius: BorderRadius.circular(26),
            border: Border.all(color: C.line),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: .5),
                blurRadius: 24,
                offset: const Offset(0, 8),
              ),
              BoxShadow(color: C.violet.withValues(alpha: .12), blurRadius: 30),
            ],
          ),
          child: Row(
            children: List.generate(items.length, (i) {
              final active = i == index;
              final badge = i == 2 ? store.badgeCount : 0;
              return Expanded(
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () {
                    setState(() => index = i);
                    AppNav.tab.value = i;
                  },
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 260),
                    curve: Curves.easeOutCubic,
                    padding: const EdgeInsets.symmetric(vertical: 7),
                    decoration: BoxDecoration(
                      gradient: active
                          ? LinearGradient(
                              colors: [
                                C.primary.withValues(alpha: .22),
                                C.violet.withValues(alpha: .18),
                              ],
                            )
                          : null,
                      borderRadius: BorderRadius.circular(18),
                      border: active
                          ? Border.all(color: C.primary.withValues(alpha: .4))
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
                                colors: active ? C.fireGrad : [C.dim, C.dim],
                              ).createShader(b),
                              child: Icon(
                                items[i].$1,
                                size: 23,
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
                                    color: C.mint,
                                    borderRadius: BorderRadius.circular(99),
                                  ),
                                  child: Text(
                                    '$badge',
                                    style: const TextStyle(
                                      fontSize: 9.5,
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
                          items[i].$2,
                          style: TextStyle(
                            fontSize: 10.5,
                            fontWeight: active
                                ? FontWeight.w900
                                : FontWeight.w600,
                            color: active ? C.text : C.dim,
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
      ),
    );
  }
}

/* ═══════════════ 7) الاستكشاف ═══════════════ */

class HomeTab extends StatefulWidget {
  const HomeTab({super.key});
  @override
  State<HomeTab> createState() => _HomeTabState();
}

class _HomeTabState extends State<HomeTab> {
  final searchCtrl = TextEditingController();
  String? clipUrl;

  @override
  void initState() {
    super.initState();
    _checkClipboard();
  }

  Future<void> _checkClipboard() async {
    try {
      final data = await Clipboard.getData('text/plain');
      final text = data?.text?.trim() ?? '';
      final url = RegExp(
        r'https?://[^\s]+',
        caseSensitive: false,
      ).firstMatch(text)?.group(0);
      if (url != null &&
          (VideoId.parseVideoId(url) != null || _mediaExt.hasMatch(url)) &&
          mounted) {
        setState(() => clipUrl = url);
      }
    } catch (_) {}
  }

  @override
  void dispose() {
    searchCtrl.dispose();
    super.dispose();
  }

  Future<void> _pasteLink() async {
    final data = await Clipboard.getData('text/plain');
    final text = data?.text?.trim() ?? '';
    if (!mounted) return;
    if (text.isEmpty) {
      appSnack(
        'الحافظة فارغة — انسخ رابط فيديو أولًا',
        icon: Icons.content_paste_rounded,
        color: C.gold,
      );
      return;
    }
    await store.smartHandle(text);
  }

  void _submit(String q) {
    q = q.trim();
    if (q.isEmpty) return;
    final listId = Uri.tryParse(q)?.queryParameters['list'];
    if (listId != null &&
        listId.isNotEmpty &&
        VideoId.parseVideoId(q) == null) {
      showAppSheet(context, (_) => PlaylistSheet(url: q));
      return;
    }
    final id = VideoId.parseVideoId(q);
    if (id != null) {
      openYoutubeSheet(context, id);
    } else {
      unawaited(store.runSearch(q));
    }
  }

  Future<void> _refresh() async {
    if (store.searchQuery != null) {
      await store.runSearch(store.searchQuery!);
    } else {
      await store.loadFeed(store.activeCat, force: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Stack(
      children: [
        const GlowBg(),
        SafeArea(
          bottom: false,
          child: ListenableBuilder(
            listenable: store,
            builder: (_, __) {
              final searching = store.searchQuery != null;
              return RefreshIndicator(
                color: C.primary,
                backgroundColor: C.surfaceHi,
                onRefresh: _refresh,
                child: CustomScrollView(
                  slivers: [
                    SliverToBoxAdapter(child: _header()),
                    if (clipUrl != null)
                      SliverToBoxAdapter(child: _clipBanner()),
                    SliverToBoxAdapter(child: _searchField()),
                    if (!searching && store.searchHistory.isNotEmpty)
                      SliverToBoxAdapter(child: _history()),
                    if (!searching) SliverToBoxAdapter(child: _cats()),
                    SliverToBoxAdapter(
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 16),
                        child: SectionTitle(
                          searching
                              ? 'نتائج «${store.searchQuery}» (${store.searchResults.length})'
                              : '${store.activeCat.emoji} ${store.activeCat.label}',
                          trailing: searching
                              ? GestureDetector(
                                  onTap: () {
                                    searchCtrl.clear();
                                    store.clearSearch();
                                  },
                                  child: const ChipTag('عودة للرائج ✕', C.cyan),
                                )
                              : GestureDetector(
                                  onTap: () => store.loadFeed(
                                    store.activeCat,
                                    force: true,
                                  ),
                                  child: const Icon(
                                    Icons.refresh_rounded,
                                    color: C.dim,
                                    size: 20,
                                  ),
                                ),
                        ),
                      ),
                    ),
                    _feedSliver(searching),
                    const SliverToBoxAdapter(child: SizedBox(height: 130)),
                  ],
                ),
              );
            },
          ),
        ),
      ],
    );
  }

  Widget _history() => SizedBox(
    height: 40,
    child: ListView(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
      scrollDirection: Axis.horizontal,
      children: [
        GestureDetector(
          onTap: store.clearHistory,
          child: Container(
            margin: const EdgeInsets.only(left: 8),
            padding: const EdgeInsets.symmetric(horizontal: 10),
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: C.danger.withValues(alpha: .12),
              borderRadius: BorderRadius.circular(11),
              border: Border.all(color: C.danger.withValues(alpha: .35)),
            ),
            child: const Icon(
              Icons.delete_sweep_rounded,
              color: C.danger,
              size: 16,
            ),
          ),
        ),
        for (final h in store.searchHistory)
          GestureDetector(
            onTap: () {
              searchCtrl.text = h;
              unawaited(store.runSearch(h));
            },
            child: Container(
              margin: const EdgeInsets.only(left: 8),
              padding: const EdgeInsets.symmetric(horizontal: 12),
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: C.surfaceHi,
                borderRadius: BorderRadius.circular(11),
                border: Border.all(color: C.line),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(Icons.history_rounded, color: C.dim, size: 14),
                  const SizedBox(width: 5),
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 140),
                    child: Text(
                      h,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 11.5,
                        color: C.dim,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
      ],
    ),
  );

  Widget _clipBanner() => Padding(
    padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
    child: Container(
      padding: const EdgeInsets.fromLTRB(12, 10, 8, 10),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          colors: [
            C.violet.withValues(alpha: .22),
            C.cyan.withValues(alpha: .14),
          ],
        ),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: C.violet.withValues(alpha: .45)),
      ),
      child: Row(
        children: [
          const Icon(Icons.content_paste_go_rounded, color: C.cyan, size: 22),
          const SizedBox(width: 10),
          const Expanded(
            child: Text(
              'رابط فيديو في الحافظة — تنزيل فوري؟',
              style: TextStyle(fontWeight: FontWeight.w800, fontSize: 12.5),
            ),
          ),
          GestureDetector(
            onTap: () {
              final u = clipUrl!;
              setState(() => clipUrl = null);
              unawaited(store.smartHandle(u));
            },
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
              decoration: BoxDecoration(
                gradient: const LinearGradient(colors: C.fireGrad),
                borderRadius: BorderRadius.circular(11),
              ),
              child: const Text(
                'تنزيل',
                style: TextStyle(
                  color: Colors.white,
                  fontWeight: FontWeight.w900,
                  fontSize: 12,
                ),
              ),
            ),
          ),
          IconButton(
            onPressed: () => setState(() => clipUrl = null),
            icon: const Icon(Icons.close_rounded, color: C.dim, size: 18),
          ),
        ],
      ),
    ),
  );

  Widget _header() => Padding(
    padding: const EdgeInsets.fromLTRB(16, 14, 16, 4),
    child: Row(
      children: [
        Container(
          width: 44,
          height: 44,
          decoration: BoxDecoration(
            gradient: const LinearGradient(
              colors: C.fireGrad,
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
            ),
            borderRadius: BorderRadius.circular(15),
            boxShadow: [
              BoxShadow(
                color: C.primary.withValues(alpha: .45),
                blurRadius: 16,
                offset: const Offset(0, 4),
              ),
            ],
          ),
          child: const Icon(Icons.bolt_rounded, color: Colors.white, size: 26),
        ),
        const SizedBox(width: 12),
        const Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'لـقـطـة',
                style: TextStyle(
                  fontSize: 24,
                  fontWeight: FontWeight.w900,
                  height: 1.1,
                ),
              ),
              Text(
                'حمّل أي فيديو من أي موقع',
                style: TextStyle(
                  color: C.dim,
                  fontSize: 11.5,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
        ),
        _headBtn(Icons.content_paste_go_rounded, C.cyan, _pasteLink),
        const SizedBox(width: 8),
        _headBtn(
          Icons.tune_rounded,
          C.violet,
          () => showAppSheet(context, (_) => const SettingsSheet()),
        ),
      ],
    ),
  );

  Widget _headBtn(IconData i, Color c, VoidCallback onTap) => GestureDetector(
    onTap: onTap,
    child: Container(
      width: 40,
      height: 40,
      decoration: BoxDecoration(
        color: C.surfaceHi,
        borderRadius: BorderRadius.circular(13),
        border: Border.all(color: c.withValues(alpha: .35)),
      ),
      child: Icon(i, color: c, size: 20),
    ),
  );

  Widget _searchField() => Padding(
    padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
    child: Container(
      decoration: BoxDecoration(
        color: C.surfaceHi,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: C.line),
        boxShadow: [
          BoxShadow(color: C.violet.withValues(alpha: .08), blurRadius: 18),
        ],
      ),
      child: TextField(
        controller: searchCtrl,
        onSubmitted: _submit,
        textInputAction: TextInputAction.search,
        style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
        decoration: InputDecoration(
          hintText: 'ابحث في يوتيوب أو الصق رابط فيديو / قائمة…',
          hintStyle: const TextStyle(color: C.dim, fontSize: 13),
          prefixIcon: const Icon(Icons.search_rounded, color: C.primary),
          suffixIcon: ValueListenableBuilder<TextEditingValue>(
            valueListenable: searchCtrl,
            builder: (_, v, __) => v.text.isEmpty
                ? const SizedBox.shrink()
                : IconButton(
                    icon: const Icon(
                      Icons.close_rounded,
                      color: C.dim,
                      size: 19,
                    ),
                    onPressed: () {
                      searchCtrl.clear();
                      store.clearSearch();
                    },
                  ),
          ),
          border: InputBorder.none,
          contentPadding: const EdgeInsets.symmetric(vertical: 14),
        ),
      ),
    ),
  );

  Widget _cats() => SizedBox(
    height: 46,
    child: ListView.separated(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
      scrollDirection: Axis.horizontal,
      itemCount: kCats.length,
      separatorBuilder: (_, __) => const SizedBox(width: 8),
      itemBuilder: (_, i) {
        final cat = kCats[i];
        final active = cat == store.activeCat;
        return GestureDetector(
          onTap: () => store.loadFeed(cat),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 240),
            padding: const EdgeInsets.symmetric(horizontal: 14),
            alignment: Alignment.center,
            decoration: BoxDecoration(
              gradient: active
                  ? const LinearGradient(colors: C.fireGrad)
                  : null,
              color: active ? null : C.surface,
              borderRadius: BorderRadius.circular(13),
              border: Border.all(color: active ? Colors.transparent : C.line),
              boxShadow: active
                  ? [
                      BoxShadow(
                        color: C.primary.withValues(alpha: .35),
                        blurRadius: 10,
                      ),
                    ]
                  : null,
            ),
            child: Text(
              '${cat.emoji} ${cat.label}',
              style: TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w800,
                color: active ? Colors.white : C.dim,
              ),
            ),
          ),
        );
      },
    ),
  );

  Widget _feedSliver(bool searching) {
    final loading = searching ? store.searchLoading : store.feedLoading;
    final error = searching ? store.searchError : store.feedError;
    final items = searching ? store.searchResults : store.feed;
    final w = MediaQuery.of(context).size.width;
    final cols = w > 900 ? 4 : (w > 620 ? 3 : 2);
    final gridDelegate = SliverGridDelegateWithFixedCrossAxisCount(
      crossAxisCount: cols,
      childAspectRatio: .78,
      crossAxisSpacing: 12,
      mainAxisSpacing: 12,
    );

    if (loading) {
      return SliverPadding(
        padding: const EdgeInsets.symmetric(horizontal: 16),
        sliver: SliverGrid(
          gridDelegate: gridDelegate,
          delegate: SliverChildBuilderDelegate(
            (_, i) => const Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                AspectRatio(aspectRatio: 16 / 9, child: Shimmer(radius: 18)),
                SizedBox(height: 10),
                Shimmer(height: 14),
                SizedBox(height: 8),
                Shimmer(height: 14, width: 120),
              ],
            ),
            childCount: 6,
          ),
        ),
      );
    }
    if (error != null) {
      return SliverFillRemaining(
        hasScrollBody: false,
        child: ErrorPane(
          msg: error,
          onRetry: () => searching
              ? store.runSearch(store.searchQuery!)
              : store.loadFeed(store.activeCat, force: true),
        ),
      );
    }
    if (items.isEmpty) {
      return const SliverFillRemaining(
        hasScrollBody: false,
        child: EmptyState(
          icon: Icons.search_off_rounded,
          title: 'لا نتائج',
          sub: 'جرّب كلمات مختلفة أو الصق رابط الفيديو مباشرة.',
          action: null,
          onAction: null,
        ),
      );
    }
    return SliverPadding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      sliver: SliverGrid(
        gridDelegate: gridDelegate,
        delegate: SliverChildBuilderDelegate(
          (_, i) => Appear(
            index: i,
            child: VideoCard(video: items[i]),
          ),
          childCount: items.length,
        ),
      ),
    );
  }
}

class VideoCard extends StatelessWidget {
  final FeedVideo video;
  const VideoCard({super.key, required this.video});
  @override
  Widget build(BuildContext context) {
    final busy = store.quickBusy.contains(video.id);
    return Material(
      color: C.surface,
      borderRadius: BorderRadius.circular(20),
      child: InkWell(
        borderRadius: BorderRadius.circular(20),
        onTap: () => openYoutubeSheet(context, video.id),
        child: Container(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(20),
            border: Border.all(color: C.line),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              AspectRatio(
                aspectRatio: 16 / 9,
                child: ClipRRect(
                  borderRadius: const BorderRadius.vertical(
                    top: Radius.circular(19),
                  ),
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      Image.network(
                        video.thumb,
                        fit: BoxFit.cover,
                        cacheWidth: 360,
                        loadingBuilder: (_, c, p) =>
                            p == null ? c : const Shimmer(radius: 0),
                        errorBuilder: (_, __, ___) => Container(
                          decoration: const BoxDecoration(
                            gradient: LinearGradient(
                              colors: [C.surfaceHi, C.surface],
                            ),
                          ),
                          child: const Icon(
                            Icons.movie_rounded,
                            color: C.dim,
                            size: 34,
                          ),
                        ),
                      ),
                      const DecoratedBox(
                        decoration: BoxDecoration(
                          gradient: LinearGradient(
                            begin: Alignment.bottomCenter,
                            end: Alignment.topCenter,
                            colors: [Colors.black54, Colors.transparent],
                            stops: [0, .45],
                          ),
                        ),
                      ),
                      Positioned(
                        bottom: 6,
                        left: 6,
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 6,
                            vertical: 2,
                          ),
                          decoration: BoxDecoration(
                            color: Colors.black.withValues(alpha: .72),
                            borderRadius: BorderRadius.circular(7),
                          ),
                          child: Text(
                            fmtDur(video.duration),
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
                      height: 38,
                      child: Text(
                        video.title,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w800,
                          height: 1.45,
                        ),
                      ),
                    ),
                    const SizedBox(height: 5),
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            video.author,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              color: C.dim,
                              fontSize: 10.5,
                            ),
                          ),
                        ),
                        busy
                            ? const SizedBox(
                                width: 28,
                                height: 28,
                                child: Padding(
                                  padding: EdgeInsets.all(4),
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2.4,
                                    color: C.primary,
                                  ),
                                ),
                              )
                            : GradientCircle(
                                icon: Icons.download_rounded,
                                size: 28,
                                onTap: () => store.quickDownload(video.id),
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

/* ═══════════════ 8) ورقة الجودات + قائمة التشغيل ═══════════════ */

void openYoutubeSheet(BuildContext context, String videoId) {
  showAppSheet(context, (_) => QualitySheet(videoId: videoId));
}

class QualitySheet extends StatefulWidget {
  final String videoId;
  const QualitySheet({super.key, required this.videoId});
  @override
  State<QualitySheet> createState() => _QualitySheetState();
}

class _QualitySheetState extends State<QualitySheet> {
  late Future<YtBundle> future = store.bundle(widget.videoId);
  @override
  Widget build(BuildContext context) {
    return FutureBuilder<YtBundle>(
      future: future,
      builder: (_, snap) {
        if (snap.connectionState != ConnectionState.done) {
          return const Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  Shimmer(width: 120, height: 70),
                  SizedBox(width: 12),
                  Expanded(child: Shimmer(height: 70)),
                ],
              ),
              SizedBox(height: 16),
              Shimmer(height: 58),
              SizedBox(height: 10),
              Shimmer(height: 58),
            ],
          );
        }
        if (snap.hasError) {
          return ErrorPane(
            msg: friendlyError(snap.error!),
            onRetry: () =>
                setState(() => future = store.bundle(widget.videoId)),
          );
        }
        final b = snap.data!;
        final v = b.video;
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(14),
                  child: SizedBox(
                    width: 122,
                    height: 70,
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        Image.network(
                          v.thumbnails.highResUrl,
                          fit: BoxFit.cover,
                          cacheWidth: 360,
                          errorBuilder: (_, __, ___) =>
                              Container(color: C.surfaceHi),
                        ),
                        if (b.muxed.isNotEmpty)
                          Center(
                            child: GradientCircle(
                              icon: Icons.play_arrow_rounded,
                              size: 34,
                              colors: C.neonGrad,
                              onTap: () {
                                Navigator.pop(context);
                                openPlayer(
                                  url: b.muxed.first.url.toString(),
                                  title: v.title,
                                );
                              },
                            ),
                          ),
                      ],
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
                          fontSize: 14,
                          fontWeight: FontWeight.w900,
                          height: 1.5,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        '${v.author} • ${fmtDur(v.duration)}',
                        style: const TextStyle(color: C.dim, fontSize: 11.5),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            GestureDetector(
              onTap: () {
                Navigator.pop(context);
                store.quickDownload(v.id.value);
              },
              child: Container(
                width: double.infinity,
                padding: const EdgeInsets.symmetric(vertical: 13),
                decoration: BoxDecoration(
                  gradient: const LinearGradient(colors: C.fireGrad),
                  borderRadius: BorderRadius.circular(15),
                  boxShadow: [
                    BoxShadow(
                      color: C.primary.withValues(alpha: .4),
                      blurRadius: 16,
                    ),
                  ],
                ),
                child: const Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(Icons.bolt_rounded, color: Colors.white, size: 20),
                    SizedBox(width: 8),
                    Text(
                      'تنزيل سريع بأفضل جودة',
                      style: TextStyle(
                        color: Colors.white,
                        fontWeight: FontWeight.w900,
                        fontSize: 14,
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const SectionTitle('أو اختر الجودة بنفسك'),
            if (b.muxed.isEmpty)
              const Text(
                'لا تتوفر جودات مدمجة لهذا الفيديو.',
                style: TextStyle(color: C.dim, fontSize: 12),
              ),
            for (final s in b.muxed)
              _QualityTile(
                icon: Icons.videocam_rounded,
                colors: C.fireGrad,
                title: '${s.qualityLabel} • ${s.container.name.toUpperCase()}',
                sub:
                    '${fmtBytes(s.size.totalBytes)} • ${s.framerate.framesPerSecond.toInt()}fps',
                onTap: () {
                  Navigator.pop(context);
                  unawaited(store.enqueueYoutube(b, s, audio: false));
                },
              ),
            const SectionTitle('صوت فقط'),
            for (final s in b.audio.take(2))
              _QualityTile(
                icon: Icons.graphic_eq_rounded,
                colors: C.neonGrad,
                title:
                    '${s.bitrate.bitsPerSecond ~/ 1000} kbps • ${s.container.name.toUpperCase()}',
                sub: fmtBytes(s.size.totalBytes),
                onTap: () {
                  Navigator.pop(context);
                  unawaited(store.enqueueYoutube(b, s, audio: true));
                },
              ),
          ],
        );
      },
    );
  }
}

class _QualityTile extends StatelessWidget {
  final IconData icon;
  final List<Color> colors;
  final String title, sub;
  final VoidCallback onTap;
  const _QualityTile({
    required this.icon,
    required this.colors,
    required this.title,
    required this.sub,
    required this.onTap,
  });
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 10),
    child: Material(
      color: C.surfaceHi,
      borderRadius: BorderRadius.circular(16),
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: C.line),
          ),
          child: Row(
            children: [
              Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    colors: [
                      colors.first.withValues(alpha: .25),
                      colors.last.withValues(alpha: .18),
                    ],
                  ),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: colors.first.withValues(alpha: .4)),
                ),
                child: Icon(icon, color: colors.first, size: 20),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: const TextStyle(
                        fontWeight: FontWeight.w800,
                        fontSize: 13.5,
                      ),
                    ),
                    Text(
                      sub,
                      style: const TextStyle(color: C.dim, fontSize: 11),
                    ),
                  ],
                ),
              ),
              GradientCircle(
                icon: Icons.download_rounded,
                colors: colors,
                size: 32,
                onTap: onTap,
              ),
            ],
          ),
        ),
      ),
    ),
  );
}

class PlaylistSheet extends StatefulWidget {
  final String url;
  const PlaylistSheet({super.key, required this.url});
  @override
  State<PlaylistSheet> createState() => _PlaylistSheetState();
}

class _PlaylistSheetState extends State<PlaylistSheet> {
  late Future<List<FeedVideo>> future;
  final selected = <String>{};
  bool downloading = false;

  @override
  void initState() {
    super.initState();
    future = store.playlistVideos(widget.url);
    unawaited(_loadSel());
  }

  Future<void> _loadSel() async {
    try {
      final v = await future;
      if (mounted) setState(() => selected.addAll(v.map((e) => e.id)));
    } catch (_) {}
  }

  void _retry() {
    setState(() {
      future = store.playlistVideos(widget.url);
    });
    unawaited(_loadSel());
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<List<FeedVideo>>(
      future: future,
      builder: (_, snap) {
        if (snap.connectionState != ConnectionState.done) {
          return const Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Shimmer(height: 24, width: 220),
              SizedBox(height: 14),
              Shimmer(height: 56),
              SizedBox(height: 10),
              Shimmer(height: 56),
              SizedBox(height: 10),
              Shimmer(height: 56),
            ],
          );
        }
        if (snap.hasError) {
          return ErrorPane(msg: friendlyError(snap.error!), onRetry: _retry);
        }
        final vids = snap.data!;
        if (vids.isEmpty) {
          return const EmptyState(
            icon: Icons.playlist_remove_rounded,
            title: 'قائمة فارغة',
            sub: 'لم يُعثر على فيديوهات في هذه القائمة.',
            action: null,
            onAction: null,
          );
        }
        final allSelected = selected.length == vids.length;
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Icon(
                  Icons.playlist_play_rounded,
                  color: C.violet,
                  size: 24,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'قائمة التشغيل (${vids.length})',
                    style: const TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w900,
                    ),
                  ),
                ),
                GestureDetector(
                  onTap: () => setState(() {
                    if (allSelected) {
                      selected.clear();
                    } else {
                      selected.addAll(vids.map((e) => e.id));
                    }
                  }),
                  child: ChipTag(
                    allSelected ? 'إلغاء الكل' : 'تحديد الكل',
                    C.cyan,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            for (final v in vids)
              GestureDetector(
                onTap: () => setState(() {
                  if (selected.contains(v.id)) {
                    selected.remove(v.id);
                  } else {
                    selected.add(v.id);
                  }
                }),
                child: Container(
                  margin: const EdgeInsets.only(bottom: 8),
                  padding: const EdgeInsets.all(8),
                  decoration: BoxDecoration(
                    color: C.surfaceHi,
                    borderRadius: BorderRadius.circular(13),
                    border: Border.all(
                      color: selected.contains(v.id)
                          ? C.primary.withValues(alpha: .5)
                          : C.line,
                    ),
                  ),
                  child: Row(
                    children: [
                      Icon(
                        selected.contains(v.id)
                            ? Icons.check_circle_rounded
                            : Icons.circle_outlined,
                        color: selected.contains(v.id) ? C.primary : C.dim,
                        size: 20,
                      ),
                      const SizedBox(width: 8),
                      ClipRRect(
                        borderRadius: BorderRadius.circular(8),
                        child: SizedBox(
                          width: 64,
                          height: 40,
                          child: Image.network(
                            v.thumb,
                            fit: BoxFit.cover,
                            cacheWidth: 160,
                            errorBuilder: (_, __, ___) =>
                                Container(color: C.surface),
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          v.title,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                            height: 1.4,
                          ),
                        ),
                      ),
                      Text(
                        fmtDur(v.duration),
                        style: const TextStyle(color: C.dim, fontSize: 10),
                      ),
                    ],
                  ),
                ),
              ),
            const SizedBox(height: 8),
            GestureDetector(
              onTap: downloading || selected.isEmpty
                  ? null
                  : () async {
                      setState(() => downloading = true);
                      final chosen = vids
                          .where((v) => selected.contains(v.id))
                          .toList();
                      await store.downloadPlaylistVideos(chosen);
                      if (mounted) Navigator.pop(context);
                    },
              child: Container(
                width: double.infinity,
                padding: const EdgeInsets.symmetric(vertical: 14),
                decoration: BoxDecoration(
                  gradient: const LinearGradient(colors: C.fireGrad),
                  borderRadius: BorderRadius.circular(16),
                  boxShadow: [
                    BoxShadow(
                      color: C.primary.withValues(alpha: .4),
                      blurRadius: 16,
                    ),
                  ],
                ),
                child: downloading
                    ? const Center(
                        child: SizedBox(
                          width: 22,
                          height: 22,
                          child: CircularProgressIndicator(
                            strokeWidth: 2.4,
                            color: Colors.white,
                          ),
                        ),
                      )
                    : Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          const Icon(
                            Icons.download_rounded,
                            color: Colors.white,
                          ),
                          const SizedBox(width: 8),
                          Text(
                            'تنزيل المحدد (${selected.length})',
                            style: const TextStyle(
                              color: Colors.white,
                              fontWeight: FontWeight.w900,
                              fontSize: 14.5,
                            ),
                          ),
                        ],
                      ),
              ),
            ),
          ],
        );
      },
    );
  }
}

/* ═══════════════ 9) المتصفح + الشمّ ═══════════════ */

const _snifferJs = r'''
(function(){
  if (window.__laqtaHook) return; window.__laqtaHook = true;
  var seen = {};
  function report(url, type){
    try {
      url = new URL(url, location.href).href;
      if (url.indexOf('http') !== 0) return;
      if (seen[url]) return;
      if (!/\.(m3u8|mp4|mpd|webm|mov|m4v|m4a)(\?|#|$)/i.test(url) &&
          !/\.ts(\?|#|$)/i.test(url) &&
          url.indexOf('videoplayback') < 0 && url.indexOf('googlevideo') < 0) return;
      seen[url] = 1;
      LaqtaSniffer.postMessage(JSON.stringify({url:url, type:type, title:document.title, page:location.href}));
    } catch(e){}
  }
  var oo = XMLHttpRequest.prototype.open;
  XMLHttpRequest.prototype.open = function(m, u){ report(u, 'xhr'); return oo.apply(this, arguments); };
  var of = window.fetch;
  if (of) window.fetch = function(i){ try { report(typeof i === 'string' ? i : i.url, 'fetch'); } catch(e){} return of.apply(this, arguments); };
  function scan(){
    try {
      performance.getEntriesByType('resource').forEach(function(e){ report(e.name, 'net'); });
      document.querySelectorAll('video, source').forEach(function(v){
        if (v.src) report(v.src, 'tag'); if (v.currentSrc) report(v.currentSrc, 'tag');
      });
      document.querySelectorAll('meta[property="og:video"],meta[property="og:video:url"],meta[property="og:video:secure_url"],meta[property="twitter:player:stream"],meta[name="twitter:player:stream"]').forEach(function(m){
        var c = m.getAttribute('content'); if (c) report(c, 'meta');
      });
      document.querySelectorAll('script[type="application/ld+json"]').forEach(function(s){
        try { var j = JSON.parse(s.textContent || '{}'); var arr = Array.isArray(j) ? j : [j];
          arr.forEach(function(o){ if (o && o['@type'] === 'VideoObject') {
            if (o.contentUrl) report(o.contentUrl, 'ld'); if (o.embedUrl) report(o.embedUrl, 'ld'); } });
        } catch(e){}
      });
      var links = document.querySelectorAll('a[href]');
      for (var i = 0; i < Math.min(links.length, 200); i++) {
        var h = links[i].getAttribute('href');
        if (h && /\.(mp4|m3u8|webm|mov|m4v)(\?|#|$)/i.test(h)) report(h, 'link');
      }
    } catch(e){}
  }
  setInterval(scan, 1500); scan();
})();
''';

class Detected {
  final String url, title, page;
  const Detected(this.url, this.title, this.page);
  String get kind {
    final u = url.toLowerCase();
    if (u.contains('.m3u8')) return 'HLS';
    if (u.contains('.mpd')) return 'DASH';
    if (u.contains('.ts')) return 'TS';
    if (u.contains('.webm')) return 'WEBM';
    if (u.contains('.m4a')) return 'M4A';
    if (u.contains('googlevideo') || u.contains('videoplayback')) return 'YT';
    return 'MP4';
  }
}

class BrowserTab extends StatefulWidget {
  const BrowserTab({super.key});
  @override
  State<BrowserTab> createState() => _BrowserTabState();
}

class _BrowserTabState extends State<BrowserTab> {
  WebViewController? ctrl;
  final urlCtrl = TextEditingController();
  String? currentUrl, ytId, frameError;
  int progress = 100;
  final detections = <Detected>[];
  bool get supported => Platform.isAndroid || Platform.isIOS;

  static const quick = [
    (
      'يوتيوب',
      'https://m.youtube.com',
      Icons.play_circle_fill_rounded,
      [Color(0xFFFF0033), Color(0xFFB3001B)],
    ),
    (
      'فيسبوك',
      'https://m.facebook.com',
      Icons.facebook_rounded,
      [Color(0xFF1877F2), Color(0xFF0B4FBF)],
    ),
    (
      'تيك توك',
      'https://www.tiktok.com',
      Icons.music_note_rounded,
      [Color(0xFF25F4EE), Color(0xFFFE2C55)],
    ),
    (
      'إنستغرام',
      'https://www.instagram.com',
      Icons.camera_alt_rounded,
      [Color(0xFFF58529), Color(0xFFDD2A7B)],
    ),
    (
      'إكس',
      'https://x.com',
      Icons.tag_rounded,
      [Color(0xFF333333), Color(0xFF000000)],
    ),
    (
      'ديلي موشن',
      'https://www.dailymotion.com',
      Icons.ondemand_video_rounded,
      [Color(0xFF0066DC), Color(0xFF003C8F)],
    ),
    (
      'فيميو',
      'https://vimeo.com',
      Icons.videocam_rounded,
      [Color(0xFF1AB7EA), Color(0xFF0E7FA8)],
    ),
    (
      'تويتش',
      'https://m.twitch.tv',
      Icons.live_tv_rounded,
      [Color(0xFF9146FF), Color(0xFF5C2EB8)],
    ),
    (
      'ريديت',
      'https://www.reddit.com',
      Icons.forum_rounded,
      [Color(0xFFFF4500), Color(0xFFB33000)],
    ),
    (
      'أوكي',
      'https://ok.ru',
      Icons.group_rounded,
      [Color(0xFFEE8208), Color(0xFFB35F00)],
    ),
  ];

  @override
  void initState() {
    super.initState();
    if (supported) {
      try {
        ctrl = WebViewController()
          ..setJavaScriptMode(JavaScriptMode.unrestricted)
          ..setBackgroundColor(C.bg)
          ..setUserAgent(kMobileUA)
          ..addJavaScriptChannel('LaqtaSniffer', onMessageReceived: _onSniff)
          ..setNavigationDelegate(
            NavigationDelegate(
              onPageStarted: (u) {
                setState(() {
                  detections.clear();
                  frameError = null;
                  currentUrl = u;
                  ytId = VideoId.parseVideoId(u);
                  urlCtrl.text = u;
                });
              },
              onProgress: (p) {
                if (mounted) setState(() => progress = p);
              },
              onUrlChange: (c) {
                final u = c.url ?? '';
                if (mounted)
                  setState(() {
                    currentUrl = u;
                    ytId = VideoId.parseVideoId(u);
                    urlCtrl.text = u;
                  });
              },
              onPageFinished: (u) {
                unawaited(ctrl?.runJavaScript(_snifferJs) ?? Future.value());
                if (mounted) setState(() => progress = 100);
              },
              onWebResourceError: (e) {
                if (e.isForMainFrame == true && mounted)
                  setState(
                    () => frameError = 'تعذر تحميل الصفحة (${e.errorCode})',
                  );
              },
            ),
          );
        store.webController = ctrl;
        if (store.pendingBrowserUrl != null) {
          final u = store.pendingBrowserUrl!;
          store.pendingBrowserUrl = null;
          unawaited(ctrl!.loadRequest(Uri.parse(u)));
        }
      } catch (_) {
        ctrl = null;
      }
    }
  }

  void _onSniff(JavaScriptMessage m) {
    try {
      final j = jsonDecode(m.message) as Map<String, dynamic>;
      final d = Detected(
        j['url'] ?? '',
        j['title'] ?? 'فيديو',
        j['page'] ?? '',
      );
      if (d.url.isEmpty) return;
      if (d.kind == 'YT' && ytId != null) return;
      if (detections.any((x) => x.url == d.url)) return;
      setState(() {
        detections.insert(0, d);
        if (detections.length > 30) detections.removeLast();
      });
    } catch (_) {}
  }

  void _load(String input) {
    var u = input.trim();
    if (u.isEmpty) return;
    if (!supported) {
      unawaited(store.smartHandle(u));
      return;
    }
    if (!RegExp(r'^https?://', caseSensitive: false).hasMatch(u)) {
      u = (u.contains('.') && !u.contains(' '))
          ? 'https://$u'
          : 'https://www.google.com/search?q=${Uri.encodeComponent(u)}';
    }
    setState(() {
      currentUrl = u;
      frameError = null;
    });
    unawaited(ctrl?.loadRequest(Uri.parse(u)) ?? Future.value());
  }

  List<Detected> get _displayDetections {
    final hasHls = detections.any((d) => d.kind == 'HLS');
    return detections.where((d) => !(hasHls && d.kind == 'TS')).toList();
  }

  Detected? get _bestDetection {
    final list = _displayDetections;
    if (list.isEmpty) return null;
    for (final d in list) {
      if (d.kind == 'MP4' || d.kind == 'WEBM' || d.kind == 'M4A') return d;
    }
    for (final d in list) {
      if (d.kind == 'HLS') return d;
    }
    return list.first;
  }

  @override
  void dispose() {
    urlCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!supported || ctrl == null) return _desktopFallback();
    final list = _displayDetections;
    return SafeArea(
      bottom: false,
      child: Column(
        children: [
          _urlBar(),
          if (progress < 100)
            Directionality(
              textDirection: TextDirection.ltr,
              child: GradientBar(
                fraction: progress / 100,
                colors: C.neonGrad,
                height: 2.5,
              ),
            ),
          if (frameError != null)
            Container(
              margin: const EdgeInsets.fromLTRB(12, 8, 12, 0),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              decoration: BoxDecoration(
                color: C.danger.withValues(alpha: .12),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: C.danger.withValues(alpha: .4)),
              ),
              child: Row(
                children: [
                  const Icon(
                    Icons.error_outline_rounded,
                    color: C.danger,
                    size: 18,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      frameError!,
                      style: const TextStyle(fontSize: 12, color: C.danger),
                    ),
                  ),
                  GestureDetector(
                    onTap: () => ctrl?.reload(),
                    child: const Text(
                      'إعادة',
                      style: TextStyle(
                        color: C.cyan,
                        fontWeight: FontWeight.w800,
                        fontSize: 12,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          Expanded(
            child: Stack(
              children: [
                Positioned.fill(child: WebViewWidget(controller: ctrl!)),
                if (currentUrl == null) Positioned.fill(child: _quickLinks()),
                Positioned(
                  bottom: 118,
                  left: 0,
                  right: 0,
                  child: AnimatedSlide(
                    offset: (ytId != null || list.isNotEmpty)
                        ? Offset.zero
                        : const Offset(0, 1.6),
                    duration: const Duration(milliseconds: 320),
                    curve: Curves.easeOutBack,
                    child: Center(child: _detectPill(list)),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _urlBar() => Padding(
    padding: const EdgeInsets.fromLTRB(12, 10, 12, 8),
    child: Row(
      children: [
        Directionality(
          textDirection: TextDirection.ltr,
          child: Row(
            children: [
              _navBtn(Icons.arrow_back_rounded, () async {
                if (await ctrl!.canGoBack()) unawaited(ctrl!.goBack());
              }),
              _navBtn(Icons.arrow_forward_rounded, () async {
                if (await ctrl!.canGoForward()) unawaited(ctrl!.goForward());
              }),
            ],
          ),
        ),
        const SizedBox(width: 6),
        Expanded(
          child: Container(
            height: 42,
            decoration: BoxDecoration(
              color: C.surfaceHi,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: C.line),
            ),
            child: Directionality(
              textDirection: TextDirection.ltr,
              child: TextField(
                controller: urlCtrl,
                onSubmitted: _load,
                textInputAction: TextInputAction.go,
                style: const TextStyle(fontSize: 12.5, color: C.text),
                decoration: InputDecoration(
                  hintText: 'أدخل رابطًا أو ابحث…',
                  hintStyle: const TextStyle(color: C.dim, fontSize: 12),
                  prefixIcon: Icon(
                    (currentUrl ?? '').startsWith('https')
                        ? Icons.lock_rounded
                        : Icons.search_rounded,
                    size: 16,
                    color: C.mint,
                  ),
                  border: InputBorder.none,
                  contentPadding: const EdgeInsets.symmetric(vertical: 11),
                ),
              ),
            ),
          ),
        ),
        const SizedBox(width: 6),
        _navBtn(Icons.refresh_rounded, () => ctrl?.reload()),
        _navBtn(Icons.home_rounded, () {
          setState(() {
            currentUrl = null;
            ytId = null;
            detections.clear();
            urlCtrl.clear();
          });
          unawaited(
            ctrl?.loadRequest(Uri.parse('about:blank')) ?? Future.value(),
          );
        }),
      ],
    ),
  );

  Widget _navBtn(IconData i, VoidCallback onTap) => IconButton(
    onPressed: onTap,
    icon: Icon(i, size: 20, color: C.dim),
    visualDensity: VisualDensity.compact,
  );

  Widget _detectPill(List<Detected> list) {
    final isYt = ytId != null;
    if (!isYt && list.isEmpty) return const SizedBox.shrink();
    final busy = isYt && store.quickBusy.contains(ytId);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
      decoration: BoxDecoration(
        gradient: LinearGradient(colors: isYt ? C.fireGrad : C.neonGrad),
        borderRadius: BorderRadius.circular(99),
        boxShadow: [
          BoxShadow(
            color: (isYt ? C.primary : C.violet).withValues(alpha: .5),
            blurRadius: 22,
            offset: const Offset(0, 6),
          ),
        ],
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          GestureDetector(
            onTap: busy
                ? null
                : () {
                    if (isYt) {
                      store.quickDownload(ytId!);
                    } else {
                      final best = _bestDetection;
                      if (best != null) store.quickSniffDownload(best);
                    }
                  },
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  busy
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(
                            strokeWidth: 2.2,
                            color: Colors.white,
                          ),
                        )
                      : const Icon(
                          Icons.bolt_rounded,
                          color: Colors.white,
                          size: 20,
                        ),
                  const SizedBox(width: 7),
                  Text(
                    isYt ? 'تنزيل سريع' : 'تنزيل أسرع فيديو (${list.length})',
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
          if (!isYt)
            GestureDetector(
              onTap: () =>
                  showAppSheet(context, (_) => DetectionsSheet(items: list)),
              child: Container(
                width: 34,
                height: 34,
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: .2),
                  shape: BoxShape.circle,
                ),
                child: const Icon(
                  Icons.list_rounded,
                  color: Colors.white,
                  size: 19,
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _quickLinks() => Container(
    color: C.bg,
    child: Stack(
      children: [
        const GlowBg(),
        ListView(
          padding: const EdgeInsets.fromLTRB(18, 22, 18, 130),
          children: [
            const Text(
              'تصفّح أي موقع 🌐',
              style: TextStyle(fontSize: 22, fontWeight: FontWeight.w900),
            ),
            const SizedBox(height: 6),
            const Text(
              'شغّل أي فيديو داخل الصفحة وسيظهر زر التنزيل تلقائيًا — يدعم يوتيوب، فيسبوك، تيك توك وأكثر.',
              style: TextStyle(color: C.dim, fontSize: 13, height: 1.8),
            ),
            const SizedBox(height: 20),
            GridView.count(
              crossAxisCount: 4,
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              mainAxisSpacing: 14,
              crossAxisSpacing: 10,
              childAspectRatio: .82,
              children: [
                for (var i = 0; i < quick.length; i++)
                  Appear(
                    index: i,
                    child: GestureDetector(
                      onTap: () => _load(quick[i].$2),
                      child: Column(
                        children: [
                          Container(
                            width: 54,
                            height: 54,
                            decoration: BoxDecoration(
                              gradient: LinearGradient(
                                colors: quick[i].$4,
                                begin: Alignment.topLeft,
                                end: Alignment.bottomRight,
                              ),
                              borderRadius: BorderRadius.circular(18),
                              boxShadow: [
                                BoxShadow(
                                  color: quick[i].$4.first.withValues(
                                    alpha: .35,
                                  ),
                                  blurRadius: 12,
                                ),
                              ],
                            ),
                            child: Icon(
                              quick[i].$3,
                              color: Colors.white,
                              size: 26,
                            ),
                          ),
                          const SizedBox(height: 7),
                          Text(
                            quick[i].$1,
                            style: const TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 22),
            Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: C.surface,
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: C.violet.withValues(alpha: .35)),
              ),
              child: const Row(
                children: [
                  Icon(Icons.tips_and_updates_rounded, color: C.gold, size: 22),
                  SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      'نصيحة: الصق رابط أي فيديو في شريط العنوان وسيبدأ التنزيل أو يفتح المتصفح.',
                      style: TextStyle(color: C.dim, fontSize: 12, height: 1.7),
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

  Widget _desktopFallback() => Stack(
    children: [
      const GlowBg(),
      SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(24, 24, 24, 130),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 440),
              child: Column(
                children: [
                  Container(
                    width: 88,
                    height: 88,
                    decoration: BoxDecoration(
                      gradient: const LinearGradient(colors: C.neonGrad),
                      borderRadius: BorderRadius.circular(26),
                      boxShadow: [
                        BoxShadow(
                          color: C.violet.withValues(alpha: .4),
                          blurRadius: 24,
                        ),
                      ],
                    ),
                    child: const Icon(
                      Icons.public_rounded,
                      color: Colors.white,
                      size: 40,
                    ),
                  ),
                  const SizedBox(height: 18),
                  const Text(
                    'المتصفح المدمج للهواتف',
                    style: TextStyle(fontSize: 19, fontWeight: FontWeight.w900),
                  ),
                  const SizedBox(height: 8),
                  const Text(
                    'تصفّح المواقع واكتشاف الفيديوهات متاح على أندرويد وiOS.\nعلى هذا النظام: الصق أي رابط فيديو هنا — التنزيل يعمل بالكامل وبسرعة.',
                    textAlign: TextAlign.center,
                    style: TextStyle(color: C.dim, fontSize: 13, height: 1.9),
                  ),
                  const SizedBox(height: 20),
                  Container(
                    decoration: BoxDecoration(
                      color: C.surfaceHi,
                      borderRadius: BorderRadius.circular(16),
                      border: Border.all(color: C.line),
                    ),
                    child: TextField(
                      controller: urlCtrl,
                      onSubmitted: _load,
                      style: const TextStyle(fontSize: 13),
                      decoration: const InputDecoration(
                        hintText: 'الصق رابط يوتيوب أو فيديو مباشر…',
                        hintStyle: TextStyle(color: C.dim, fontSize: 12.5),
                        prefixIcon: Icon(Icons.link_rounded, color: C.cyan),
                        border: InputBorder.none,
                        contentPadding: EdgeInsets.symmetric(vertical: 14),
                      ),
                    ),
                  ),
                  const SizedBox(height: 14),
                  GestureDetector(
                    onTap: () => _load(urlCtrl.text),
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 26,
                        vertical: 12,
                      ),
                      decoration: BoxDecoration(
                        gradient: const LinearGradient(colors: C.fireGrad),
                        borderRadius: BorderRadius.circular(14),
                        boxShadow: [
                          BoxShadow(
                            color: C.primary.withValues(alpha: .35),
                            blurRadius: 14,
                          ),
                        ],
                      ),
                      child: const Text(
                        'فتح / تنزيل',
                        style: TextStyle(
                          color: Colors.white,
                          fontWeight: FontWeight.w900,
                        ),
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
  );
}

class DetectionsSheet extends StatelessWidget {
  final List<Detected> items;
  const DetectionsSheet({super.key, required this.items});
  Color _kindColor(String k) => switch (k) {
    'HLS' => C.gold,
    'DASH' => C.danger,
    'TS' => C.dim,
    'M4A' => C.violet,
    _ => C.cyan,
  };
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
        const SizedBox(height: 4),
        const Text(
          'اختر مقطعًا لتنزيله. HLS = بث مجزّأ يُدمج في ملف واحد.',
          style: TextStyle(color: C.dim, fontSize: 12),
        ),
        const SizedBox(height: 14),
        for (final d in items)
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: Material(
              color: C.surfaceHi,
              borderRadius: BorderRadius.circular(15),
              child: InkWell(
                borderRadius: BorderRadius.circular(15),
                onTap: d.kind == 'DASH'
                    ? () => appSnack(
                        'صيغة DASH غير مدعومة حاليًا',
                        icon: Icons.block_rounded,
                        color: C.danger,
                      )
                    : () {
                        Navigator.pop(context);
                        if (d.kind == 'HLS') {
                          showAppSheet(
                            context,
                            (_) => HlsFlowSheet(
                              url: d.url,
                              title: d.title,
                              pageUrl: d.page,
                            ),
                          );
                        } else {
                          unawaited(
                            store.enqueueDirect(
                              title: d.title.isEmpty
                                  ? Uri.parse(d.url).host
                                  : d.title,
                              url: d.url,
                              pageUrl: d.page,
                              ext: extForKind(d.kind),
                            ),
                          );
                        }
                      },
                child: Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(15),
                    border: Border.all(color: C.line),
                  ),
                  child: Row(
                    children: [
                      ChipTag(d.kind, _kindColor(d.kind)),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              d.title.isEmpty ? 'فيديو' : d.title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontWeight: FontWeight.w800,
                                fontSize: 13,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Directionality(
                              textDirection: TextDirection.ltr,
                              child: Text(
                                d.url,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  color: C.dim,
                                  fontSize: 10.5,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                      Icon(
                        d.kind == 'DASH'
                            ? Icons.block_rounded
                            : Icons.download_rounded,
                        color: d.kind == 'DASH' ? C.danger : C.primary,
                        size: 20,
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

class HlsFlowSheet extends StatefulWidget {
  final String url, title;
  final String? pageUrl;
  const HlsFlowSheet({
    super.key,
    required this.url,
    required this.title,
    this.pageUrl,
  });
  @override
  State<HlsFlowSheet> createState() => _HlsFlowSheetState();
}

class _HlsFlowSheetState extends State<HlsFlowSheet> {
  late String target = widget.url;
  late String quality = 'HLS';
  late Future<HlsInfo> future = store.resolveHls(target, widget.pageUrl);
  @override
  Widget build(BuildContext context) {
    return FutureBuilder<HlsInfo>(
      future: future,
      builder: (_, snap) {
        if (snap.connectionState != ConnectionState.done) {
          return const Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Shimmer(height: 24, width: 220),
              SizedBox(height: 14),
              Shimmer(height: 56),
              SizedBox(height: 10),
              Shimmer(height: 56),
            ],
          );
        }
        if (snap.hasError) {
          return ErrorPane(
            msg: friendlyError(snap.error!),
            onRetry: () => setState(
              () => future = store.resolveHls(target, widget.pageUrl),
            ),
          );
        }
        final info = snap.data!;
        if (info.master) {
          return Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'جودات البث — ${widget.title}',
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w900,
                ),
              ),
              const SizedBox(height: 12),
              if (info.variants.isEmpty)
                const Text(
                  'لم تُعثر على جودات صالحة.',
                  style: TextStyle(color: C.dim),
                ),
              for (final v in info.variants)
                _QualityTile(
                  icon: Icons.layers_rounded,
                  colors: C.mintGrad,
                  title: '${v.label} • HLS',
                  sub: '${v.bandwidth ~/ 1000} kbps',
                  onTap: () => setState(() {
                    target = v.url;
                    quality = v.label;
                    future = store.resolveHls(v.url, widget.pageUrl);
                  }),
                ),
            ],
          );
        }
        if (info.encrypted) {
          return const EmptyState(
            icon: Icons.lock_rounded,
            title: 'محتوى محمي',
            sub: 'هذا البث مشفّر (DRM/AES) ولا يمكن تنزيله.',
            action: null,
            onAction: null,
          );
        }
        if (info.live) {
          return const EmptyState(
            icon: Icons.sensors_rounded,
            title: 'بث مباشر',
            sub: 'التنزيل متاح للفيديوهات المسجلة فقط.',
            action: null,
            onAction: null,
          );
        }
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
            const SizedBox(height: 14),
            Row(
              children: [
                ChipTag(quality, C.gold),
                const SizedBox(width: 8),
                ChipTag('${info.segCount} مقطعًا', C.cyan),
                const SizedBox(width: 8),
                ChipTag(info.ext.toUpperCase(), C.violet),
              ],
            ),
            const SizedBox(height: 10),
            const Text(
              'ستُ نزّل المقاطع وتُدمج تلقائيًا في ملف واحد قابل للتشغيل.',
              style: TextStyle(color: C.dim, fontSize: 12.5, height: 1.8),
            ),
            const SizedBox(height: 16),
            GestureDetector(
              onTap: () {
                Navigator.pop(context);
                unawaited(
                  store.enqueueHls(
                    title: widget.title,
                    info: info,
                    pageUrl: widget.pageUrl,
                    quality: quality,
                  ),
                );
              },
              child: Container(
                width: double.infinity,
                padding: const EdgeInsets.symmetric(vertical: 14),
                decoration: BoxDecoration(
                  gradient: const LinearGradient(colors: C.fireGrad),
                  borderRadius: BorderRadius.circular(16),
                  boxShadow: [
                    BoxShadow(
                      color: C.primary.withValues(alpha: .4),
                      blurRadius: 16,
                    ),
                  ],
                ),
                child: const Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(Icons.download_rounded, color: Colors.white),
                    SizedBox(width: 8),
                    Text(
                      'تنزيل الآن',
                      style: TextStyle(
                        color: Colors.white,
                        fontWeight: FontWeight.w900,
                        fontSize: 14.5,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}

/* ═══════════════ 10) التنزيلات ═══════════════ */

class DownloadsTab extends StatelessWidget {
  const DownloadsTab({super.key});
  @override
  Widget build(BuildContext context) {
    return Stack(
      children: [
        const GlowBg(),
        SafeArea(
          bottom: false,
          child: ListenableBuilder(
            listenable: store,
            builder: (_, __) {
              final active = store.activeTasks;
              final done = store.completedTasks;
              if (active.isEmpty && done.isEmpty) {
                return EmptyState(
                  icon: Icons.download_for_offline_rounded,
                  title: 'لا تنزيلات بعد',
                  sub: 'ابحث أو تصفّح أو الصق رابطًا، ثم اضغط تنزيل وستجد كل شيء هنا.',
                  action: 'استكشف الفيديوهات',
                  onAction: () => AppNav.tab.value = 0,
                );
              }
              return ListView(
                padding: const EdgeInsets.fromLTRB(16, 16, 16, 130),
                children: [
                  Row(
                    children: [
                      const Expanded(
                        child: Text(
                          'التنزيلات',
                          style: TextStyle(
                            fontSize: 24,
                            fontWeight: FontWeight.w900,
                          ),
                        ),
                      ),
                      if (store.totalSpeed > 0)
                        ChipTag('⚡ ${fmtSpeed(store.totalSpeed)}', C.mint),
                      const SizedBox(width: 8),
                      if (active.any(
                        (t) => t.running || t.state == TaskState.queued,
                      ))
                        _miniBtn(
                          Icons.pause_circle_outline_rounded,
                          C.gold,
                          store.pauseAll,
                        )
                      else if (active.any((t) => t.state == TaskState.paused))
                        _miniBtn(
                          Icons.play_circle_outline_rounded,
                          C.mint,
                          store.resumeAll,
                        ),
                    ],
                  ),
                  if (active.isNotEmpty) const SectionTitle('نشطة'),
                  for (var i = 0; i < active.length; i++)
                    Appear(
                      index: i,
                      child: TaskCard(task: active[i]),
                    ),
                  if (done.isNotEmpty) SectionTitle('مكتملة (${done.length})'),
                  for (final t in done)
                    Dismissible(
                      key: ValueKey('done_${t.id}'),
                      direction: DismissDirection.horizontal,
                      background: _swipeBg(AlignmentDirectional.centerStart),
                      secondaryBackground: _swipeBg(
                        AlignmentDirectional.centerEnd,
                      ),
                      onDismissed: (_) => store.deleteWithUndo(t),
                      child: TaskCard(task: t),
                    ),
                ],
              );
            },
          ),
        ),
      ],
    );
  }

  Widget _swipeBg(AlignmentDirectional a) => Container(
    margin: const EdgeInsets.only(bottom: 12),
    alignment: a,
    padding: const EdgeInsets.symmetric(horizontal: 22),
    decoration: BoxDecoration(
      color: C.danger.withValues(alpha: .18),
      borderRadius: BorderRadius.circular(20),
      border: Border.all(color: C.danger.withValues(alpha: .4)),
    ),
    child: const Icon(Icons.delete_rounded, color: C.danger),
  );

  Widget _miniBtn(IconData i, Color c, VoidCallback onTap) => GestureDetector(
    onTap: onTap,
    child: Container(
      width: 38,
      height: 38,
      decoration: BoxDecoration(
        color: C.surfaceHi,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: c.withValues(alpha: .4)),
      ),
      child: Icon(i, color: c, size: 20),
    ),
  );
}

class TaskCard extends StatelessWidget {
  final DownloadTask task;
  const TaskCard({super.key, required this.task});
  (String, Color) get _stateInfo => switch (task.state) {
    TaskState.queued => ('بالانتظار', C.cyan),
    TaskState.downloading => (
      task.multi ? 'تنزيل متوازٍ ⚡' : 'جارٍ التنزيل',
      C.primary,
    ),
    TaskState.paused => ('متوقف', C.gold),
    TaskState.completed => ('مكتمل', C.mint),
    TaskState.failed => ('فشل', C.danger),
  };
  @override
  Widget build(BuildContext context) {
    final t = task;
    final (label, color) = _stateInfo;
    final stats = t.isHls
        ? 'المقطع ${t.segIndex}/${t.segCount} • ${fmtBytes(t.receivedBytes)}'
        : '${fmtBytes(t.receivedBytes)}${t.totalBytes > 0 ? ' / ${fmtBytes(t.totalBytes)}' : ''}';
    return RepaintBoundary(
      child: Container(
        margin: const EdgeInsets.only(bottom: 12),
        padding: const EdgeInsets.all(13),
        decoration: BoxDecoration(
          color: C.surface,
          borderRadius: BorderRadius.circular(20),
          border: Border.all(
            color: t.running ? C.primary.withValues(alpha: .35) : C.line,
          ),
          boxShadow: t.running
              ? [
                  BoxShadow(
                    color: C.primary.withValues(alpha: .12),
                    blurRadius: 16,
                  ),
                ]
              : null,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(13),
                  child: SizedBox(
                    width: 50,
                    height: 50,
                    child: SmartThumb(task: t, cacheWidth: 120),
                  ),
                ),
                const SizedBox(width: 11),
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
                          fontSize: 13.5,
                        ),
                      ),
                      const SizedBox(height: 5),
                      Wrap(
                        spacing: 6,
                        runSpacing: 4,
                        children: [
                          ChipTag(t.quality, C.violet),
                          ChipTag(label, color),
                        ],
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                if (t.done) ...[
                  GradientCircle(
                    icon: Icons.play_arrow_rounded,
                    colors: C.mintGrad,
                    size: 36,
                    onTap: () => openPlayer(
                      path: t.filePath,
                      title: t.title,
                      audio: t.isAudio,
                    ),
                  ),
                  const SizedBox(width: 6),
                  _ghostBtn(
                    Icons.open_in_new_rounded,
                    C.cyan,
                    () => openExternal(t.filePath),
                  ),
                  const SizedBox(width: 6),
                  _ghostBtn(
                    Icons.delete_outline_rounded,
                    C.danger,
                    () => store.deleteWithUndo(t),
                  ),
                ] else if (t.state == TaskState.failed) ...[
                  _ghostBtn(
                    Icons.refresh_rounded,
                    C.cyan,
                    () => store.retry(t),
                  ),
                  const SizedBox(width: 6),
                  _ghostBtn(
                    Icons.close_rounded,
                    C.danger,
                    () => store.cancelActive(t),
                  ),
                ] else ...[
                  GradientCircle(
                    icon: t.running || t.state == TaskState.queued
                        ? Icons.pause_rounded
                        : Icons.play_arrow_rounded,
                    colors: t.running || t.state == TaskState.queued
                        ? [C.gold, C.ember]
                        : C.mintGrad,
                    size: 36,
                    onTap: () => t.running || t.state == TaskState.queued
                        ? store.pause(t)
                        : store.resume(t),
                  ),
                  const SizedBox(width: 6),
                  _ghostBtn(
                    Icons.close_rounded,
                    C.danger,
                    () => store.cancelActive(t),
                  ),
                ],
              ],
            ),
            if (!t.done) ...[
              const SizedBox(height: 11),
              Directionality(
                textDirection: TextDirection.ltr,
                child: GradientBar(
                  fraction: t.state == TaskState.failed ? 0 : t.fraction,
                  colors: t.state == TaskState.paused
                      ? [C.gold, C.ember]
                      : (t.state == TaskState.failed
                            ? [C.danger, C.danger]
                            : C.fireGrad),
                ),
              ),
              const SizedBox(height: 7),
              Directionality(
                textDirection: TextDirection.ltr,
                child: Row(
                  children: [
                    Text(
                      stats,
                      style: const TextStyle(color: C.dim, fontSize: 11),
                    ),
                    const Spacer(),
                    if (t.running) ...[
                      Text(
                        fmtSpeed(t.speed),
                        style: const TextStyle(
                          color: C.mint,
                          fontSize: 11,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                      if (!t.isHls && t.etaBytes > 0) ...[
                        const Text(
                          '  •  ',
                          style: TextStyle(color: C.dim, fontSize: 11),
                        ),
                        Text(
                          fmtEta(t.speed, t.etaBytes),
                          style: const TextStyle(color: C.dim, fontSize: 11),
                        ),
                      ],
                    ] else if (t.state == TaskState.failed && t.error != null)
                      Flexible(
                        child: Text(
                          t.error!,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(color: C.danger, fontSize: 11),
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _ghostBtn(IconData i, Color c, VoidCallback onTap) => GestureDetector(
    onTap: onTap,
    child: Container(
      width: 34,
      height: 34,
      decoration: BoxDecoration(
        color: c.withValues(alpha: .1),
        borderRadius: BorderRadius.circular(11),
        border: Border.all(color: c.withValues(alpha: .35)),
      ),
      child: Icon(i, color: c, size: 18),
    ),
  );
}

/* ═══════════════ 11) المكتبة ═══════════════ */

class LibraryTab extends StatefulWidget {
  const LibraryTab({super.key});
  @override
  State<LibraryTab> createState() => _LibraryTabState();
}

class _LibraryTabState extends State<LibraryTab> {
  bool grid = true;
  String filter = '';
  int sort = 0;

  List<DownloadTask> _items() {
    final list = store.completedTasks
        .where(
          (t) =>
              filter.isEmpty ||
              t.title.toLowerCase().contains(filter.toLowerCase()),
        )
        .toList();
    switch (sort) {
      case 1:
        list.sort((a, b) => a.title.compareTo(b.title));
        break;
      case 2:
        list.sort((a, b) => b.totalBytes.compareTo(a.totalBytes));
        break;
      default:
        list.sort(
          (a, b) => (b.completedAt ?? b.createdAt).compareTo(
            a.completedAt ?? a.createdAt,
          ),
        );
    }
    return list;
  }

  void _itemSheet(DownloadTask t) {
    showAppSheet(
      context,
      (c) => Column(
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
            '${fmtBytes(t.totalBytes)} • ${t.quality} • ${fmtDate(t.completedAt ?? t.createdAt)}',
            style: const TextStyle(color: C.dim, fontSize: 11.5),
          ),
          const SizedBox(height: 14),
          _sheetAction(Icons.play_arrow_rounded, C.mint, 'تشغيل', () {
            Navigator.pop(c);
            openPlayer(path: t.filePath, title: t.title, audio: t.isAudio);
          }),
          _sheetAction(
            Icons.drive_file_rename_outline_rounded,
            C.gold,
            'إعادة تسمية',
            () async {
              Navigator.pop(c);
              final name = await renameDialog(context, t.title);
              if (name != null && name.isNotEmpty) {
                final ok = await store.renameTask(t, name);
                appSnack(
                  ok ? 'أُعيدت التسمية' : 'تعذرت إعادة التسمية',
                  icon: ok ? Icons.check_circle_rounded : Icons.error_rounded,
                  color: ok ? C.mint : C.danger,
                );
              }
            },
          ),
          _sheetAction(
            Icons.folder_open_rounded,
            C.violet,
            'فتح بمشغل خارجي',
            () {
              Navigator.pop(c);
              unawaited(openExternal(t.filePath));
            },
          ),
          _sheetAction(Icons.copy_rounded, C.violet, 'نسخ مسار الملف', () {
            Navigator.pop(c);
            unawaited(Clipboard.setData(ClipboardData(text: t.filePath)));
            appSnack('نُسخ المسار', icon: Icons.copy_rounded, color: C.violet);
          }),
          _sheetAction(Icons.delete_rounded, C.danger, 'حذف (مع تراجع)', () {
            Navigator.pop(c);
            store.deleteWithUndo(t);
          }),
        ],
      ),
    );
  }

  Widget _sheetAction(IconData i, Color c, String label, VoidCallback onTap) =>
      Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: Material(
          color: C.surfaceHi,
          borderRadius: BorderRadius.circular(14),
          child: InkWell(
            borderRadius: BorderRadius.circular(14),
            onTap: onTap,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: C.line),
              ),
              child: Row(
                children: [
                  Icon(i, color: c, size: 20),
                  const SizedBox(width: 12),
                  Text(
                    label,
                    style: const TextStyle(
                      fontWeight: FontWeight.w800,
                      fontSize: 13.5,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );

  @override
  Widget build(BuildContext context) {
    return Stack(
      children: [
        const GlowBg(),
        SafeArea(
          bottom: false,
          child: ListenableBuilder(
            listenable: store,
            builder: (_, __) {
              final items = _items();
              final all = store.completedTasks;
              final totalSize = all.fold<int>(
                0,
                (s, t) => s + math.max(0, t.totalBytes),
              );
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
                              fontSize: 24,
                              fontWeight: FontWeight.w900,
                            ),
                          ),
                        ),
                        ChipTag(
                          '${all.length} ملف • ${fmtBytes(totalSize)}',
                          C.mint,
                        ),
                        const SizedBox(width: 8),
                        PopupMenuButton<int>(
                          initialValue: sort,
                          color: C.surfaceHi,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(14),
                          ),
                          onSelected: (v) => setState(() => sort = v),
                          itemBuilder: (_) => const [
                            PopupMenuItem(
                              value: 0,
                              child: Text(
                                'الأحدث',
                                style: TextStyle(fontSize: 13),
                              ),
                            ),
                            PopupMenuItem(
                              value: 1,
                              child: Text(
                                'الاسم',
                                style: TextStyle(fontSize: 13),
                              ),
                            ),
                            PopupMenuItem(
                              value: 2,
                              child: Text(
                                'الحجم',
                                style: TextStyle(fontSize: 13),
                              ),
                            ),
                          ],
                          child: _tool(Icons.sort_rounded),
                        ),
                        const SizedBox(width: 6),
                        GestureDetector(
                          onTap: () => setState(() => grid = !grid),
                          child: _tool(
                            grid
                                ? Icons.view_list_rounded
                                : Icons.grid_view_rounded,
                          ),
                        ),
                      ],
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
                    child: Container(
                      decoration: BoxDecoration(
                        color: C.surfaceHi,
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(color: C.line),
                      ),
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
                        ? EmptyState(
                            icon: Icons.video_library_rounded,
                            title: 'مكتبتك فارغة',
                            sub: 'كل ما يكتمل تنزيله يظهر هنا ويعمل بدون إنترنت.',
                            action: 'ابدأ التنزيل',
                            onAction: () => AppNav.tab.value = 0,
                          )
                        : items.isEmpty
                        ? const EmptyState(
                            icon: Icons.search_off_rounded,
                            title: 'لا مطابقة',
                            sub: 'غيّر كلمة البحث في المكتبة.',
                            action: null,
                            onAction: null,
                          )
                        : grid
                        ? _gridView(items)
                        : _listView(items),
                  ),
                ],
              );
            },
          ),
        ),
      ],
    );
  }

  Widget _tool(IconData i) => Container(
    width: 38,
    height: 38,
    decoration: BoxDecoration(
      color: C.surfaceHi,
      borderRadius: BorderRadius.circular(12),
      border: Border.all(color: C.line),
    ),
    child: Icon(i, color: C.dim, size: 19),
  );

  Widget _gridView(List<DownloadTask> items) {
    final w = MediaQuery.of(context).size.width;
    final cols = w > 900 ? 4 : (w > 620 ? 3 : 2);
    return GridView.builder(
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 130),
      gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: cols,
        childAspectRatio: .82,
        crossAxisSpacing: 12,
        mainAxisSpacing: 12,
      ),
      itemCount: items.length,
      itemBuilder: (_, i) {
        final t = items[i];
        return Appear(
          index: i,
          child: Material(
            color: C.surface,
            borderRadius: BorderRadius.circular(20),
            child: InkWell(
              borderRadius: BorderRadius.circular(20),
              onTap: () => openPlayer(
                path: t.filePath,
                title: t.title,
                audio: t.isAudio,
              ),
              onLongPress: () => _itemSheet(t),
              child: Container(
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(color: C.line),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    AspectRatio(
                      aspectRatio: 16 / 9,
                      child: ClipRRect(
                        borderRadius: const BorderRadius.vertical(
                          top: Radius.circular(19),
                        ),
                        child: Stack(
                          fit: StackFit.expand,
                          children: [
                            SmartThumb(task: t, cacheWidth: 360),
                            Positioned(
                              top: 6,
                              left: 6,
                              child: ChipTag(
                                t.ext.toUpperCase(),
                                t.isAudio ? C.violet : C.cyan,
                              ),
                            ),
                            Center(
                              child: Container(
                                width: 36,
                                height: 36,
                                decoration: BoxDecoration(
                                  color: Colors.black.withValues(alpha: .5),
                                  shape: BoxShape.circle,
                                ),
                                child: const Icon(
                                  Icons.play_arrow_rounded,
                                  color: Colors.white,
                                  size: 22,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(10, 8, 10, 6),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          SizedBox(
                            height: 36,
                            child: Text(
                              t.title,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w800,
                                height: 1.45,
                              ),
                            ),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            '${fmtBytes(t.totalBytes)} • ${fmtDate(t.completedAt ?? t.createdAt).split(' ').first}',
                            style: const TextStyle(color: C.dim, fontSize: 10),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _listView(List<DownloadTask> items) => ListView.builder(
    padding: const EdgeInsets.fromLTRB(16, 10, 16, 130),
    itemCount: items.length,
    itemBuilder: (_, i) {
      final t = items[i];
      return Appear(
        index: i,
        child: Dismissible(
          key: ValueKey('lib_${t.id}'),
          background: Container(
            margin: const EdgeInsets.only(bottom: 10),
            alignment: AlignmentDirectional.centerStart,
            padding: const EdgeInsets.symmetric(horizontal: 20),
            decoration: BoxDecoration(
              color: C.danger.withValues(alpha: .15),
              borderRadius: BorderRadius.circular(16),
            ),
            child: const Icon(Icons.delete_rounded, color: C.danger),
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
                  path: t.filePath,
                  title: t.title,
                  audio: t.isAudio,
                ),
                onLongPress: () => _itemSheet(t),
                child: Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(color: C.line),
                  ),
                  child: Row(
                    children: [
                      ClipRRect(
                        borderRadius: BorderRadius.circular(11),
                        child: SizedBox(
                          width: 86,
                          height: 52,
                          child: SmartThumb(task: t, cacheWidth: 200),
                        ),
                      ),
                      const SizedBox(width: 11),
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
                            Text(
                              '${fmtBytes(t.totalBytes)} • ${t.quality}',
                              style: const TextStyle(
                                color: C.dim,
                                fontSize: 11,
                              ),
                            ),
                          ],
                        ),
                      ),
                      GradientCircle(
                        icon: Icons.play_arrow_rounded,
                        colors: C.mintGrad,
                        size: 34,
                        onTap: () => openPlayer(
                          path: t.filePath,
                          title: t.title,
                          audio: t.isAudio,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      );
    },
  );
}

/* ═══════════════ 12) المشغّل ═══════════════ */

class PlayerPage extends StatefulWidget {
  final String? path, url;
  final String title;
  final bool audioHint;
  const PlayerPage({
    super.key,
    this.path,
    this.url,
    required this.title,
    this.audioHint = false,
  });
  @override
  State<PlayerPage> createState() => _PlayerPageState();
}

class _PlayerPageState extends State<PlayerPage> {
  VideoPlayerController? ctrl;
  bool ready = false, failed = false, showUi = true;
  String errMsg = '';
  double? dragValue;
  double speed = 1.0;
  Timer? hideTimer;
  bool isAudio = false;

  @override
  void initState() {
    super.initState();
    isAudio =
        widget.audioHint ||
        (widget.path != null &&
            RegExp(
              r'\.(m4a|mp3|opus|aac|wav)$',
              caseSensitive: false,
            ).hasMatch(widget.path!));
    unawaited(_init());
  }

  Future<void> _init() async {
    try {
      final c = widget.path != null
          ? VideoPlayerController.file(File(widget.path!))
          : VideoPlayerController.networkUrl(Uri.parse(widget.url!));
      ctrl = c;
      await c.initialize();
      c.addListener(_tick);
      await c.play();
      if (!mounted) return;
      setState(() => ready = true);
      _scheduleHide();
    } catch (e) {
      if (!mounted) return;
      setState(() {
        failed = true;
        errMsg = 'لا يمكن تشغيل هذا الملف داخل التطبيق على هذا النظام أو الترميز غير مدعوم.';
      });
    }
  }

  void _tick() {
    if (mounted) setState(() {});
  }

  void _scheduleHide() {
    hideTimer?.cancel();
    hideTimer = Timer(const Duration(seconds: 3), () {
      if (mounted && (ctrl?.value.isPlaying ?? false))
        setState(() => showUi = false);
    });
  }

  void _toggleUi() {
    setState(() => showUi = !showUi);
    if (showUi) _scheduleHide();
  }

  Future<void> _togglePlay() async {
    final c = ctrl;
    if (c == null) return;
    if (c.value.isPlaying) {
      await c.pause();
    } else {
      await c.play();
      _scheduleHide();
    }
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    hideTimer?.cancel();
    ctrl?.removeListener(_tick);
    unawaited(ctrl?.dispose() ?? Future.value());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final v = ctrl?.value;
    final dur = v?.duration ?? Duration.zero;
    final pos = Duration(
      milliseconds: (dragValue ?? (v?.position.inMilliseconds.toDouble() ?? 0))
          .toInt(),
    );
    final maxMs = math.max(1, dur.inMilliseconds).toDouble();
    final posMs = math.min(pos.inMilliseconds.toDouble(), maxMs);
    return Scaffold(
      backgroundColor: Colors.black,
      body: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: ready ? _toggleUi : null,
        child: failed
            ? _fallback()
            : !ready
            ? const Center(child: CircularProgressIndicator(color: C.primary))
            : Stack(
                children: [
                  Center(
                    child: isAudio || (v!.aspectRatio <= 0)
                        ? AudioVisual(
                            title: widget.title,
                            playing: v?.isPlaying ?? false,
                          )
                        : AspectRatio(
                            aspectRatio: v.aspectRatio,
                            child: VideoPlayer(ctrl!),
                          ),
                  ),
                  AnimatedOpacity(
                    opacity: showUi ? 1 : 0,
                    duration: const Duration(milliseconds: 260),
                    child: IgnorePointer(
                      ignoring: !showUi,
                      child: Column(
                        children: [
                          _topBar(),
                          const Spacer(),
                          if (!isAudio) _centerControls(),
                          const Spacer(),
                          _bottomBar(pos, dur, posMs, maxMs),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
      ),
    );
  }

  Widget _topBar() => Container(
    decoration: const BoxDecoration(
      gradient: LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [Colors.black87, Colors.transparent],
      ),
    ),
    child: SafeArea(
      bottom: false,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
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
                onPressed: () => openExternal(widget.path!),
                icon: const Icon(
                  Icons.open_in_new_rounded,
                  color: Colors.white,
                ),
              ),
            if (isAudio) const ChipTag('صوت', C.violet),
          ],
        ),
      ),
    ),
  );

  Widget _centerControls() => Directionality(
    textDirection: TextDirection.ltr,
    child: Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        _seekBtn(Icons.replay_10_rounded, () {
          final c = ctrl!;
          unawaited(c.seekTo(c.value.position - const Duration(seconds: 10)));
          _scheduleHide();
        }),
        const SizedBox(width: 26),
        GestureDetector(
          onTap: _togglePlay,
          child: Container(
            width: 68,
            height: 68,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              gradient: const LinearGradient(colors: C.fireGrad),
              boxShadow: [
                BoxShadow(
                  color: C.primary.withValues(alpha: .55),
                  blurRadius: 26,
                ),
              ],
            ),
            child: Icon(
              (ctrl?.value.isPlaying ?? false)
                  ? Icons.pause_rounded
                  : Icons.play_arrow_rounded,
              color: Colors.white,
              size: 38,
            ),
          ),
        ),
        const SizedBox(width: 26),
        _seekBtn(Icons.forward_10_rounded, () {
          final c = ctrl!;
          unawaited(c.seekTo(c.value.position + const Duration(seconds: 10)));
          _scheduleHide();
        }),
      ],
    ),
  );

  Widget _seekBtn(IconData i, VoidCallback onTap) => GestureDetector(
    onTap: onTap,
    child: Container(
      width: 46,
      height: 46,
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: .12),
        shape: BoxShape.circle,
        border: Border.all(color: Colors.white24),
      ),
      child: Icon(i, color: Colors.white, size: 24),
    ),
  );

  Widget _bottomBar(Duration pos, Duration dur, double posMs, double maxMs) =>
      Container(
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
            padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
            child: Directionality(
              textDirection: TextDirection.ltr,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  SliderTheme(
                    data: SliderTheme.of(context).copyWith(
                      trackHeight: 4,
                      activeTrackColor: C.primary,
                      inactiveTrackColor: Colors.white24,
                      thumbColor: C.primary,
                      overlayColor: C.primary.withValues(alpha: .2),
                      thumbShape: const RoundSliderThumbShape(
                        enabledThumbRadius: 7,
                      ),
                    ),
                    child: Slider(
                      value: posMs,
                      max: maxMs,
                      onChangeStart: (v) => setState(() => dragValue = v),
                      onChanged: (v) => setState(() => dragValue = v),
                      onChangeEnd: (v) {
                        unawaited(
                          ctrl?.seekTo(Duration(milliseconds: v.toInt())) ??
                              Future.value(),
                        );
                        setState(() => dragValue = null);
                        _scheduleHide();
                      },
                    ),
                  ),
                  Row(
                    children: [
                      Text(
                        '${fmtDur(pos)} / ${fmtDur(dur)}',
                        style: const TextStyle(
                          color: Colors.white70,
                          fontSize: 11.5,
                        ),
                      ),
                      const Spacer(),
                      if (isAudio)
                        GestureDetector(
                          onTap: _togglePlay,
                          child: GradientCircle(
                            icon: (ctrl?.value.isPlaying ?? false)
                                ? Icons.pause_rounded
                                : Icons.play_arrow_rounded,
                            size: 40,
                          ),
                        ),
                      if (isAudio) const Spacer(),
                      PopupMenuButton<double>(
                        initialValue: speed,
                        color: C.surfaceHi,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                        onSelected: (s) {
                          setState(() => speed = s);
                          unawaited(
                            ctrl?.setPlaybackSpeed(s) ?? Future.value(),
                          );
                          _scheduleHide();
                        },
                        itemBuilder: (_) => [
                          for (final s in [0.5, 1.0, 1.25, 1.5, 2.0])
                            PopupMenuItem(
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
                            color: Colors.white.withValues(alpha: .12),
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(color: Colors.white24),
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

  Widget _fallback() => Stack(
    children: [
      const GlowBg(),
      SafeArea(
        child: Column(
          children: [
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: IconButton(
                onPressed: () => Navigator.pop(context),
                icon: const Icon(Icons.arrow_back_rounded, color: Colors.white),
              ),
            ),
            Expanded(
              child: Center(
                child: Padding(
                  padding: const EdgeInsets.all(28),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Container(
                        width: 86,
                        height: 86,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          gradient: LinearGradient(
                            colors: [
                              C.gold.withValues(alpha: .25),
                              C.ember.withValues(alpha: .2),
                            ],
                          ),
                          border: Border.all(
                            color: C.gold.withValues(alpha: .4),
                          ),
                        ),
                        child: const Icon(
                          Icons.ondemand_video_rounded,
                          color: C.gold,
                          size: 38,
                        ),
                      ),
                      const SizedBox(height: 16),
                      Text(
                        widget.title,
                        textAlign: TextAlign.center,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontWeight: FontWeight.w900,
                          fontSize: 15,
                        ),
                      ),
                      const SizedBox(height: 8),
                      Text(
                        errMsg,
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                          color: C.dim,
                          fontSize: 12.5,
                          height: 1.8,
                        ),
                      ),
                      if (widget.path != null) ...[
                        const SizedBox(height: 18),
                        GestureDetector(
                          onTap: () => openExternal(widget.path!),
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 24,
                              vertical: 12,
                            ),
                            decoration: BoxDecoration(
                              gradient: const LinearGradient(
                                colors: C.neonGrad,
                              ),
                              borderRadius: BorderRadius.circular(14),
                              boxShadow: [
                                BoxShadow(
                                  color: C.violet.withValues(alpha: .4),
                                  blurRadius: 16,
                                ),
                              ],
                            ),
                            child: const Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(
                                  Icons.open_in_new_rounded,
                                  color: Colors.white,
                                  size: 18,
                                ),
                                SizedBox(width: 8),
                                Text(
                                  'فتح بالمشغل الافتراضي',
                                  style: TextStyle(
                                    color: Colors.white,
                                    fontWeight: FontWeight.w900,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    ],
  );
}

class AudioVisual extends StatefulWidget {
  final String title;
  final bool playing;
  const AudioVisual({super.key, required this.title, required this.playing});
  @override
  State<AudioVisual> createState() => _AudioVisualState();
}

class _AudioVisualState extends State<AudioVisual>
    with SingleTickerProviderStateMixin {
  late final AnimationController c = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1200),
  )..repeat();
  @override
  void dispose() {
    c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Container(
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
              width: 130,
              height: 130,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                gradient: const LinearGradient(colors: C.neonGrad),
                boxShadow: [
                  BoxShadow(
                    color: C.violet.withValues(alpha: .55),
                    blurRadius: 44,
                  ),
                ],
              ),
              child: const Icon(
                Icons.music_note_rounded,
                color: Colors.white,
                size: 60,
              ),
            ),
            const SizedBox(height: 30),
            SizedBox(
              height: 56,
              child: AnimatedBuilder(
                animation: c,
                builder: (_, __) => Row(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: List.generate(9, (i) {
                    final h = widget.playing
                        ? 12 +
                              42 *
                                  (0.5 +
                                      0.5 *
                                          math.sin(
                                            c.value * 2 * math.pi + i * .8,
                                          ))
                        : 10.0;
                    return Container(
                      width: 6,
                      height: h,
                      margin: const EdgeInsets.symmetric(horizontal: 3),
                      decoration: BoxDecoration(
                        gradient: const LinearGradient(
                          colors: C.fireGrad,
                          begin: Alignment.bottomCenter,
                          end: Alignment.topCenter,
                        ),
                        borderRadius: BorderRadius.circular(99),
                      ),
                    );
                  }),
                ),
              ),
            ),
            const SizedBox(height: 24),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 30),
              child: Text(
                widget.title,
                textAlign: TextAlign.center,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontWeight: FontWeight.w900,
                  fontSize: 16,
                  height: 1.6,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/* ═══════════════ 13) الإحصائيات + الإعدادات ═══════════════ */

class StatsSheet extends StatelessWidget {
  const StatsSheet({super.key});
  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: store,
      builder: (_, __) {
        final all = store.tasks;
        final done = store.completedTasks;
        final videos = done.where((t) => !t.isAudio).length;
        final audio = done.where((t) => t.isAudio).length;
        final totalBytes = done.fold<int>(
          0,
          (s, t) => s + math.max(0, t.totalBytes),
        );
        final now = DateTime.now();
        final today = done.where((t) {
          final d = t.completedAt ?? t.createdAt;
          return d.year == now.year && d.month == now.month && d.day == now.day;
        }).length;
        final active = store.activeTasks.length;
        final failed = all.where((t) => t.state == TaskState.failed).length;
        Widget tile(IconData i, Color c, String label, String value) =>
            Expanded(
              child: Container(
                margin: const EdgeInsets.only(bottom: 10),
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: C.surfaceHi,
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(color: C.line),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(i, color: c, size: 22),
                    const SizedBox(height: 8),
                    Text(
                      value,
                      style: const TextStyle(
                        fontSize: 20,
                        fontWeight: FontWeight.w900,
                      ),
                    ),
                    Text(
                      label,
                      style: const TextStyle(color: C.dim, fontSize: 11.5),
                    ),
                  ],
                ),
              ),
            );
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Row(
              children: [
                Icon(Icons.insights_rounded, color: C.mint, size: 24),
                SizedBox(width: 8),
                Text(
                  'الإحصائيات',
                  style: TextStyle(fontSize: 18, fontWeight: FontWeight.w900),
                ),
              ],
            ),
            const SizedBox(height: 14),
            Row(
              children: [
                tile(
                  Icons.check_circle_rounded,
                  C.mint,
                  'مكتمل',
                  '${done.length}',
                ),
                const SizedBox(width: 10),
                tile(
                  Icons.storage_rounded,
                  C.cyan,
                  'الحجم الكلي',
                  fmtBytes(totalBytes),
                ),
              ],
            ),
            Row(
              children: [
                tile(Icons.videocam_rounded, C.primary, 'فيديو', '$videos'),
                const SizedBox(width: 10),
                tile(Icons.graphic_eq_rounded, C.violet, 'صوت', '$audio'),
              ],
            ),
            Row(
              children: [
                tile(Icons.today_rounded, C.gold, 'اليوم', '$today'),
                const SizedBox(width: 10),
                tile(Icons.downloading_rounded, C.ember, 'نشط الآن', '$active'),
              ],
            ),
            if (failed > 0)
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: C.danger.withValues(alpha: .1),
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: C.danger.withValues(alpha: .35)),
                ),
                child: Row(
                  children: [
                    const Icon(
                      Icons.error_outline_rounded,
                      color: C.danger,
                      size: 20,
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        '$failed تنزيل فاشل — يمكن إعادة محاولته من تبويب التنزيلات',
                        style: const TextStyle(color: C.danger, fontSize: 12),
                      ),
                    ),
                  ],
                ),
              ),
          ],
        );
      },
    );
  }
}

class SettingsSheet extends StatelessWidget {
  const SettingsSheet({super.key});
  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: store,
      builder: (_, __) => Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 46,
                height: 46,
                decoration: BoxDecoration(
                  gradient: const LinearGradient(colors: C.fireGrad),
                  borderRadius: BorderRadius.circular(15),
                  boxShadow: [
                    BoxShadow(
                      color: C.primary.withValues(alpha: .4),
                      blurRadius: 14,
                    ),
                  ],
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
                      'لقطة',
                      style: TextStyle(
                        fontSize: 20,
                        fontWeight: FontWeight.w900,
                      ),
                    ),
                    Text(
                      'الإصدار $kVersion — أسرع · أسهل · كل المواقع',
                      style: TextStyle(color: C.dim, fontSize: 11.5),
                    ),
                  ],
                ),
              ),
              GestureDetector(
                onTap: () {
                  Navigator.pop(context);
                  final ctx = AppNav.nav.currentContext;
                  if (ctx != null) showAppSheet(ctx, (_) => const StatsSheet());
                },
                child: Container(
                  width: 40,
                  height: 40,
                  decoration: BoxDecoration(
                    color: C.surfaceHi,
                    borderRadius: BorderRadius.circular(13),
                    border: Border.all(color: C.mint.withValues(alpha: .4)),
                  ),
                  child: const Icon(
                    Icons.insights_rounded,
                    color: C.mint,
                    size: 20,
                  ),
                ),
              ),
            ],
          ),
          const SectionTitle('جودة التنزيل السريع'),
          SegmentedButton<String>(
            segments: const [
              ButtonSegment(value: 'best', label: Text('أعلى جودة')),
              ButtonSegment(value: 'balanced', label: Text('متوازنة')),
              ButtonSegment(value: 'audio', label: Text('صوت')),
            ],
            selected: {store.quickQuality},
            onSelectionChanged: (s) => store.setQuickQuality(s.first),
            style: ButtonStyle(
              backgroundColor: WidgetStateProperty.resolveWith(
                (st) => st.contains(WidgetState.selected)
                    ? C.primary.withValues(alpha: .25)
                    : C.surfaceHi,
              ),
              foregroundColor: WidgetStateProperty.all(C.text),
              side: WidgetStateProperty.all(const BorderSide(color: C.line)),
            ),
          ),
          const SectionTitle('اتصالات متوازية لكل ملف (ضد الخنق)'),
          SegmentedButton<int>(
            segments: const [
              ButtonSegment(value: 1, label: Text('1')),
              ButtonSegment(value: 2, label: Text('2')),
              ButtonSegment(value: 3, label: Text('3')),
              ButtonSegment(value: 4, label: Text('4')),
            ],
            selected: {store.parallel},
            onSelectionChanged: (s) => store.setParallel(s.first),
            style: ButtonStyle(
              backgroundColor: WidgetStateProperty.resolveWith(
                (st) => st.contains(WidgetState.selected)
                    ? C.cyan.withValues(alpha: .22)
                    : C.surfaceHi,
              ),
              foregroundColor: WidgetStateProperty.all(C.text),
              side: WidgetStateProperty.all(const BorderSide(color: C.line)),
            ),
          ),
          const SizedBox(height: 4),
          const Text(
            'كلما زادت الاتصالات زادت السرعة على الروابط المخنوقة (يوتيوب). 3 خيار ممتاز.',
            style: TextStyle(color: C.dim, fontSize: 11, height: 1.7),
          ),
          const SectionTitle('التنزيلات المتزامنة'),
          SegmentedButton<int>(
            segments: const [
              ButtonSegment(value: 1, label: Text('1')),
              ButtonSegment(value: 2, label: Text('2')),
              ButtonSegment(value: 3, label: Text('3')),
            ],
            selected: {store.maxConcurrent},
            onSelectionChanged: (s) => store.setMaxConcurrent(s.first),
            style: ButtonStyle(
              backgroundColor: WidgetStateProperty.resolveWith(
                (st) => st.contains(WidgetState.selected)
                    ? C.violet.withValues(alpha: .25)
                    : C.surfaceHi,
              ),
              foregroundColor: WidgetStateProperty.all(C.text),
              side: WidgetStateProperty.all(const BorderSide(color: C.line)),
            ),
          ),
          const SectionTitle('مجلد الحفظ'),
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: C.surfaceHi,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: C.line),
            ),
            child: Row(
              children: [
                const Icon(Icons.folder_rounded, color: C.gold, size: 20),
                const SizedBox(width: 10),
                Expanded(
                  child: Directionality(
                    textDirection: TextDirection.ltr,
                    child: Text(
                      store.dirPath,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(color: C.dim, fontSize: 10.5),
                    ),
                  ),
                ),
                IconButton(
                  onPressed: () {
                    unawaited(
                      Clipboard.setData(ClipboardData(text: store.dirPath)),
                    );
                    appSnack(
                      'نُسخ مسار المجلد',
                      icon: Icons.copy_rounded,
                      color: C.violet,
                    );
                  },
                  icon: const Icon(Icons.copy_rounded, color: C.cyan, size: 18),
                ),
              ],
            ),
          ),
          const SizedBox(height: 14),
          GestureDetector(
            onTap: () async {
              final (count, bytes) = await store.cleanOrphanParts();
              appSnack(
                count == 0
                    ? 'لا ملفات مؤقتة يتيمة'
                    : 'نُظّف $count ملف مؤقت (${fmtBytes(bytes)})',
                icon: Icons.cleaning_services_rounded,
                color: C.mint,
              );
            },
            child: Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(vertical: 13),
              decoration: BoxDecoration(
                color: C.cyan.withValues(alpha: .1),
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: C.cyan.withValues(alpha: .4)),
              ),
              child: const Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(
                    Icons.cleaning_services_rounded,
                    color: C.cyan,
                    size: 19,
                  ),
                  SizedBox(width: 8),
                  Text(
                    'تنظيف الملفات المؤقتة اليتيمة',
                    style: TextStyle(
                      color: C.cyan,
                      fontWeight: FontWeight.w800,
                      fontSize: 13,
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 10),
          GestureDetector(
            onTap: () async {
              final ok = await confirmDialog(
                context,
                'مسح المكتملة',
                'سيُحذف كل ملفات المكتبة نهائيًا من الجهاز. هل أنت متأكد؟',
                'حذف الكل',
              );
              if (ok) {
                await store.clearCompleted();
                appSnack(
                  'مُسحت كل الملفات المكتملة',
                  icon: Icons.delete_sweep_rounded,
                  color: C.gold,
                );
              }
            },
            child: Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(vertical: 13),
              decoration: BoxDecoration(
                color: C.danger.withValues(alpha: .1),
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: C.danger.withValues(alpha: .4)),
              ),
              child: const Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(Icons.delete_sweep_rounded, color: C.danger, size: 19),
                  SizedBox(width: 8),
                  Text(
                    'مسح كل الملفات المكتملة',
                    style: TextStyle(
                      color: C.danger,
                      fontWeight: FontWeight.w800,
                      fontSize: 13,
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 16),
          const Text(
            '⚖️ نزّل فقط المحتوى الذي تملك حق تنزيله. تنزيل فيديوهات يوتيوب قد يخالف شروط استخدام الموقع.',
            style: TextStyle(color: C.dim, fontSize: 11, height: 1.9),
          ),
        ],
      ),
    );
  }
}
