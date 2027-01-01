// ══════════════════════════════════════════════════════════════════════
//  lib/main.dart — KM2 MUSIC v19.8
//  Ctrl+A → Delete → الصق هذا الملف كله → Ctrl+S
//
//  إصلاح المشاكل:
//  ✓ تطبيق يفتح بدون أخطاء
//  ✓ مشغل فيديو داخلي يعمل
//  ✓ فحص الروابط قبل التحميل
//  ✓ تصحيح الامتداد تلقائيًا
//  ✓ دمج الصورة والصوت
//
//  ▸ AndroidManifest.xml:
//    <uses-permission android:name="android.permission.INTERNET"/>
//    <uses-permission android:name="android.permission.ACCESS_NETWORK_STATE"/>
//    <uses-permission android:name="android.permission.WAKE_LOCK"/>
//    داخل <application>: android:usesCleartextTraffic="true"
//  ▸ android/gradle.properties: kotlin.incremental=false
// ═════════════════════════════════════════════════════════════════════

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:app_links/app_links.dart';
import 'package:dio/dio.dart';
import 'package:audio_session/audio_session.dart';
import 'package:background_downloader/background_downloader.dart' as bd;
import 'package:path_provider/path_provider.dart';
import 'package:webview_flutter/webview_flutter.dart';
import 'package:webview_flutter_wkwebview/webview_flutter_wkwebview.dart';
import 'package:video_player/video_player.dart';
import 'package:gal/gal.dart';
import 'package:open_filex/open_filex.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

import 'laqta_api.dart';
import 'laqta_service.dart';

const String uaIPhone =
    'Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Mobile/15E148 Safari/604.1';

/// يجبر فيديوهات الصفحة على التشغيل داخلها في الآيفون
const String kInline = r"""
(function(){
  if(window.__km2Inline) return;
  window.__km2Inline=true;
  // لا ندع الصفحة تعرف أنها أصبحت في الخلفية
  Object.defineProperty(document,'hidden',{get:function(){return false;}});
  Object.defineProperty(document,'visibilityState',{get:function(){return 'visible';}});
  ['visibilitychange','webkitvisibilitychange','pagehide'].forEach(function(n){
    window.addEventListener(n,function(e){e.stopImmediatePropagation();},true);
  });
  window.__km2Keep=function(){
    window.__km2Video=Array.prototype.find.call(
      document.querySelectorAll('video'),
      function(v){return !v.paused&&!v.ended;})||window.__km2Video;
  };
  window.__km2Resume=function(){
    var v=window.__km2Video;
    if(v&&v.paused&&!v.ended) v.play().catch(function(){});
  };
  function mark(v){
    v.setAttribute('playsinline','');
    v.setAttribute('webkit-playsinline','');
  }
  function all(){ document.querySelectorAll('video').forEach(mark); }
  var play=HTMLMediaElement.prototype.play;
  HTMLMediaElement.prototype.play=function(){
    if(this.tagName==='VIDEO') mark(this);
    return play.apply(this,arguments);
  };
  HTMLVideoElement.prototype.webkitEnterFullscreen=function(){};
  HTMLVideoElement.prototype.webkitEnterFullScreen=function(){};
  new MutationObserver(all).observe(document,{childList:true,subtree:true});
  all();
})();
""";

/// رابط فيديو تيك توك الظاهر على الشاشة (داخل صفحة التصفّح)
const String kTikTokCurrent = r"""
(function(){
  var best=null, area=0;
  document.querySelectorAll('video').forEach(function(v){
    var r=v.getBoundingClientRect();
    var a=Math.max(0,Math.min(r.bottom,innerHeight)-Math.max(r.top,0))*
          Math.max(0,Math.min(r.right,innerWidth)-Math.max(r.left,0));
    if(a>area){area=a;best=v;}
  });
  for(var n=best;n&&n!==document.body;n=n.parentElement){
    if(n.getBoundingClientRect().height>innerHeight*1.5) break;
    var m=(n.id||'').match(/\d{15,}/);
    if(m) return 'https://www.tiktok.com/@_/video/'+m[0];
    var a=n.querySelector('a[href*="/video/"]');
    if(a) return a.href;
  }
  return '';
})();
""";

const String uaMobile =
    'Mozilla/5.0 (Linux; Android 14; Pixel 8) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/124.0.0.0 Mobile Safari/537.36';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  if (Platform.isAndroid || Platform.isIOS) {
    try {
      bd.FileDownloader().configureNotification(
        running: const bd.TaskNotification('جارٍ التنزيل', '{filename}'),
        complete: const bd.TaskNotification('اكتمل التنزيل', '{filename}'),
        error: const bd.TaskNotification('تعذّر التنزيل', '{filename}'),
        paused: const bd.TaskNotification('التنزيل متوقف مؤقتًا', '{filename}'),
        progressBar: true,
      );
      await bd.FileDownloader().start(autoCleanDatabase: true);
      unawaited(
        bd.FileDownloader().permissions.request(
          bd.PermissionType.notifications,
        ),
      );
    } catch (e) {
      store.log('background downloader: $e');
    }
  }
  try {
    await store.init();
  } catch (e) {
    store.log('init: $e');
  }
  runApp(const TarabApp());
}

// ══════════════════ جدول itag ══════════════════

class ItagInfo {
  final int height, kbps;
  final String kind, container;
  const ItagInfo(this.height, this.kbps, this.kind, this.container);
}

const Map<int, ItagInfo> kItags = <int, ItagInfo>{
  18: ItagInfo(360, 0, 'ready', 'mp4'),
  22: ItagInfo(720, 0, 'ready', 'mp4'),
  37: ItagInfo(1080, 0, 'ready', 'mp4'),
  59: ItagInfo(480, 0, 'ready', 'mp4'),
  78: ItagInfo(480, 0, 'ready', 'mp4'),
  133: ItagInfo(240, 0, 'video', 'mp4'),
  134: ItagInfo(360, 0, 'video', 'mp4'),
  135: ItagInfo(480, 0, 'video', 'mp4'),
  136: ItagInfo(720, 0, 'video', 'mp4'),
  137: ItagInfo(1080, 0, 'video', 'mp4'),
  138: ItagInfo(4320, 0, 'video', 'mp4'),
  264: ItagInfo(1440, 0, 'video', 'mp4'),
  266: ItagInfo(2160, 0, 'video', 'mp4'),
  298: ItagInfo(720, 0, 'video', 'mp4'),
  299: ItagInfo(1080, 0, 'video', 'mp4'),
  304: ItagInfo(1440, 0, 'video', 'mp4'),
  305: ItagInfo(2160, 0, 'video', 'mp4'),
  160: ItagInfo(144, 0, 'video', 'webm'),
  242: ItagInfo(240, 0, 'video', 'webm'),
  243: ItagInfo(360, 0, 'video', 'webm'),
  244: ItagInfo(480, 0, 'video', 'webm'),
  247: ItagInfo(720, 0, 'video', 'webm'),
  248: ItagInfo(1080, 0, 'video', 'webm'),
  271: ItagInfo(1440, 0, 'video', 'webm'),
  272: ItagInfo(4320, 0, 'video', 'webm'),
  302: ItagInfo(720, 0, 'video', 'webm'),
  303: ItagInfo(1080, 0, 'video', 'webm'),
  308: ItagInfo(1440, 0, 'video', 'webm'),
  313: ItagInfo(2160, 0, 'video', 'webm'),
  315: ItagInfo(2160, 0, 'video', 'webm'),
  139: ItagInfo(0, 48, 'audio', 'm4a'),
  140: ItagInfo(0, 128, 'audio', 'm4a'),
  141: ItagInfo(0, 256, 'audio', 'm4a'),
  256: ItagInfo(0, 192, 'audio', 'm4a'),
  258: ItagInfo(0, 384, 'audio', 'm4a'),
  249: ItagInfo(0, 50, 'audio', 'webm'),
  250: ItagInfo(0, 70, 'audio', 'webm'),
  251: ItagInfo(0, 160, 'audio', 'webm'),
};

// ══════════════════ كشف الحاوية ══════════════════

Future<Uint8List> headBytes(File f, int n) async {
  final RandomAccessFile r = await f.open();
  try {
    final int len = await f.length();
    return r.readSync(math.min(n, len));
  } finally {
    await r.close();
  }
}

String sniffContainer(Uint8List h) {
  if (h.length < 8) return 'unknown';
  if (h[0] == 0x1A && h[1] == 0x45 && h[2] == 0xDF && h[3] == 0xA3)
    return 'webm';
  final String box = String.fromCharCodes(h.sublist(4, 8));
  if (box == 'ftyp' ||
      box == 'moov' ||
      box == 'mdat' ||
      box == 'free' ||
      box == 'skip')
    return 'mp4';
  if (box == 'styp' || box == 'moof' || box == 'sidx') return 'frag';
  if (h[0] == 0x47) return 'ts';
  if (h[0] == 0x49 && h[1] == 0x44 && h[2] == 0x33) return 'mp3';
  if (h[0] == 0xFF && (h[1] & 0xE0) == 0xE0) return 'mp3';
  if (h[0] == 0x4F && h[1] == 0x67 && h[2] == 0x67 && h[3] == 0x53)
    return 'ogg';
  return 'unknown';
}

String containerFromMime(String mime) {
  final String m = mime.toLowerCase();
  if (m.contains('webm')) return 'webm';
  if (m.contains('matroska')) return 'mkv';
  if (m.contains('m4a')) return 'm4a';
  if (m.contains('mp4')) return m.startsWith('audio') ? 'm4a' : 'mp4';
  if (m.contains('mpegurl') || m.contains('m3u8')) return 'ts';
  if (m.startsWith('audio') && m.contains('mpeg')) return 'mp3';
  if (m.contains('ogg')) return 'ogg';
  return '';
}

// ══════════════════ مُدمِج MP4 ══════════════════

class _B {
  final String type;
  final int start, ps, pe;
  const _B(this.type, this.start, this.ps, this.pe);
  int get end => pe;
}

_B? _find(List<_B> l, String t) {
  for (final _B b in l) {
    if (b.type == t) return b;
  }
  return null;
}

List<_B> _boxes(Uint8List d, int from, int to) {
  final List<_B> out = <_B>[];
  int p = from;
  while (p + 8 <= to) {
    int size = ByteData.sublistView(d, p, p + 8).getUint32(0);
    final String type = String.fromCharCodes(d.sublist(p + 4, p + 8));
    int hs = 8;
    if (size == 1) {
      if (p + 16 > to) break;
      size = ByteData.sublistView(d, p + 8, p + 16).getUint64(0);
      hs = 16;
    } else if (size == 0) {
      size = to - p;
    }
    if (size < hs || p + size > to) break;
    out.add(_B(type, p, p + hs, p + size));
    p += size;
  }
  return out;
}

Uint8List _u32(int v) {
  final Uint8List b = Uint8List(4);
  ByteData.sublistView(b).setUint32(0, v);
  return b;
}

Uint8List _tag(String s) => Uint8List.fromList(s.codeUnits);

Uint8List _cat(List<Uint8List> ps) {
  int n = 0;
  for (final Uint8List p in ps) {
    n += p.length;
  }
  final Uint8List o = Uint8List(n);
  int k = 0;
  for (final Uint8List p in ps) {
    o.setRange(k, k + p.length, p);
    k += p.length;
  }
  return o;
}

Uint8List _box(String t, Uint8List p) =>
    _cat(<Uint8List>[_u32(p.length + 8), _tag(t), p]);

Uint8List _full(String t, Uint8List p) => _box(
  t,
  _cat(<Uint8List>[
    Uint8List.fromList(<int>[0, 0, 0, 0]),
    p,
  ]),
);

Uint8List _mdatHead(int len) {
  if (len + 8 <= 0xFFFFFFFF)
    return _cat(<Uint8List>[_u32(len + 8), _tag('mdat')]);
  final Uint8List b = Uint8List(16);
  ByteData.sublistView(b).setUint32(0, 1);
  b.setRange(4, 8, _tag('mdat'));
  ByteData.sublistView(b).setUint64(8, len + 16);
  return b;
}

class _S {
  final int size, offset;
  const _S(this.size, this.offset);
}

class _T {
  final _B trak, stsd;
  final Uint8List stts;
  final Uint8List? ctts, stss;
  final List<int> dur = <int>[];
  final List<_S> samples = <_S>[];
  List<int> offs = <int>[];
  int ts = 1, total = 0, ptr = 0;
  double next = 0;
  _T(this.trak, this.stsd, this.stts, this.ctts, this.stss);
  bool get done => ptr >= samples.length;
}

_T? _readTrack(Uint8List d, _B trak, String want) {
  final _B? mdia = _find(_boxes(d, trak.ps, trak.pe), 'mdia');
  if (mdia == null) return null;
  final List<_B> mb = _boxes(d, mdia.ps, mdia.pe);
  final _B? hdlr = _find(mb, 'hdlr');
  if (hdlr == null || hdlr.pe - hdlr.ps < 12) return null;
  if (String.fromCharCodes(d.sublist(hdlr.ps + 8, hdlr.ps + 12)) != want)
    return null;
  final _B? mdhd = _find(mb, 'mdhd');
  final _B? minf = _find(mb, 'minf');
  if (mdhd == null || minf == null) return null;
  final _B? stbl = _find(_boxes(d, minf.ps, minf.pe), 'stbl');
  if (stbl == null) return null;
  final List<_B> sb = _boxes(d, stbl.ps, stbl.pe);
  final _B? stsd = _find(sb, 'stsd');
  final _B? stts = _find(sb, 'stts');
  final _B? stsz = _find(sb, 'stsz');
  final _B? stsc = _find(sb, 'stsc');
  final _B? off = _find(sb, 'stco') ?? _find(sb, 'co64');
  final _B? tkhd = _find(_boxes(d, trak.ps, trak.pe), 'tkhd');
  if (stsd == null ||
      stts == null ||
      stsz == null ||
      stsc == null ||
      off == null ||
      tkhd == null) {
    return null;
  }
  final int ver = d[mdhd.ps];
  final int ts = ver == 1
      ? ByteData.sublistView(d, mdhd.ps + 20, mdhd.ps + 24).getUint32(0)
      : ByteData.sublistView(d, mdhd.ps + 12, mdhd.ps + 16).getUint32(0);
  if (ts <= 0) return null;

  final List<int> durs = <int>[];
  final ByteData td = ByteData.sublistView(d, stts.ps, stts.pe);
  final int tn = td.getUint32(4);
  for (int i = 0; i < tn; i++) {
    final int o = 8 + i * 8;
    if (o + 8 > td.lengthInBytes) break;
    final int c = td.getUint32(o), dl = td.getUint32(o + 4);
    for (int k = 0; k < c; k++) {
      durs.add(dl);
    }
  }
  if (durs.isEmpty) return null;

  final ByteData sd = ByteData.sublistView(d, stsz.ps, stsz.pe);
  final int uni = sd.getUint32(4), sn = sd.getUint32(8);
  final List<int> sizes = <int>[];
  for (int i = 0; i < sn; i++) {
    sizes.add(uni != 0 ? uni : sd.getUint32(12 + i * 4));
  }
  if (sizes.isEmpty) return null;

  final ByteData od = ByteData.sublistView(d, off.ps, off.pe);
  final int cn = od.getUint32(4);
  final List<int> chunks = <int>[];
  for (int i = 0; i < cn; i++) {
    chunks.add(
      off.type == 'stco' ? od.getUint32(8 + i * 4) : od.getUint64(8 + i * 8),
    );
  }
  if (chunks.isEmpty) return null;

  final ByteData cd = ByteData.sublistView(d, stsc.ps, stsc.pe);
  final int scn = cd.getUint32(4);
  final List<List<int>> sc = <List<int>>[];
  for (int i = 0; i < scn; i++) {
    final int o = 8 + i * 12;
    if (o + 12 > cd.lengthInBytes) break;
    sc.add(<int>[cd.getUint32(o), cd.getUint32(o + 4)]);
  }
  if (sc.isEmpty) return null;

  final List<_S> ss = <_S>[];
  int si = 0, acc = 0;
  for (int ci = 0; ci < chunks.length && si < sizes.length; ci++) {
    int e = 0;
    for (int k = 0; k < sc.length; k++) {
      if (sc[k][0] <= ci + 1) {
        e = k;
      } else {
        break;
      }
    }
    int o = chunks[ci];
    final int per = sc[e][1];
    for (int k = 0; k < per && si < sizes.length; k++) {
      ss.add(_S(sizes[si], o));
      acc += si < durs.length ? durs[si] : durs.last;
      o += sizes[si];
      si++;
    }
  }
  if (ss.isEmpty) return null;

  final _B? ctts = _find(sb, 'ctts');
  final _B? stss = _find(sb, 'stss');
  final _T t = _T(
    trak,
    stsd,
    Uint8List.sublistView(d, stts.start, stts.end),
    ctts == null ? null : Uint8List.sublistView(d, ctts.start, ctts.end),
    stss == null ? null : Uint8List.sublistView(d, stss.start, stss.end),
  );
  t.ts = ts;
  t.dur.addAll(durs);
  t.samples.addAll(ss);
  t.total = acc;
  t.offs = List<int>.filled(ss.length, 0);
  return t;
}

Uint8List _stbl(_T t, Uint8List d, bool sync) {
  final int n = t.samples.length;
  final bool big = t.offs.any((int o) => o > 0xFFFFFFFF);
  final List<Uint8List> szParts = <Uint8List>[_u32(0), _u32(n)];
  for (final _S s in t.samples) {
    szParts.add(_u32(s.size));
  }
  final List<Uint8List> offParts = <Uint8List>[_u32(n)];
  for (final int o in t.offs) {
    offParts.add(
      big ? _cat(<Uint8List>[_u32(o >> 32), _u32(o & 0xFFFFFFFF)]) : _u32(o),
    );
  }
  final List<Uint8List> parts = <Uint8List>[
    Uint8List.sublistView(d, t.stsd.start, t.stsd.end),
    t.stts,
  ];
  if (t.ctts != null) parts.add(t.ctts!);
  if (sync && t.stss != null) parts.add(t.stss!);
  parts.add(_full('stsz', _cat(szParts)));
  parts.add(
    _full('stsc', _cat(<Uint8List>[_u32(1), _u32(1), _u32(1), _u32(1)])),
  );
  parts.add(_full(big ? 'co64' : 'stco', _cat(offParts)));
  return _box('stbl', _cat(parts));
}

Uint8List _trak(Uint8List d, _T t, int id, bool sync) {
  final List<Uint8List> out = <Uint8List>[];
  for (final _B b in _boxes(d, t.trak.ps, t.trak.pe)) {
    if (b.type == 'tkhd') {
      final Uint8List raw = Uint8List.fromList(d.sublist(b.ps + 12, b.ps + 16));
      ByteData.sublistView(raw).setUint32(0, id);
      out.add(
        _cat(<Uint8List>[
          Uint8List.sublistView(d, b.start, b.ps + 12),
          raw,
          Uint8List.sublistView(d, b.ps + 16, b.end),
        ]),
      );
    } else if (b.type == 'edts') {
      continue;
    } else if (b.type == 'mdia') {
      final List<Uint8List> mp = <Uint8List>[];
      for (final _B m in _boxes(d, b.ps, b.pe)) {
        if (m.type == 'minf') {
          final List<Uint8List> ip = <Uint8List>[];
          for (final _B n in _boxes(d, m.ps, m.pe)) {
            ip.add(
              n.type == 'stbl'
                  ? _stbl(t, d, sync)
                  : Uint8List.sublistView(d, n.start, n.end),
            );
          }
          mp.add(_box('minf', _cat(ip)));
        } else {
          mp.add(Uint8List.sublistView(d, m.start, m.end));
        }
      }
      out.add(_box('mdia', _cat(mp)));
    } else {
      out.add(Uint8List.sublistView(d, b.start, b.end));
    }
  }
  return _box('trak', _cat(out));
}

Future<void> muxMp4(String vPath, String aPath, String outPath) async {
  final File vf = File(vPath);
  final File af = File(aPath);
  if (!await vf.exists() || !await af.exists()) throw 'ملفات الدمج مفقودة';
  final Uint8List vd = await vf.readAsBytes();
  final Uint8List ad = await af.readAsBytes();
  final _B? vm = _find(_boxes(vd, 0, vd.length), 'moov');
  final _B? am = _find(_boxes(ad, 0, ad.length), 'moov');
  if (vm == null || am == null) throw 'بنية MP4 غير مدعومة للدمج';
  _T? vt;
  _T? at;
  for (final _B b in _boxes(vd, vm.ps, vm.pe)) {
    if (b.type == 'trak') vt ??= _readTrack(vd, b, 'vide');
  }
  for (final _B b in _boxes(ad, am.ps, am.pe)) {
    if (b.type == 'trak') at ??= _readTrack(ad, b, 'soun');
  }
  if (vt == null || at == null) throw 'مسار فيديو/صوت غير صالح';
  final _B? mvhd = _find(_boxes(vd, vm.ps, vm.pe), 'mvhd');
  if (mvhd == null) throw 'ملف الفيديو ناقص';
  final int mver = vd[mvhd.ps];
  final int mts = mver == 1
      ? ByteData.sublistView(vd, mvhd.ps + 20, mvhd.ps + 24).getUint32(0)
      : ByteData.sublistView(vd, mvhd.ps + 12, mvhd.ps + 16).getUint32(0);
  if (mts <= 0) throw 'مقياس زمن غير صالح';
  final int maxDur = math.max(
    (vt.total * mts / vt.ts).round(),
    (at.total * mts / at.ts).round(),
  );

  int dataLen = 0;
  for (final _S s in vt.samples) {
    dataLen += s.size;
  }
  for (final _S s in at.samples) {
    dataLen += s.size;
  }
  final Uint8List head = _mdatHead(dataLen);
  final _B? ft = _find(_boxes(vd, 0, vd.length), 'ftyp');
  final Uint8List ftyp = ft != null
      ? Uint8List.sublistView(vd, ft.start, ft.end)
      : _box(
          'ftyp',
          _cat(<Uint8List>[
            _tag('isom'),
            _u32(512),
            _tag('isom'),
            _tag('mp41'),
          ]),
        );
  int cur = ftyp.length + head.length;
  final RandomAccessFile vr = await vf.open();
  final RandomAccessFile ar = await af.open();
  final File tmp = File('$outPath.mtmp');
  final RandomAccessFile out = await tmp.open(mode: FileMode.write);
  final Uint8List buf = Uint8List(256 * 1024);
  int tick = 0;
  try {
    while (!vt.done || !at.done) {
      final bool tv = at.done || (!vt.done && vt.next <= at.next);
      final _T t = tv ? vt : at;
      final RandomAccessFile src = tv ? vr : ar;
      final _S s = t.samples[t.ptr];
      t.offs[t.ptr] = cur;
      int rem = s.size;
      int off = s.offset;
      while (rem > 0) {
        final int n = math.min(rem, buf.length);
        src.setPositionSync(off);
        src.readIntoSync(buf, 0, n);
        out.writeFromSync(buf, 0, n);
        off += n;
        rem -= n;
      }
      cur += s.size;
      final int du = t.ptr < t.dur.length
          ? t.dur[t.ptr]
          : (t.dur.isNotEmpty ? t.dur.last : 1);
      t.next += du / t.ts;
      t.ptr++;
      tick++;
      if (tick % 700 == 0) await Future<void>.delayed(Duration.zero);
    }
  } finally {
    await vr.close();
    await ar.close();
    await out.close();
  }
  Uint8List mv = Uint8List.sublistView(vd, mvhd.start, mvhd.end);
  if (mver == 0 && mvhd.pe - mvhd.ps >= 20) {
    final Uint8List cp = Uint8List.fromList(mv);
    ByteData.sublistView(cp, 16, 20).setUint32(0, maxDur);
    mv = cp;
  }
  final Uint8List trex1 = _full(
    'trex',
    _cat(<Uint8List>[_u32(1), _u32(1), _u32(0), _u32(0), _u32(0)]),
  );
  final Uint8List trex2 = _full(
    'trex',
    _cat(<Uint8List>[_u32(2), _u32(1), _u32(0), _u32(0), _u32(0)]),
  );
  final Uint8List moov = _box(
    'moov',
    _cat(<Uint8List>[
      mv,
      _trak(vd, vt, 1, true),
      _trak(ad, at, 2, false),
      _box('mvex', _cat(<Uint8List>[trex1, trex2])),
    ]),
  );
  final IOSink sink = File(outPath).openWrite();
  try {
    sink.add(ftyp);
    sink.add(head);
    await sink.flush();
    final RandomAccessFile rd = await tmp.open();
    try {
      int pos = 0;
      while (pos < dataLen) {
        final int n = math.min(dataLen - pos, 1 << 20);
        rd.setPositionSync(pos);
        sink.add(rd.readSync(n));
        pos += n;
      }
      await sink.flush();
    } finally {
      await rd.close();
    }
    sink.add(moov);
    await sink.flush();
  } finally {
    await sink.close();
  }
  if (await tmp.exists()) await tmp.delete().catchError((_) => tmp);
}

/// يستخرج مسار الصوت من ملف MP4 إلى M4A دون إعادة ترميز
Future<void> extractM4a(String inPath, String outPath) async {
  final Uint8List d = await File(inPath).readAsBytes();
  final _B? moovIn = _find(_boxes(d, 0, d.length), 'moov');
  if (moovIn == null) throw 'هذا الملف لا يدعم استخراج الصوت';
  _T? at;
  for (final _B b in _boxes(d, moovIn.ps, moovIn.pe)) {
    if (b.type == 'trak') at ??= _readTrack(d, b, 'soun');
  }
  final _B? mvhd = _find(_boxes(d, moovIn.ps, moovIn.pe), 'mvhd');
  if (at == null || mvhd == null) throw 'لا يوجد صوت يمكن استخراجه';

  final Uint8List ftyp = _box(
    'ftyp',
    _cat(<Uint8List>[_tag('M4A '), _u32(0), _tag('M4A '), _tag('isom')]),
  );
  int length = 0;
  for (final _S s in at.samples) {
    if (s.offset + s.size > d.length) throw 'الملف غير مكتمل';
    length += s.size;
  }
  final Uint8List head = _mdatHead(length);
  final BytesBuilder data = BytesBuilder(copy: false);
  int cur = ftyp.length + head.length;
  for (int i = 0; i < at.samples.length; i++) {
    final _S s = at.samples[i];
    at.offs[i] = cur;
    data.add(Uint8List.sublistView(d, s.offset, s.offset + s.size));
    cur += s.size;
  }

  // مدة الملف الجديد هي مدة الصوت
  final Uint8List mv = Uint8List.fromList(
    Uint8List.sublistView(d, mvhd.start, mvhd.end),
  );
  if (d[mvhd.ps] == 0) {
    final ByteData view = ByteData.sublistView(mv);
    final int scale = view.getUint32(20);
    view.setUint32(24, (at.total * scale / at.ts).round());
  }
  final IOSink sink = File(outPath).openWrite();
  try {
    sink.add(ftyp);
    sink.add(head);
    sink.add(data.takeBytes());
    sink.add(_box('moov', _cat(<Uint8List>[mv, _trak(d, at, 1, false)])));
    await sink.flush();
  } finally {
    await sink.close();
  }
}

// ══════════════════ الهوية ══════════════════

class C {
  static bool dark = true;
  static Color _p(int night, int day) => Color(dark ? night : day);
  static Color get bg => _p(0xFF05060D, 0xFFF3F6FD);
  static Color get surface => _p(0xFF0E1120, 0xFFFFFFFF);
  static Color get card => _p(0xFF151A2E, 0xFFFFFFFF);
  static Color get line => _p(0xFF262D48, 0xFFDDE4F3);
  static Color get cyan => _p(0xFF29C5FF, 0xFF0A72E8);
  static Color get text => _p(0xFFF5F7FA, 0xFF101733);
  static Color get dim => _p(0xFF8C93AD, 0xFF626B87);
  static const Color teal = Color(0xFF0E9FB4);
  static const Color blue = Color(0xFF2E7BFF);
  static const Color red = Color(0xFFE23A4E);
  static const Color amber = Color(0xFFF5A524);
  static const Color green = Color(0xFF22C55E);
  static const Color violet = Color(0xFF8B5CF6);
  static const Color lime = Color(0xFFA3E635);
  static List<Color> get wave => <Color>[teal, cyan];
  static List<Color> get ocean => <Color>[blue, cyan];
  static const List<Color> turbo = <Color>[green, lime];
  static const List<Color> hot = <Color>[red, amber];
  static const List<Color> grape = <Color>[violet, blue];
}

Color op(Color c, double a) => c.withValues(alpha: a);

LinearGradient grad(List<Color> c) => LinearGradient(
  colors: c,
  begin: Alignment.topLeft,
  end: Alignment.bottomRight,
);

BoxDecoration dec({Color? color, double r = 18, Color? bc}) => BoxDecoration(
  color: color ?? C.surface,
  borderRadius: BorderRadius.circular(r),
  border: Border.all(color: bc ?? C.line),
);

String fSize(num b) {
  if (b <= 0) return '—';
  if (b < 1024) return '$b B';
  if (b < 1048576) return '${(b / 1024).toStringAsFixed(0)}KB';
  if (b < 1073741824) return '${(b / 1048576).toStringAsFixed(1)}MB';
  return '${(b / 1073741824).toStringAsFixed(2)}GB';
}

String fSpeed(double s) => s <= 0 ? '—' : '${fSize(s)}/s';

String fEta(double sp, int left) {
  if (sp <= 0 || left <= 0) return '—';
  final int s = (left / sp).ceil();
  if (s < 60) return '$s ث';
  if (s < 3600) return '${(s / 60).ceil()} د';
  return '${(s / 3600).toStringAsFixed(1)} س';
}

String fDur(Duration? d) {
  if (d == null) return '—';
  String t(int n) => n.toString().padLeft(2, '0');
  final int h = d.inHours;
  final int m = d.inMinutes % 60;
  final int s = d.inSeconds % 60;
  return h > 0 ? '$h:${t(m)}:${t(s)}' : '$m:${t(s)}';
}

String fDate(DateTime d) {
  String t(int n) => n.toString().padLeft(2, '0');
  return '${t(d.day)}-${t(d.month)}-${d.year}';
}

String fClock(DateTime d) {
  String t(int n) => n.toString().padLeft(2, '0');
  return '${t(d.hour)}:${t(d.minute)}';
}

String safeName(String s) {
  String r = s.replaceAll(RegExp(r'[\\/:*?"<>|\n\r\t]'), ' ').trim();
  if (r.length > 80) r = r.substring(0, 80).trim();
  return r.isEmpty ? 'media' : r;
}

Future<String> uniq(String dir, String base, String ext) async {
  String p = '$dir/$base.$ext';
  int i = 1;
  while (await File(p).exists()) {
    p = '$dir/$base ($i).$ext';
    i++;
  }
  return p;
}

String unesc(String s) {
  return s
      .replaceAll(r'\u0026', '&')
      .replaceAll(r'\u003d', '=')
      .replaceAll(r'\u003D', '=')
      .replaceAll(r'\/', '/')
      .replaceAll('&amp;', '&');
}

String errText(Object e) {
  if (e is TimeoutException) return 'انتهت المهلة';
  if (e is SocketException) return 'لا يوجد إنترنت';
  if (e is DioException) {
    final int s = e.response?.statusCode ?? 0;
    if (s == 403) return '403 — شغّل الفيديو ثم نزّل فورًا';
    if (s == 404) return '404 — غير موجود';
    if (s == 429) return '429 — طلبات كثيرة';
    if (e.type == DioExceptionType.cancel) return 'أُلغي';
    return s > 0 ? 'خطأ $s' : 'فشل الاتصال';
  }
  if (e is String) return e;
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
  final SnackBarAction? action = act == null
      ? null
      : SnackBarAction(
          label: act,
          textColor: C.cyan,
          onPressed: onAct ?? () {},
        );
  s.showSnackBar(
    SnackBar(
      duration: Duration(seconds: act != null ? 5 : 3),
      content: Row(
        children: <Widget>[
          Icon(ic, color: col, size: 20),
          const SizedBox(width: 10),
          Expanded(
            child: Text(m, maxLines: 2, overflow: TextOverflow.ellipsis),
          ),
        ],
      ),
      action: action,
    ),
  );
}

Future<void> openExt(String p) async {
  try {
    if (Platform.isWindows) {
      await Process.run('cmd', <String>['/c', 'start', '', p]);
    } else if (Platform.isAndroid || Platform.isIOS) {
      final OpenResult r = await OpenFilex.open(p);
      if (r.type != ResultType.done)
        snack('تعذر الفتح', ic: Icons.error_rounded, col: C.red);
    } else if (Platform.isMacOS) {
      await Process.run('open', <String>[p]);
    } else {
      await Process.run('xdg-open', <String>[p]);
    }
  } catch (_) {
    snack('تعذر الفتح', ic: Icons.error_rounded, col: C.red);
  }
}

void openPlayer(Task t) {
  navKey.currentState?.push(
    MaterialPageRoute<void>(builder: (_) => PlayerPage(task: t)),
  );
}

final ValueNotifier<int> themeMode = ValueNotifier<int>(0);
const List<String> kThemeNames = <String>['تلقائي', 'نهاري', 'ليلي'];

void rebuildAll(Element element) {
  element.markNeedsBuild();
  element.visitChildren(rebuildAll);
}

ThemeData buildTheme() {
  final ThemeData b = C.dark
      ? ThemeData.dark(useMaterial3: true)
      : ThemeData.light(useMaterial3: true);
  final SliderThemeData sl = SliderThemeData(
    trackHeight: 3,
    activeTrackColor: C.cyan,
    inactiveTrackColor: C.line,
    thumbColor: C.cyan,
    overlayColor: op(C.cyan, .16),
    thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 7),
    trackShape: const RoundedRectSliderTrackShape(),
  );
  return b.copyWith(
    scaffoldBackgroundColor: C.bg,
    colorScheme: b.colorScheme.copyWith(
      primary: C.cyan,
      secondary: C.blue,
      surface: C.surface,
      error: C.red,
      onSurface: C.text,
    ),
    textTheme: GoogleFonts.cairoTextTheme(b.textTheme)
        .apply(bodyColor: C.text, displayColor: C.text),
    sliderTheme: sl,
    snackBarTheme: SnackBarThemeData(
      backgroundColor: C.card,
      behavior: SnackBarBehavior.floating,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(color: C.line),
      ),
      contentTextStyle: GoogleFonts.cairo(
        color: C.text,
        fontSize: 13,
        fontWeight: FontWeight.w700,
      ),
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: C.card,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
    ),
    progressIndicatorTheme: ProgressIndicatorThemeData(color: C.cyan),
  );
}

class AppScroll extends MaterialScrollBehavior {
  const AppScroll();
  @override
  Widget buildScrollbar(
    BuildContext context,
    Widget child,
    ScrollableDetails details,
  ) {
    return RawScrollbar(
      controller: details.controller,
      thickness: 5,
      radius: const Radius.circular(9),
      thumbColor: op(C.cyan, .5),
      interactive: true,
      child: child,
    );
  }
}

/// شريط التنزيل أعلى كل الشاشات
class DownloadStrip extends StatelessWidget {
  final Widget child;
  const DownloadStrip({super.key, required this.child});

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: store,
      child: child,
      builder: (BuildContext context, Widget? page) {
        final List<Task> run = store.active
            .where((Task t) => t.running)
            .toList();
        final MediaQueryData mq = MediaQuery.of(context);
        final bool show =
            run.isNotEmpty && mq.orientation == Orientation.portrait;
        final bool known = run.any((Task t) => t.total > 0);
        final int percent = store.pctAll;
        return Column(
          children: <Widget>[
            if (show)
              Material(
                color: C.card,
                child: InkWell(
                  onTap: () => tabIdx.value = 1,
                  child: Padding(
                    padding: EdgeInsets.fromLTRB(14, mq.padding.top + 4, 14, 6),
                    child: Column(
                      children: <Widget>[
                        Row(
                          children: <Widget>[
                            Expanded(
                              child: Text(
                                run.length == 1
                                    ? run.first.title
                                    : 'جارٍ تنزيل ${run.length} ملفات',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(fontSize: 11),
                              ),
                            ),
                            Text(
                              known ? '$percent%' : '…',
                              style: TextStyle(
                                color: C.cyan,
                                fontSize: 12,
                                fontWeight: FontWeight.w900,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 4),
                        bar(known ? percent / 100 : -1, cs: C.turbo, h: 5),
                      ],
                    ),
                  ),
                ),
              )
            else
              const SizedBox.shrink(),
            Expanded(
              child: MediaQuery.removePadding(
                context: context,
                removeTop: show,
                child: page!,
              ),
            ),
          ],
        );
      },
    );
  }
}

class TarabApp extends StatefulWidget {
  const TarabApp({super.key});
  @override
  State<TarabApp> createState() => _TarabAppState();
}

class _TarabAppState extends State<TarabApp> with WidgetsBindingObserver {
  bool _resolveDark() =>
      themeMode.value == 2 ||
      (themeMode.value == 0 &&
          WidgetsBinding.instance.platformDispatcher.platformBrightness ==
              Brightness.dark);

  void _apply() {
    final bool dark = _resolveDark();
    if (dark == C.dark) return;
    setState(() => C.dark = dark);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) (context as Element).visitChildren(rebuildAll);
    });
  }

  @override
  void initState() {
    super.initState();
    C.dark = _resolveDark();
    themeMode.addListener(_apply);
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangePlatformBrightness() => _apply();

  @override
  void dispose() {
    themeMode.removeListener(_apply);
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'KM2 MUSIC',
      debugShowCheckedModeBanner: false,
      navigatorKey: navKey,
      scaffoldMessengerKey: msgKey,
      locale: const Locale('ar'),
      supportedLocales: const <Locale>[Locale('ar'), Locale('en')],
      localizationsDelegates: const <LocalizationsDelegate<dynamic>>[
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      theme: buildTheme(),
      themeAnimationDuration: Duration.zero,
      scrollBehavior: const AppScroll(),
      builder: (BuildContext context, Widget? child) =>
          AnnotatedRegion<SystemUiOverlayStyle>(
            value: C.dark
                ? SystemUiOverlayStyle.light
                : SystemUiOverlayStyle.dark,
            child: DownloadStrip(child: child!),
          ),
      home: const Splash(),
    );
  }
}

// ══════════════════ الشعار ══════════════════

class WaveLogo extends StatelessWidget {
  final double size;
  const WaveLogo({super.key, this.size = 92});

  @override
  Widget build(BuildContext context) {
    return Image.asset(
      C.dark ? 'assets/logo_dark.png' : 'assets/logo_light.png',
      width: size * 1.7,
      height: size * 1.7,
      filterQuality: FilterQuality.medium,
      errorBuilder: (_, __, ___) =>
          Icon(Icons.headphones_rounded, size: size, color: C.cyan),
    );
  }
}

class Splash extends StatefulWidget {
  const Splash({super.key});
  @override
  State<Splash> createState() => _SplashState();
}

class _SplashState extends State<Splash> with TickerProviderStateMixin {
  late final AnimationController intro = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1100),
  )..forward();
  late final AnimationController wave = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 900),
  )..repeat();
  Timer? next;

  @override
  void initState() {
    super.initState();
    next = Timer(const Duration(milliseconds: 2200), () {
      if (!mounted) return;
      Navigator.of(context).pushReplacement(
        PageRouteBuilder<void>(
          transitionDuration: const Duration(milliseconds: 500),
          pageBuilder: (_, __, ___) => const Root(),
          transitionsBuilder: (_, Animation<double> a, __, Widget child) =>
              FadeTransition(opacity: a, child: child),
        ),
      );
    });
  }

  @override
  void dispose() {
    next?.cancel();
    intro.dispose();
    wave.dispose();
    super.dispose();
  }

  Widget glow(Color color, Alignment at) {
    return Align(
      alignment: at,
      child: Container(
        width: 320,
        height: 320,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          gradient: RadialGradient(
            colors: <Color>[op(color, C.dark ? .28 : .18), op(color, 0)],
          ),
        ),
      ),
    );
  }

  Widget equalizer() {
    const List<Color> colors = <Color>[
      Color(0xFFD12BFF),
      Color(0xFF8B5CF6),
      Color(0xFF2E7BFF),
      Color(0xFF29C5FF),
    ];
    return AnimatedBuilder(
      animation: wave,
      builder: (_, __) => SizedBox(
        height: 34,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.end,
          children: <Widget>[
            for (int i = 0; i < 11; i++)
              Container(
                width: 5,
                height:
                    8 + 24 * math.sin(wave.value * math.pi * 2 + i * .75).abs(),
                margin: const EdgeInsets.symmetric(horizontal: 2.5),
                decoration: BoxDecoration(
                  color: colors[i % colors.length],
                  borderRadius: BorderRadius.circular(4),
                ),
              ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final Animation<double> fade = CurvedAnimation(
      parent: intro,
      curve: const Interval(0, .6, curve: Curves.easeOut),
    );
    final Animation<double> pop = Tween<double>(
      begin: .6,
      end: 1,
    ).animate(CurvedAnimation(parent: intro, curve: Curves.easeOutBack));
    return Scaffold(
      backgroundColor: C.dark ? Colors.black : Colors.white,
      body: Stack(
        children: <Widget>[
          glow(const Color(0xFFD12BFF), const Alignment(-1.4, -.8)),
          glow(const Color(0xFF1E8BFF), const Alignment(1.4, .8)),
          Center(
            child: FadeTransition(
              opacity: fade,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  ScaleTransition(scale: pop, child: const WaveLogo(size: 160)),
                  const SizedBox(height: 22),
                  Text(
                    'حمّل • استمع • شاهد',
                    style: TextStyle(
                      color: C.dim,
                      fontSize: 15,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  const SizedBox(height: 26),
                  equalizer(),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

// ══════════════════ النماذج ══════════════════

enum TS { queued, run, pause, done, fail }

class Conn {
  int index, start, end, done;
  Conn(this.index, this.start, this.end, this.done);
  int get len => end < 0 ? 0 : end - start + 1;
  bool get complete => end >= 0 && done >= len;
  Map<String, dynamic> toJson() => <String, dynamic>{
    'i': index,
    's': start,
    'e': end,
    'd': done,
  };
  static Conn fromJson(Map<String, dynamic> j) => Conn(
    (j['i'] ?? 0) as int,
    (j['s'] ?? 0) as int,
    (j['e'] ?? -1) as int,
    (j['d'] ?? 0) as int,
  );
}

class StreamOpt {
  final String url, label, kind, mime, container;
  final int bytes, height, itag, kbps;
  const StreamOpt({
    required this.url,
    required this.label,
    required this.kind,
    required this.mime,
    required this.container,
    this.bytes = 0,
    this.height = 0,
    this.itag = 0,
    this.kbps = 0,
  });
  bool get isVideo => kind == 'video';
  bool get isAudio => kind == 'audio';
  bool get isReady => kind == 'ready';
  StreamOpt copy({int? bytes, String? container}) {
    return StreamOpt(
      url: url,
      label: label,
      kind: kind,
      mime: mime,
      container: container ?? this.container,
      bytes: bytes ?? this.bytes,
      height: height,
      itag: itag,
      kbps: kbps,
    );
  }
}

class Capture {
  final String title, page, thumb;
  final Duration? duration;
  final List<StreamOpt> opts;
  const Capture(this.title, this.page, this.thumb, this.duration, this.opts);

  List<StreamOpt> get ready {
    final List<StreamOpt> l = opts.where((StreamOpt o) => o.isReady).toList();
    l.sort((StreamOpt a, StreamOpt b) => a.height.compareTo(b.height));
    return l;
  }

  List<StreamOpt> get videos {
    final List<StreamOpt> l = opts.where((StreamOpt o) => o.isVideo).toList();
    l.sort((StreamOpt a, StreamOpt b) {
      final int pa = a.container == 'mp4' ? 0 : 1;
      final int pb = b.container == 'mp4' ? 0 : 1;
      if (pa != pb) return pa.compareTo(pb);
      return b.height.compareTo(a.height);
    });
    return l;
  }

  List<StreamOpt> get audios {
    final List<StreamOpt> a = opts.where((StreamOpt o) => o.isAudio).toList();
    a.sort((StreamOpt x, StreamOpt y) {
      final int px = x.container == 'm4a' ? 0 : 1;
      final int py = y.container == 'm4a' ? 0 : 1;
      if (px != py) return px.compareTo(py);
      return y.kbps.compareTo(x.kbps);
    });
    return a;
  }

  List<StreamOpt> get files {
    final List<StreamOpt> direct = opts
        .where((StreamOpt o) => o.kind == 'file')
        .toList();
    direct.sort((StreamOpt a, StreamOpt b) => b.bytes.compareTo(a.bytes));
    return direct;
  }

  StreamOpt? get bestAudio {
    final List<StreamOpt> a = audios;
    return a.isEmpty ? null : a.first;
  }

  StreamOpt? get smallAudio {
    final List<StreamOpt> a = audios;
    if (a.isEmpty) return null;
    final List<StreamOpt> s = List<StreamOpt>.of(a);
    s.sort((StreamOpt x, StreamOpt y) {
      final int bx = x.bytes <= 0 ? 1 << 60 : x.bytes;
      final int by = y.bytes <= 0 ? 1 << 60 : y.bytes;
      return bx.compareTo(by);
    });
    return s.first;
  }
}

class Probe {
  final int bytes;
  final String mime, container;
  final bool ranges;
  const Probe(this.bytes, this.mime, this.container, this.ranges);
}

class Task {
  String id, title, url, path, quality, ext, folder;
  String? audioUrl, thumb, referer, error, mime;
  final List<Conn> conns = <Conn>[];
  final List<Conn> aConns = <Conn>[];
  int vTotal, aTotal, durSec, segCount, segIndex;
  bool merge, audio, hls, silent;
  TS state;
  DateTime created;
  DateTime? finished;
  double speed = 0;
  double ratio = 0;
  CancelToken? token;
  bool stopReq = false, removed = false, merging = false, assembling = false;
  int lastTick = 0;

  Task({
    required this.id,
    required this.title,
    required this.url,
    required this.path,
    required this.quality,
    required this.ext,
    this.folder = '',
    this.audioUrl,
    this.thumb,
    this.referer,
    this.mime,
    this.vTotal = -1,
    this.aTotal = -1,
    this.durSec = 0,
    this.segCount = 0,
    this.segIndex = 0,
    this.merge = false,
    this.audio = false,
    this.hls = false,
    this.silent = false,
    this.state = TS.queued,
    this.error,
    DateTime? created,
    this.finished,
  }) : created = created ?? DateTime.now();

  bool get running => state == TS.run;
  bool get isDone => state == TS.done;

  int get total {
    if (!merge) return vTotal;
    return (vTotal > 0 && aTotal > 0) ? vTotal + aTotal : -1;
  }

  int get got {
    int s = 0;
    for (final Conn c in conns) {
      s += c.done;
    }
    for (final Conn c in aConns) {
      s += c.done;
    }
    return s;
  }

  double get frac {
    if (merging || assembling) return -1;
    if (hls) return segCount > 0 ? segIndex / segCount : -1;
    final int tt = total;
    if (tt > 0) return got / tt;
    return ratio > 0 ? ratio : -1;
  }

  int get pct {
    if (merging || assembling) return 99;
    final int tt = total;
    if (tt > 0) return ((got / tt) * 100).clamp(0, 100).round();
    return (ratio * 100).clamp(0, 100).round();
  }

  int get left => total > 0 ? total - got : 0;

  int get liveConns {
    int n = 0;
    for (final Conn c in conns) {
      if (!c.complete) n++;
    }
    for (final Conn c in aConns) {
      if (!c.complete) n++;
    }
    return n;
  }

  String get stage {
    if (assembling) return 'تجميع الأجزاء';
    if (merging) return 'دمج الصورة والصوت';
    if (hls) return 'مقاطع HLS';
    if (merge) return 'فيديو + صوت معًا';
    return '';
  }

  Map<String, dynamic> toJson() {
    return <String, dynamic>{
      'id': id,
      'title': title,
      'url': url,
      'path': path,
      'quality': quality,
      'ext': ext,
      'folder': folder,
      'audioUrl': audioUrl,
      'thumb': thumb,
      'referer': referer,
      'mime': mime,
      'vTotal': vTotal,
      'aTotal': aTotal,
      'durSec': durSec,
      'segCount': segCount,
      'segIndex': segIndex,
      'merge': merge,
      'audio': audio,
      'hls': hls,
      'silent': silent,
      'conns': conns.map((Conn c) => c.toJson()).toList(),
      'aConns': aConns.map((Conn c) => c.toJson()).toList(),
      'state': state.index,
      'created': created.toIso8601String(),
      'finished': finished?.toIso8601String(),
    };
  }

  static Task fromJson(Map<String, dynamic> j) {
    final Task t = Task(
      id: j['id'] as String,
      title: j['title'] as String,
      url: j['url'] as String,
      path: j['path'] as String,
      quality: j['quality'] as String,
      ext: j['ext'] as String,
      folder: (j['folder'] ?? '') as String,
      audioUrl: j['audioUrl'] as String?,
      thumb: j['thumb'] as String?,
      referer: j['referer'] as String?,
      mime: j['mime'] as String?,
      vTotal: (j['vTotal'] ?? -1) as int,
      aTotal: (j['aTotal'] ?? -1) as int,
      durSec: (j['durSec'] ?? 0) as int,
      segCount: (j['segCount'] ?? 0) as int,
      segIndex: (j['segIndex'] ?? 0) as int,
      merge: (j['merge'] ?? false) as bool,
      audio: (j['audio'] ?? false) as bool,
      hls: (j['hls'] ?? false) as bool,
      silent: (j['silent'] ?? false) as bool,
      state: TS.values[(j['state'] ?? 3) as int],
      created:
          DateTime.tryParse((j['created'] ?? '') as String) ?? DateTime.now(),
      finished: DateTime.tryParse((j['finished'] ?? '') as String),
    );
    for (final dynamic e in (j['conns'] as List? ?? <dynamic>[])) {
      t.conns.add(Conn.fromJson(Map<String, dynamic>.from(e as Map)));
    }
    for (final dynamic e in (j['aConns'] as List? ?? <dynamic>[])) {
      t.aConns.add(Conn.fromJson(Map<String, dynamic>.from(e as Map)));
    }
    return t;
  }
}

class Playlist {
  String id, name;
  final List<String> ids = <String>[];
  Playlist(this.id, this.name);
  Map<String, dynamic> toJson() => <String, dynamic>{
    'id': id,
    'name': name,
    'ids': ids,
  };
  static Playlist fromJson(Map<String, dynamic> j) {
    final Playlist p = Playlist(j['id'] as String, j['name'] as String);
    for (final dynamic e in (j['ids'] as List? ?? <dynamic>[])) {
      p.ids.add(e as String);
    }
    return p;
  }
}

class Source {
  final String name, url, note;
  final IconData icon;
  final List<Color> cs;
  const Source(this.name, this.url, this.note, this.icon, this.cs);
}

const List<Source> kSources = <Source>[
  Source(
    'جوجل',
    'https://www.google.com',
    'ابحث في أي موقع',
    Icons.search_rounded,
    <Color>[Color(0xFF4285F4), Color(0xFF34A853)],
  ),
  Source(
    'يوتيوب',
    'https://m.youtube.com',
    'مقاطع Shorts',
    Icons.play_circle_fill_rounded,
    <Color>[Color(0xFFFF0033), Color(0xFF9E0019)],
  ),
  Source(
    'انستجرام',
    'https://www.instagram.com/reels/',
    'ريلز Instagram',
    Icons.camera_alt_rounded,
    <Color>[Color(0xFFF58529), Color(0xFFDD2A7B)],
  ),
  Source(
    'تيك توك',
    'https://www.tiktok.com/foryou',
    'مقاطع For You',
    Icons.music_note_rounded,
    <Color>[Color(0xFF25F4EE), Color(0xFFFE2C55)],
  ),
];

const List<List<String>> kPromos = <List<String>>[
  <String>['تحميل سريع', 'الصق الرابط واختر الجودة', 'التنزيلات'],
  <String>[
    'يعمل في الخلفية',
    'تابع التنزيل والاستماع خارج التطبيق',
    'التنزيلات',
  ],
  <String>['مشغّل مصغّر', 'تصفّح التطبيق والفيديو يعمل', 'التنزيلات'],
];

// ══════════════════ المتجر ══════════════════

class Store extends ChangeNotifier with WidgetsBindingObserver {
  Dio? _d;
  Dio get dio {
    return _d ??= Dio(
      BaseOptions(
        connectTimeout: const Duration(seconds: 25),
        receiveTimeout: const Duration(seconds: 90),
        followRedirects: true,
        maxRedirects: 8,
        headers: <String, String>{'User-Agent': uaMobile},
      ),
    );
  }

  final List<Task> tasks = <Task>[];
  final List<Playlist> lists = <Playlist>[];
  final List<String> folders = <String>[];
  final List<String> logs = <String>[];
  final Set<String> selected = <String>{};
  String dir = '', meta = '';
  bool selectMode = false;
  WebViewController? web;
  Capture? cap;
  Timer? _tick;
  Timer? _saveT;
  bool _wl = false;
  bool _appResumed = true;
  bool _androidDownloadServiceActive = false;
  Future<void> _androidServiceSync = Future<void>.value();
  final Map<String, Set<bd.Transfer>> _iosTransfers =
      <String, Set<bd.Transfer>>{};

  int connections = 6;
  int chunkKB = 1024;
  int hlsConc = 6;
  int limitKBs = 0;
  int retries = 5;
  int concurrent = 2;
  bool parallelMerge = true;
  bool wakeLock = true;
  bool autoStart = true;

  int _bucketBytes = 0;
  int _bucketAt = 0;

  List<Task> get active =>
      tasks.where((Task t) => !t.isDone && t.folder != '__trash').toList();
  List<Task> get files =>
      tasks.where((Task t) => t.isDone && t.folder != '__trash').toList();
  List<Task> get trash =>
      tasks.where((Task t) => t.folder == '__trash').toList();

  double get speedSum {
    double s = 0;
    for (final Task t in tasks) {
      if (t.running && !t.merging) s += t.speed;
    }
    return s;
  }

  int get badge =>
      tasks.where((Task t) => t.running || t.state == TS.queued).length;

  int get pctAll {
    int g = 0;
    int tt = 0;
    for (final Task t in active) {
      if (t.total > 0) {
        g += t.got;
        tt += t.total;
      }
    }
    return tt > 0 ? ((g / tt) * 100).clamp(0, 100).round() : 0;
  }

  int get liveConns {
    int n = 0;
    for (final Task t in active) {
      if (t.running) n += t.liveConns;
    }
    return n;
  }

  void log(String m) {
    logs.insert(0, '${fClock(DateTime.now())} $m');
    if (logs.length > 60) logs.removeLast();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _tick?.cancel();
    _saveT?.cancel();
    _d?.close();
    super.dispose();
  }

  Future<void> init() async {
    WidgetsBinding.instance.addObserver(this);
    final Directory s = await getApplicationSupportDirectory();
    meta = '${s.path}/tarab.json';
    final Directory base = Platform.isAndroid
        ? ((await getExternalStorageDirectory()) ??
              await getApplicationDocumentsDirectory())
        : await getApplicationDocumentsDirectory();
    final Directory d = Directory('${base.path}/Tarab');
    await d.create(recursive: true);
    dir = d.path;
    try {
      final File f = File(meta);
      if (await f.exists()) {
        final Map<String, dynamic> j =
            jsonDecode(await f.readAsString()) as Map<String, dynamic>;
        connections = ((j['connections'] ?? 6) as int).clamp(1, 8);
        chunkKB = ((j['chunkKB'] ?? 1024) as int).clamp(256, 8192);
        hlsConc = ((j['hlsConc'] ?? 6) as int).clamp(1, 12);
        limitKBs = ((j['limitKBs'] ?? 0) as int).clamp(0, 20480);
        retries = ((j['retries'] ?? 5) as int).clamp(0, 8);
        concurrent = ((j['concurrent'] ?? 2) as int).clamp(1, 3);
        parallelMerge = (j['parallelMerge'] ?? true) as bool;
        wakeLock = (j['wakeLock'] ?? true) as bool;
        autoStart = (j['autoStart'] ?? true) as bool;
        laqtaQuota.value = (j['quota'] ?? '') as String;
        themeMode.value = ((j['themeMode'] ?? 0) as int).clamp(0, 2);
        for (final dynamic e in (j['folders'] as List? ?? <dynamic>[])) {
          folders.add(e as String);
        }
        for (final dynamic e in (j['lists'] as List? ?? <dynamic>[])) {
          lists.add(Playlist.fromJson(Map<String, dynamic>.from(e as Map)));
        }
        for (final dynamic raw in (j['tasks'] as List? ?? <dynamic>[])) {
          final Task t = Task.fromJson(Map<String, dynamic>.from(raw as Map));
          // مسار التطبيق يتغير على iOS بعد إعادة التثبيت
          final int cut = t.path.indexOf('/Tarab/');
          if (cut >= 0) t.path = '$dir/${t.path.substring(cut + 7)}';
          if (t.isDone || t.folder == '__trash') {
            if (await File(t.path).exists()) tasks.add(t);
          } else {
            for (final Conn c in t.conns) {
              final File p = File('${t.path}.p${c.index}');
              final int maxLen = c.len > 0 ? c.len : 1 << 60;
              c.done = await p.exists()
                  ? math.min(await p.length(), maxLen)
                  : 0;
            }
            for (final Conn c in t.aConns) {
              final File p = File('${t.path}.a${c.index}');
              final int maxLen = c.len > 0 ? c.len : 1 << 60;
              c.done = await p.exists()
                  ? math.min(await p.length(), maxLen)
                  : 0;
            }
            t.state = TS.pause;
            tasks.add(t);
          }
        }
      }
    } catch (e) {
      log('load: $e');
    }
    await recoverFiles();
    _tick = Timer.periodic(const Duration(milliseconds: 500), (_) {
      bool any = false;
      for (final Task t in tasks) {
        if (t.running && !t.merging && !t.assembling) {
          any = true;
          final int g = t.hls ? t.segIndex : t.got;
          t.speed = (g - t.lastTick) / 0.5;
          t.lastTick = g;
        } else {
          t.speed = 0;
        }
      }
      if (any) notifyListeners();
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _appResumed = state == AppLifecycleState.resumed;
    final bool anyRunning = tasks.any((Task task) => task.running);
    unawaited(_wake(wakeLock && _appResumed && anyRunning));
  }

  /// يعيد إلى المكتبة أي ملف موجود في المجلد وغير مسجل
  Future<void> recoverFiles() async {
    try {
      final Set<String> known = tasks.map((Task t) => t.path).toSet();
      bool added = false;
      await for (final FileSystemEntity f in Directory(dir).list()) {
        if (f is! File || known.contains(f.path)) continue;
        final String name = f.path.split('/').last;
        final int dot = name.lastIndexOf('.');
        if (dot <= 0) continue;
        final String ext = name.substring(dot + 1).toLowerCase();
        const List<String> media = <String>[
          'mp4',
          'm4a',
          'mp3',
          'webm',
          'mkv',
          'ts',
          'ogg',
        ];
        if (!media.contains(ext)) continue;
        final FileStat info = await f.stat();
        if (info.size < 2048) continue;
        tasks.add(
          Task(
            id: nid(),
            title: name.substring(0, dot),
            url: '',
            path: f.path,
            quality: ext.toUpperCase(),
            ext: ext,
            audio: ext == 'm4a' || ext == 'mp3' || ext == 'ogg',
            vTotal: info.size,
            state: TS.done,
            created: info.modified,
            finished: info.modified,
          ),
        );
        added = true;
      }
      if (added) save();
    } catch (e) {
      log('recover: $e');
    }
  }

  Future<void> extractAudio(Task t) async {
    snack('جارٍ استخراج الصوت…', ic: Icons.graphic_eq_rounded, col: C.cyan);
    try {
      final String base = '${safeName(t.title)} [صوت]';
      final String out = await uniq(dir, base, 'm4a');
      await extractM4a(t.path, out);
      tasks.insert(
        0,
        Task(
          id: nid(),
          title: base,
          url: '',
          path: out,
          quality: 'صوت',
          ext: 'm4a',
          audio: true,
          vTotal: await File(out).length(),
          durSec: t.durSec,
          thumb: t.thumb,
          state: TS.done,
          finished: DateTime.now(),
        ),
      );
      save();
      notifyListeners();
      snack('تم استخراج الصوت إلى المكتبة');
    } catch (e) {
      log('extract: $e');
      snack(errText(e), ic: Icons.error_rounded, col: C.red);
    }
  }

  /// يحفظ الصورة المصغّرة لأن روابطها تنتهي صلاحيتها
  Future<void> cacheThumb(Task t) async {
    final String url = t.thumb ?? '';
    if (!url.startsWith('http')) return;
    try {
      await dio.download(url, '$dir/thumbs/${t.id}.jpg');
      t.thumb = 'local:${t.id}.jpg';
      save();
      notifyListeners();
    } catch (e) {
      log('thumb: $e');
    }
  }

  void save() {
    _saveT?.cancel();
    _saveT = Timer(const Duration(milliseconds: 600), () async {
      try {
        final Map<String, dynamic> data = <String, dynamic>{
          'connections': connections,
          'chunkKB': chunkKB,
          'hlsConc': hlsConc,
          'limitKBs': limitKBs,
          'retries': retries,
          'concurrent': concurrent,
          'parallelMerge': parallelMerge,
          'wakeLock': wakeLock,
          'autoStart': autoStart,
          'folders': folders,
          'themeMode': themeMode.value,
          'quota': laqtaQuota.value,
          'lists': lists.map((Playlist p) => p.toJson()).toList(),
          'tasks': tasks.map((Task t) => t.toJson()).toList(),
        };
        await File(meta).writeAsString(jsonEncode(data));
      } catch (_) {}
    });
  }

  void tune({
    int? conn,
    int? chunk,
    int? hls,
    int? limit,
    int? retry,
    int? conc,
    bool? pMerge,
    bool? wake,
    bool? auto,
  }) {
    if (conn != null) connections = conn.clamp(1, 8);
    if (chunk != null) chunkKB = chunk.clamp(256, 8192);
    if (hls != null) hlsConc = hls.clamp(1, 12);
    if (limit != null) limitKBs = limit.clamp(0, 20480);
    if (retry != null) retries = retry.clamp(0, 8);
    if (conc != null) concurrent = conc.clamp(1, 3);
    if (pMerge != null) parallelMerge = pMerge;
    if (wake != null) wakeLock = wake;
    if (auto != null) autoStart = auto;
    save();
    pump();
    notifyListeners();
  }

  void addFolder(String name) {
    final String n = safeName(name);
    if (n.isEmpty || folders.contains(n)) return;
    folders.add(n);
    save();
    notifyListeners();
  }

  void move(Task t, String f) {
    t.folder = f;
    save();
    notifyListeners();
  }

  void toTrash(Task t) {
    t.folder = '__trash';
    save();
    notifyListeners();
    snack(
      'نُقل إلى المحذوفة',
      ic: Icons.delete_outline_rounded,
      col: C.amber,
      act: 'تراجع',
      onAct: () {
        t.folder = '';
        save();
        notifyListeners();
      },
    );
  }

  void restore(Task t) {
    t.folder = '';
    save();
    notifyListeners();
  }

  Future<void> purge(Task t) async {
    tasks.remove(t);
    final File f = File(t.path);
    if (await f.exists()) await f.delete().catchError((_) => f);
    save();
    notifyListeners();
  }

  Future<bool> rename(Task t, String name) async {
    final String n = safeName(name);
    if (n.isEmpty) return false;
    final String np = await uniq(dir, n, t.ext);
    final File o = File(t.path);
    if (await o.exists()) await o.rename(np);
    t.path = np;
    t.title = n;
    save();
    notifyListeners();
    return true;
  }

  void fixPath(Task t, String p, String ext) {
    t.path = p;
    t.ext = ext;
    t.audio = ext == 'm4a' || ext == 'mp3' || ext == 'ogg';
    save();
    notifyListeners();
  }

  Playlist newList(String name) {
    final Playlist p = Playlist(
      '${DateTime.now().microsecondsSinceEpoch}',
      safeName(name),
    );
    lists.insert(0, p);
    save();
    notifyListeners();
    return p;
  }

  void addToList(Playlist p, Task t) {
    if (!p.ids.contains(t.id)) p.ids.add(t.id);
    save();
    notifyListeners();
    snack(
      'أُضيف إلى ${p.name}',
      ic: Icons.playlist_add_check_rounded,
      col: C.green,
    );
  }

  void removeFromList(Playlist p, Task t) {
    p.ids.remove(t.id);
    save();
    notifyListeners();
  }

  void deleteList(Playlist p) {
    lists.remove(p);
    save();
    notifyListeners();
  }

  List<Task> listOf(Playlist p) {
    final List<Task> out = <Task>[];
    for (final String id in p.ids) {
      for (final Task t in tasks) {
        if (t.id == id && t.isDone) out.add(t);
      }
    }
    return out;
  }

  void toggleSelect(String id) {
    if (selected.contains(id)) {
      selected.remove(id);
    } else {
      selected.add(id);
    }
    notifyListeners();
  }

  void setSelectMode(bool v) {
    selectMode = v;
    if (!v) selected.clear();
    notifyListeners();
  }

  void selectAll() {
    for (final Task t in files) {
      selected.add(t.id);
    }
    notifyListeners();
  }

  void bulkTrash() {
    final List<Task> picked = files
        .where((Task t) => selected.contains(t.id))
        .toList();
    for (final Task t in picked) {
      t.folder = '__trash';
    }
    selected.clear();
    selectMode = false;
    save();
    notifyListeners();
    snack('نُقلت إلى المحذوفة', ic: Icons.delete_outline_rounded, col: C.amber);
  }

  Map<String, String> rawHdr(String? ref, {String? range}) {
    final Map<String, String> h = <String, String>{
      'User-Agent': uaMobile,
      'Accept': '*/*',
      'Accept-Language': 'en-US,en;q=0.9',
    };
    if (ref != null && ref.isNotEmpty) {
      h['Referer'] = ref;
      final Uri? u = Uri.tryParse(ref);
      if (u != null && u.hasScheme) h['Origin'] = u.origin;
    }
    if (range != null) h['Range'] = range;
    return h;
  }

  Map<String, String> hdr(Task t, {String? range}) =>
      rawHdr(t.referer, range: range);

  String stripRange(String u) {
    final Uri? uri = Uri.tryParse(u);
    if (uri == null) return u;
    final Map<String, String> q = Map<String, String>.from(uri.queryParameters);
    q.remove('range');
    q.remove('rbuf');
    q.remove('alr');
    return uri.replace(queryParameters: q).toString();
  }

  void setCap(Capture? c) {
    cap = c;
    notifyListeners();
  }

  Future<Probe> probe(String url, String? ref) async {
    final Response<ResponseBody> r = await dio.get<ResponseBody>(
      url,
      options: Options(
        responseType: ResponseType.stream,
        headers: rawHdr(ref, range: 'bytes=0-0'),
        receiveTimeout: const Duration(seconds: 25),
        validateStatus: (int? s) => s != null && s < 500,
      ),
    );
    int bytes = -1;
    bool ranges = false;
    if (r.statusCode == 206) {
      ranges = true;
      final String cr = r.headers.value('content-range') ?? '';
      final int? tot = int.tryParse(cr.split('/').last);
      if (tot != null && tot > 0) bytes = tot;
    } else {
      final int cl =
          int.tryParse(r.headers.value('content-length') ?? '') ?? -1;
      if (cl > 0) bytes = cl;
    }
    final String mime = (r.headers.value('content-type') ?? '')
        .split(';')
        .first
        .trim();
    await r.data?.stream.drain<void>();
    final int code = r.statusCode ?? 0;
    if (code >= 400) throw 'خطأ $code';
    return Probe(bytes, mime, containerFromMime(mime), ranges);
  }

  Capture parseCapture(Map<String, dynamic> j, String page) {
    final String rawTitle = ((j['title'] as String?) ?? '').trim();
    final String title = rawTitle.isEmpty ? 'وسائط' : rawTitle;
    final String thumb = (j['thumb'] as String?) ?? '';
    final int ds = (j['dur'] as num?)?.toInt() ?? 0;
    final Map<String, StreamOpt> map = <String, StreamOpt>{};

    void add(
      String raw, {
      String mime = '',
      int len = 0,
      int h = 0,
      int itag = 0,
      String q = '',
    }) {
      if (!raw.startsWith('http')) return;
      final String clean = stripRange(unesc(raw));
      final Uri? u = Uri.tryParse(clean);
      if (u == null) return;
      final Map<String, String> qp = u.queryParameters;
      final int it = itag != 0 ? itag : (int.tryParse(qp['itag'] ?? '') ?? 0);
      final int cl = len > 0 ? len : (int.tryParse(qp['clen'] ?? '') ?? 0);
      String mm = mime;
      if (mm.isEmpty && qp['mime'] != null)
        mm = Uri.decodeComponent(qp['mime']!);
      final ItagInfo? info = kItags[it];
      String kind;
      String cont;
      int hh = h;
      int kb = 0;
      if (info != null) {
        kind = info.kind;
        cont = info.container;
        if (hh == 0) hh = info.height;
        kb = info.kbps;
      } else {
        final String lower = clean.toLowerCase();
        if (mm.isEmpty) {
          if (lower.contains('.m4a')) {
            mm = 'audio/mp4';
          } else if (lower.contains('.webm')) {
            mm = 'video/webm';
          } else if (lower.contains('.mp3')) {
            mm = 'audio/mpeg';
          } else {
            mm = 'video/mp4';
          }
        }
        kind = mm.startsWith('audio') ? 'audio' : 'file';
        cont = containerFromMime(mm);
        if (cont.isEmpty) cont = kind == 'audio' ? 'm4a' : 'mp4';
        if (hh == 0) {
          final String ql = q.isNotEmpty ? q : (qp['quality'] ?? '');
          final RegExpMatch? m = RegExp(r'(\d{3,4})').firstMatch(ql);
          if (m != null) hh = int.tryParse(m.group(1) ?? '') ?? 0;
        }
      }
      if (mm.isEmpty)
        mm = cont == 'webm'
            ? 'video/webm'
            : (cont == 'm4a' ? 'audio/mp4' : 'video/mp4');
      String label;
      if (kind == 'audio') {
        label = kb > 0
            ? 'صوت ${kb}kbps · ${cont.toUpperCase()}'
            : 'صوت · ${cont.toUpperCase()}';
      } else if (hh > 0) {
        label = '${hh}p';
      } else {
        label = 'فيديو';
      }
      final String key = '$kind-$it-$hh-$cont';
      final StreamOpt o = StreamOpt(
        url: clean,
        label: label,
        kind: kind,
        mime: mm,
        container: cont,
        bytes: cl,
        height: hh,
        itag: it,
        kbps: kb,
      );
      final StreamOpt? old = map[key];
      if (old == null || o.bytes > old.bytes) map[key] = o;
    }

    for (final dynamic r in (j['res'] as List? ?? <dynamic>[])) {
      if (r is String) add(r);
    }
    for (final dynamic r in (j['player'] as List? ?? <dynamic>[])) {
      if (r is Map) {
        final String? u = r['url'] as String?;
        if (u != null) {
          add(
            u,
            mime: (r['mime'] as String?) ?? '',
            len: (r['len'] as num?)?.toInt() ?? 0,
            h: (r['h'] as num?)?.toInt() ?? 0,
            itag: (r['itag'] as num?)?.toInt() ?? 0,
            q: (r['q'] as String?) ?? '',
          );
        }
      }
    }
    for (final dynamic r in (j['page'] as List? ?? <dynamic>[])) {
      if (r is String) add(r);
    }

    final List<StreamOpt> list = map.values.toList();
    list.sort((StreamOpt a, StreamOpt b) {
      int rank(StreamOpt o) {
        if (o.isReady) return 0;
        if (o.isVideo) return 1;
        if (o.kind == 'file') return 2;
        return 3;
      }

      final int c = rank(a).compareTo(rank(b));
      return c != 0 ? c : b.height.compareTo(a.height);
    });
    return Capture(
      title,
      page,
      thumb,
      ds > 0 ? Duration(seconds: ds) : null,
      list,
    );
  }

  String nid() =>
      '${DateTime.now().microsecondsSinceEpoch}${math.Random().nextInt(999)}';

  Future<void> start(
    StreamOpt o,
    Capture c,
    String fileName, {
    StreamOpt? audio,
  }) async {
    final String base = safeName(fileName.isEmpty ? c.title : fileName);
    if (o.url.contains('.m3u8')) {
      await hlsTask(o.url, base, c.page);
      return;
    }
    final int ds = c.duration?.inSeconds ?? 0;
    final String? th = c.thumb.isEmpty ? null : c.thumb;
    Task t;
    if (o.isAudio) {
      final String p = await uniq(dir, base, o.container);
      t = Task(
        id: nid(),
        title: base,
        url: o.url,
        path: p,
        quality: o.label,
        ext: o.container,
        audio: true,
        vTotal: o.bytes,
        referer: c.page,
        thumb: th,
        durSec: ds,
      );
    } else if (o.isVideo &&
        audio != null &&
        o.container == 'mp4' &&
        audio.container == 'm4a') {
      final String p = await uniq(dir, base, 'mp4');
      t = Task(
        id: nid(),
        title: base,
        url: o.url,
        path: p,
        quality: '${o.label} + صوت',
        ext: 'mp4',
        merge: true,
        audioUrl: audio.url,
        vTotal: o.bytes,
        aTotal: audio.bytes,
        referer: c.page,
        thumb: th,
        durSec: ds,
      );
    } else {
      String ext = 'mp4';
      if (o.mime.contains('webm') || o.url.contains('.webm')) ext = 'webm';
      final String p = await uniq(dir, base, ext);
      t = Task(
        id: nid(),
        title: base,
        url: o.url,
        path: p,
        quality: o.label,
        ext: ext,
        vTotal: o.bytes,
        referer: c.page,
        thumb: th,
        durSec: ds,
      );
    }

    tasks.insert(0, t);
    unawaited(cacheThumb(t));
    save();
    if (autoStart) {
      pump();
    } else {
      t.state = TS.pause;
      notifyListeners();
    }
    snack(
      'بدأ التحميل: $base',
      ic: Icons.download_rounded,
      col: C.cyan,
      act: 'التنزيلات',
      onAct: () => tabIdx.value = 1,
    );
  }

  Future<void> direct(String url, String title) async {
    String ext = 'mp4';
    final String l = url.toLowerCase();
    if (l.contains('.webm')) ext = 'webm';
    if (l.contains('.m4a')) ext = 'm4a';
    if (l.contains('.mp3')) ext = 'mp3';
    final String base = safeName(title);
    final String p = await uniq(dir, base, ext);
    tasks.insert(
      0,
      Task(
        id: nid(),
        title: base,
        url: url,
        path: p,
        quality: ext.toUpperCase(),
        ext: ext,
        audio: ext == 'm4a' || ext == 'mp3',
      ),
    );
    save();
    pump();
    notifyListeners();
    snack(
      'بدأ التحميل: $base',
      ic: Icons.download_rounded,
      col: C.cyan,
      act: 'التنزيلات',
      onAct: () => tabIdx.value = 1,
    );
  }

  Future<void> addSavedVideo(File file, String sourceUrl, String title) async {
    if (!await file.exists()) {
      throw StateError('ملف الفيديو المحفوظ غير موجود');
    }
    final int size = await file.length();
    if (size == 0) throw StateError('ملف الفيديو المحفوظ فارغ');
    tasks.insert(
      0,
      Task(
        id: nid(),
        title: title,
        url: sourceUrl,
        path: file.path,
        quality: 'لقطة',
        ext: 'mp4',
        vTotal: size,
        state: TS.done,
        finished: DateTime.now(),
      ),
    );
    save();
    notifyListeners();
  }

  Future<void> hlsTask(String url, String title, String? ref) async {
    final String p = await uniq(dir, safeName(title), 'ts');
    tasks.insert(
      0,
      Task(
        id: nid(),
        title: safeName(title),
        url: url,
        path: p,
        quality: 'HLS',
        ext: 'ts',
        hls: true,
        referer: ref,
      ),
    );
    save();
    pump();
    notifyListeners();
    snack(
      'بدأ تنزيل البث',
      ic: Icons.download_rounded,
      col: C.cyan,
      act: 'التنزيلات',
      onAct: () => tabIdx.value = 1,
    );
  }

  void pump() {
    int running = 0;
    for (final Task t in tasks) {
      if (t.running) running++;
    }
    int slots = concurrent - running;
    for (final Task t in tasks) {
      if (slots <= 0) break;
      if (t.state == TS.queued) {
        slots--;
        t.token = CancelToken();
        t.stopReq = false;
        t.error = null;
        t.merging = false;
        t.assembling = false;
        t.state = TS.run;
        t.lastTick = t.hls ? t.segIndex : t.got;
        unawaited(run(t));
      }
    }
    bool anyRunning = false;
    for (final Task t in tasks) {
      if (t.running) anyRunning = true;
    }
    unawaited(_wake(wakeLock && _appResumed && anyRunning));
    _syncAndroidDownloadService(anyRunning);
    notifyListeners();
  }

  void _syncAndroidDownloadService(bool active) {
    if (!Platform.isAndroid || active == _androidDownloadServiceActive) return;
    _androidServiceSync = _androidServiceSync.then((_) async {
      if (active == _androidDownloadServiceActive) return;
      try {
        await const MethodChannel('download/background_playback')
            .invokeMethod<void>(
              active ? 'downloadStart' : 'downloadStop',
              active ? <String, String>{'title': 'KM2 MUSIC'} : null,
            );
        _androidDownloadServiceActive = active;
      } catch (e) {
        log('background download service: $e');
      }
    });
  }

  Future<void> _wake(bool on) async {
    if (_wl == on) return;
    _wl = on;
    try {
      if (on) {
        await WakelockPlus.enable();
      } else {
        await WakelockPlus.disable();
      }
    } catch (_) {}
  }

  Future<void> _throttle(int n) async {
    if (limitKBs <= 0) return;
    final int bps = limitKBs * 1024;
    final int now = DateTime.now().millisecondsSinceEpoch;
    if (now - _bucketAt >= 1000) {
      _bucketAt = now;
      _bucketBytes = 0;
    }
    _bucketBytes += n;
    if (_bucketBytes > bps) {
      final int wait = 1000 - (now - _bucketAt);
      if (wait > 0) await Future<void>.delayed(Duration(milliseconds: wait));
      _bucketAt = DateTime.now().millisecondsSinceEpoch;
      _bucketBytes = 0;
    }
  }

  Future<void> run(Task t) async {
    try {
      if (t.hls) {
        await runHls(t);
      } else if (t.merge) {
        await runMerge(t);
      } else {
        await grab(t, t.url, t.path, t.conns, false);
      }
      final File f = File(t.path);
      if (!await f.exists()) throw 'الملف الناتج غير موجود';
      final int size = await f.length();
      if (size < 2048) throw 'الملف صغير جدًا (${fSize(size)})';
      final Uint8List hb = await headBytes(f, 16);
      final String real = sniffContainer(hb);
      if (real == 'frag') throw 'بث مجزّأ بلا مقطع تهيئة — اختر جودة أخرى';
      if (real != 'unknown' && real != t.ext) {
        final int dot = t.path.lastIndexOf('.');
        final String base = dot > dir.length
            ? t.path.substring(dir.length + 1, dot)
            : safeName(t.title);
        final String np = await uniq(dir, base, real);
        await f.rename(np);
        t.path = np;
        t.ext = real;
        t.audio = real == 'm4a' || real == 'mp3' || real == 'ogg';
      }
      t.state = TS.done;
      t.merging = false;
      t.assembling = false;
      t.finished = DateTime.now();
      t.vTotal = await File(t.path).length();
      t.aTotal = -1;
      t.conns.clear();
      t.aConns.clear();
      unawaited(HapticFeedback.mediumImpact());
      snack(
        'تم تحميل "${t.title}" بنجاح',
        act: 'تشغيل',
        onAct: () => openPlayer(t),
      );
    } catch (e) {
      if (t.removed) return;
      t.merging = false;
      t.assembling = false;
      final bool cancelled =
          t.stopReq ||
          e == 'stop' ||
          (e is DioException && e.type == DioExceptionType.cancel);
      if (cancelled) {
        t.state = TS.pause;
      } else {
        t.state = TS.fail;
        t.error = errText(e);
        log('${t.title}: $e');
      }
    }
    t.speed = 0;
    save();
    notifyListeners();
    pump();
  }

  Future<void> runMerge(Task t) async {
    final String? a = t.audioUrl;
    if (a == null) throw 'رابط الصوت مفقود';
    final String vOut = '${t.path}.video';
    final String aOut = '${t.path}.audio';
    if (parallelMerge) {
      final int half = math.max(1, connections ~/ 2);
      await Future.wait(<Future<void>>[
        grab(t, t.url, vOut, t.conns, false, conc: half),
        grab(t, a, aOut, t.aConns, true, conc: half),
      ]);
    } else {
      await grab(t, t.url, vOut, t.conns, false);
      if (t.stopReq || t.removed) throw 'stop';
      await grab(t, a, aOut, t.aConns, true);
    }
    if (t.stopReq || t.removed) throw 'stop';
    t.merging = true;
    t.speed = 0;
    notifyListeners();
    try {
      await muxMp4(vOut, aOut, t.path);
    } catch (e) {
      log('mux: $e');
      final String f = await uniq(dir, '${safeName(t.title)} [صوت]', 'm4a');
      await File(aOut).rename(f);
      t.path = f;
      t.ext = 'm4a';
      t.audio = true;
      t.merge = false;
      t.quality = 'صوت';
      snack(
        'تعذّر الدمج — حُفظ الصوت',
        ic: Icons.warning_amber_rounded,
        col: C.amber,
      );
    }
    t.merging = false;
    final List<String> temps = <String>[vOut, aOut, '${t.path}.mtmp'];
    for (final String p in temps) {
      final File f = File(p);
      if (await f.exists()) await f.delete().catchError((_) => f);
    }
    t.conns.clear();
    t.aConns.clear();
  }

  Future<void> _grabIosInBackground(
    Task t,
    String url,
    String out,
    List<Conn> conns,
    bool isAudio,
  ) async {
    if (t.stopReq || t.removed) throw 'stop';

    final (bd.BaseDirectory baseDirectory, String directory, String filename) =
        await bd.Task.split(filePath: out);
    final String suffix = isAudio ? 'audio' : 'video';
    final bd.DownloadTask task = bd.DownloadTask(
      taskId: '${t.id}-$suffix',
      url: url,
      filename: filename,
      directory: directory,
      baseDirectory: baseDirectory,
      headers: hdr(t),
      retries: retries.clamp(0, 10),
      allowPause: true,
      updates: bd.Updates.statusAndProgress,
      transferHints: <bd.TransferHint>{bd.TransferHint.largeFile},
      displayName: t.title,
    );
    final bd.Transfer transfer = await bd.FileDownloader().transfers.getOrStart(
      task,
    );
    final Set<bd.Transfer> activeTransfers = _iosTransfers.putIfAbsent(
      t.id,
      () => <bd.Transfer>{},
    );
    activeTransfers.add(transfer);

    int total = isAudio ? t.aTotal : t.vTotal;
    if (total <= 0) {
      try {
        total = (await probe(url, t.referer)).bytes;
        if (isAudio) {
          t.aTotal = total;
        } else {
          t.vTotal = total;
        }
      } catch (e) {
        log('size: $e');
      }
    }
    if (conns.isEmpty) {
      conns.add(Conn(0, 0, total > 0 ? total - 1 : -1, 0));
    } else {
      conns
        ..clear()
        ..add(Conn(0, 0, total > 0 ? total - 1 : -1, 0));
    }

    final Completer<void> stopped = Completer<void>();
    void stopOnStatusChange() {
      if ((t.stopReq ||
              t.removed ||
              transfer.status == bd.TaskStatus.paused ||
              transfer.status == bd.TaskStatus.canceled) &&
          !stopped.isCompleted) {
        stopped.complete();
      }
    }

    final StreamSubscription<bd.TaskProgressUpdate> progressSubscription =
        transfer.progressUpdates.listen((bd.TaskProgressUpdate update) {
          if (update.expectedFileSize > 0) {
            total = update.expectedFileSize;
            if (isAudio) {
              t.aTotal = total;
            } else {
              t.vTotal = total;
            }
            conns.first.end = total - 1;
          }
          if (update.progress >= 0 && update.progress <= 1) {
            t.ratio = update.progress;
          }
          if (total > 0 && update.progress >= 0) {
            conns.first.done = (total * update.progress).round().clamp(
              0,
              total,
            );
          }
          if (update.networkSpeed >= 0) {
            t.speed = update.networkSpeed * 1024 * 1024;
          }
          notifyListeners();
        });
    transfer.statusNotifier.addListener(stopOnStatusChange);

    try {
      if (transfer.status == bd.TaskStatus.paused) {
        await transfer.resume();
      }
      final File downloaded = await Future.any<File>(<Future<File>>[
        transfer.file,
        stopped.future.then<File>((_) => throw 'stop'),
      ]);
      if (t.stopReq || t.removed) throw 'stop';
      final String expectedPath = File(out).absolute.path;
      if (downloaded.absolute.path != expectedPath) {
        await downloaded.copy(out);
      }
      final int actualSize = await File(out).length();
      total = actualSize;
      if (isAudio) {
        t.aTotal = actualSize;
      } else {
        t.vTotal = actualSize;
      }
      conns.first
        ..end = actualSize - 1
        ..done = actualSize;
    } finally {
      transfer.statusNotifier.removeListener(stopOnStatusChange);
      await progressSubscription.cancel();
      activeTransfers.remove(transfer);
      if (activeTransfers.isEmpty) _iosTransfers.remove(t.id);
      if (!stopped.isCompleted) stopped.complete();
    }
  }

  Future<void> grab(
    Task t,
    String url,
    String out,
    List<Conn> conns,
    bool isAudio, {
    int? conc,
  }) async {
    if (Platform.isIOS || Platform.isAndroid) {
      await _grabIosInBackground(t, url, out, conns, isAudio);
      return;
    }
    final int want = conc ?? connections;
    int total = isAudio ? t.aTotal : t.vTotal;
    bool ranges = false;

    if (conns.isEmpty) {
      final Response<ResponseBody> pr = await dio.get<ResponseBody>(
        url,
        cancelToken: t.token,
        options: Options(
          responseType: ResponseType.stream,
          headers: hdr(t, range: 'bytes=0-0'),
          validateStatus: (int? s) => s != null && s < 500,
        ),
      );
      if (pr.statusCode == 206) {
        ranges = true;
        final String cr = pr.headers.value('content-range') ?? '';
        final int? tot = int.tryParse(cr.split('/').last);
        if (tot != null && tot > 0) total = tot;
        await pr.data!.stream.drain<void>();
      } else if (pr.statusCode == 200) {
        final int cl =
            int.tryParse(pr.headers.value('content-length') ?? '') ?? -1;
        if (cl > 0) total = cl;
        await pr.data!.stream.drain<void>();
      } else {
        await pr.data?.stream.drain<void>();
        throw DioException(
          requestOptions: RequestOptions(path: url),
          response: Response<dynamic>(
            requestOptions: RequestOptions(path: url),
            statusCode: pr.statusCode,
          ),
        );
      }
      final String ct = (pr.headers.value('content-type') ?? '')
          .split(';')
          .first
          .trim();
      if (ct.isNotEmpty && !isAudio) t.mime = ct;
      if (isAudio) {
        t.aTotal = total;
      } else {
        t.vTotal = total;
      }
      final bool split = ranges && total > 512 * 1024;
      final int n = split
          ? math.min(want, math.max(1, total ~/ (256 * 1024)))
          : 1;
      if (split && n > 1) {
        final int per = (total / n).ceil();
        for (int i = 0; i < n; i++) {
          final int s = i * per;
          final int e = math.min(total - 1, s + per - 1);
          if (s <= e) conns.add(Conn(i, s, e, 0));
        }
      } else {
        conns.add(Conn(0, 0, ranges && total > 0 ? total - 1 : -1, 0));
      }
      notifyListeners();
    } else {
      ranges = conns.length > 1 || conns.first.end >= 0;
      for (final Conn c in conns) {
        final File p = File(partPath(out, c.index, isAudio));
        final int maxLen = c.len > 0 ? c.len : 1 << 60;
        c.done = await p.exists() ? math.min(await p.length(), maxLen) : 0;
      }
    }

    Object? firstErr;
    Future<void> worker(Conn c) async {
      try {
        await connWorker(t, url, out, c, isAudio, ranges);
      } catch (e) {
        firstErr ??= e;
        t.token?.cancel('abort');
        rethrow;
      }
    }

    final List<Future<void>> jobs = <Future<void>>[];
    for (final Conn c in conns) {
      jobs.add(worker(c));
    }
    try {
      await Future.wait(jobs);
    } catch (_) {
      final Object? fe = firstErr;
      if (fe != null) throw fe;
      rethrow;
    }
    if (t.stopReq || t.removed) throw 'stop';

    t.assembling = true;
    notifyListeners();
    await assemble(out, conns, isAudio);
    t.assembling = false;
    for (final Conn c in conns) {
      final File p = File(partPath(out, c.index, isAudio));
      if (await p.exists()) await p.delete().catchError((_) => p);
    }
  }

  String partPath(String out, int i, bool audio) =>
      audio ? '$out.a$i' : '$out.p$i';

  Future<void> connWorker(
    Task t,
    String url,
    String out,
    Conn c,
    bool audio,
    bool ranges,
  ) async {
    final File f = File(partPath(out, c.index, audio));
    int attempt = 0;
    while (!c.complete && (c.end < 0 || c.done < c.len)) {
      if (t.stopReq || t.removed) throw 'stop';
      try {
        final Map<String, String> h = hdr(t);
        if (ranges && c.end >= 0) {
          h['Range'] = 'bytes=${c.start + c.done}-${c.end}';
        } else if (c.done > 0) {
          h['Range'] = 'bytes=${c.done}-';
        }
        final Response<ResponseBody> r = await dio.get<ResponseBody>(
          url,
          cancelToken: t.token,
          options: Options(
            responseType: ResponseType.stream,
            headers: h,
            validateStatus: (int? s) => s != null && s < 400,
          ),
        );
        if (c.done > 0 && r.statusCode == 200 && ranges) {
          c.done = 0;
          if (await f.exists()) await f.delete();
        }
        final RandomAccessFile raf = await f.open(mode: FileMode.append);
        try {
          await for (final List<int> ch in r.data!.stream) {
            if (t.stopReq || t.removed) {
              t.token?.cancel();
              throw 'stop';
            }
            await raf.writeFrom(ch);
            c.done += ch.length;
            await _throttle(ch.length);
            if (c.end >= 0 && c.done >= c.len) break;
          }
        } finally {
          await raf.close();
        }
        if (c.end < 0) return;
        if (c.done >= c.len) return;
        attempt = 0;
      } on DioException catch (e) {
        if (e.type == DioExceptionType.cancel || t.stopReq || t.removed)
          rethrow;
        if (e.response?.statusCode == 403) rethrow;
        attempt++;
        if (attempt > retries) rethrow;
        await Future<void>.delayed(Duration(milliseconds: 600 * attempt));
        c.done = await f.exists() ? await f.length() : 0;
      }
    }
  }

  Future<void> assemble(String out, List<Conn> conns, bool audio) async {
    if (conns.length == 1) {
      final File p = File(partPath(out, conns.first.index, audio));
      if (await p.exists()) {
        final File o = File(out);
        if (await o.exists()) await o.delete();
        await p.rename(out);
      }
      return;
    }
    final File o = File(out);
    if (await o.exists()) await o.delete();
    final RandomAccessFile w = await o.open(mode: FileMode.write);
    final Uint8List buf = Uint8List(1 << 20);
    try {
      for (final Conn c in conns) {
        final File p = File(partPath(out, c.index, audio));
        if (!await p.exists()) throw 'جزء مفقود (${c.index})';
        final RandomAccessFile r = await p.open();
        try {
          final int len = await p.length();
          int pos = 0;
          while (pos < len) {
            final int n = math.min(len - pos, buf.length);
            r.setPositionSync(pos);
            r.readIntoSync(buf, 0, n);
            w.writeFromSync(buf, 0, n);
            pos += n;
          }
        } finally {
          await r.close();
        }
        await Future<void>.delayed(Duration.zero);
      }
    } finally {
      await w.close();
    }
  }

  Future<void> runHls(Task t) async {
    String body = await fetchText(t.url, t.referer);
    if (!body.contains('#EXTM3U')) throw 'قائمة تشغيل غير صالحة';
    // قائمة رئيسية: نختار أعلى جودة
    if (body.contains('#EXT-X-STREAM-INF')) {
      final List<String> lines = body.split('\n');
      String? best;
      int top = -1;
      for (int i = 0; i + 1 < lines.length; i++) {
        final RegExpMatch? m = RegExp(r'#EXT-X-STREAM-INF:.*?BANDWIDTH=(\d+)')
            .firstMatch(lines[i]);
        final int rate = int.tryParse(m?.group(1) ?? '') ?? -1;
        if (rate > top) {
          top = rate;
          best = lines[i + 1].trim();
        }
      }
      if (best == null) throw 'قائمة تشغيل غير صالحة';
      t.url = Uri.parse(t.url).resolve(best).toString();
      body = await fetchText(t.url, t.referer);
    }
    if (body.contains('#EXT-X-KEY') && !body.contains('METHOD=NONE'))
      throw 'البث محمي';
    final Uri base = Uri.parse(t.url);
    final List<String> segs = <String>[];
    String? init;
    for (final String raw in body.split('\n')) {
      final String l = raw.trim();
      if (l.startsWith('#EXT-X-MAP')) {
        final String? u = RegExp(r'URI="([^"]+)"').firstMatch(l)?.group(1);
        if (u != null) init = base.resolve(u).toString();
      } else if (l.isNotEmpty && !l.startsWith('#')) {
        segs.add(base.resolve(l).toString());
      }
    }
    if (segs.isEmpty) throw 'لا توجد مقاطع';
    t.segCount = segs.length;
    final File part = File('${t.path}.hls');
    if (t.segIndex > 0 && !await part.exists()) t.segIndex = 0;
    if (t.segIndex == 0) {
      if (await part.exists()) await part.delete();
      if (init != null) {
        final Response<List<int>> r = await dio.get<List<int>>(
          init,
          cancelToken: t.token,
          options: Options(responseType: ResponseType.bytes, headers: hdr(t)),
        );
        await part.writeAsBytes(r.data!);
      }
    }
    final RandomAccessFile raf = await part.open(mode: FileMode.append);
    try {
      int i = t.segIndex;
      while (i < segs.length) {
        if (t.stopReq || t.removed) throw 'stop';
        final int n = math.min(hlsConc, segs.length - i);
        final List<Future<List<int>>> jobs = <Future<List<int>>>[];
        for (int k = 0; k < n; k++) {
          jobs.add(fetchSeg(t, segs[i + k]));
        }
        final List<List<int>> data = await Future.wait(jobs);
        for (final List<int> d in data) {
          await raf.writeFrom(d);
          await _throttle(d.length);
        }
        i += n;
        t.segIndex = i;
        notifyListeners();
      }
    } finally {
      await raf.close();
    }
    final File o = File(t.path);
    if (await o.exists()) await o.delete();
    await part.rename(t.path);
    t.vTotal = await File(t.path).length();
  }

  Future<List<int>> fetchSeg(Task t, String url) async {
    int attempt = 0;
    while (true) {
      try {
        final Response<List<int>> r = await dio.get<List<int>>(
          url,
          cancelToken: t.token,
          options: Options(responseType: ResponseType.bytes, headers: hdr(t)),
        );
        return r.data!;
      } on DioException catch (e) {
        if (e.type == DioExceptionType.cancel || t.stopReq || t.removed)
          rethrow;
        attempt++;
        if (attempt > retries) rethrow;
        await Future<void>.delayed(Duration(milliseconds: 500 * attempt));
      }
    }
  }

  Future<String> fetchText(String url, String? ref) async {
    final Response<String> r = await dio.get<String>(
      url,
      options: Options(
        responseType: ResponseType.plain,
        headers: rawHdr(ref),
        receiveTimeout: const Duration(seconds: 25),
      ),
    );
    return r.data ?? '';
  }

  Future<void> _stopIosTransfers(String id, {required bool cancel}) async {
    final Set<bd.Transfer> transfers = _iosTransfers[id] ?? <bd.Transfer>{};
    for (final bd.Transfer transfer in transfers.toList()) {
      try {
        if (cancel) {
          await transfer.cancel();
        } else {
          await transfer.pause();
        }
      } catch (e) {
        log('background transfer control: $e');
      }
    }
  }

  void pause(Task t) {
    if (t.state == TS.queued) {
      t.state = TS.pause;
    } else if (t.running) {
      t.stopReq = true;
      t.state = TS.pause;
      t.token?.cancel();
      unawaited(_stopIosTransfers(t.id, cancel: false));
    }
    t.speed = 0;
    save();
    notifyListeners();
    pump();
  }

  void resume(Task t) {
    if (t.state == TS.pause || t.state == TS.fail) {
      t.error = null;
      t.state = TS.queued;
      save();
      pump();
    }
  }

  void pauseAll() {
    for (final Task t in active.toList()) {
      pause(t);
    }
  }

  void resumeAll() {
    for (final Task t in tasks) {
      if (t.state == TS.pause) t.state = TS.queued;
    }
    save();
    pump();
  }

  void cancel(Task t) {
    t.removed = true;
    t.stopReq = true;
    t.token?.cancel();
    tasks.remove(t);
    unawaited(() async {
      await _stopIosTransfers(t.id, cancel: true);
      final List<String> paths = <String>[
        t.path,
        '${t.path}.video',
        '${t.path}.audio',
        '${t.path}.hls',
        '${t.path}.mtmp',
      ];
      for (final Conn c in t.conns) {
        paths.add('${t.path}.video.p${c.index}');
        paths.add('${t.path}.p${c.index}');
      }
      for (final Conn c in t.aConns) {
        paths.add('${t.path}.audio.a${c.index}');
      }
      for (final String p in paths) {
        final File f = File(p);
        if (await f.exists()) await f.delete().catchError((_) => f);
      }
    }());
    save();
    notifyListeners();
    pump();
    snack('أُلغي التحميل', ic: Icons.delete_sweep_rounded, col: C.amber);
  }

  Future<void> clearAllFiles() async {
    for (final Task t in files.toList()) {
      tasks.remove(t);
      final File f = File(t.path);
      if (await f.exists()) await f.delete().catchError((_) => f);
    }
    save();
    notifyListeners();
  }
}

final Store store = Store();

// ══════════════════ ودجت ══════════════════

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

Widget gBtn(String l, IconData i, VoidCallback? onTap, {List<Color>? cs}) {
  final List<Color> colors = cs ?? C.ocean;
  return GestureDetector(
    onTap: onTap,
    behavior: HitTestBehavior.opaque,
    child: Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(vertical: 13),
      decoration: BoxDecoration(
        gradient: grad(colors),
        borderRadius: BorderRadius.circular(14),
        boxShadow: <BoxShadow>[
          BoxShadow(color: op(colors.first, .35), blurRadius: 14),
        ],
      ),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: <Widget>[
          Icon(i, color: Colors.white, size: 20),
          const SizedBox(width: 8),
          Flexible(
            child: Text(
              l,
              textAlign: TextAlign.center,
              style: const TextStyle(
                color: Colors.white,
                fontWeight: FontWeight.w900,
                fontSize: 14,
              ),
            ),
          ),
        ],
      ),
    ),
  );
}

Widget cBtn(IconData i, List<Color> cs, double s, VoidCallback? onTap) {
  return GestureDetector(
    onTap: onTap,
    behavior: HitTestBehavior.opaque,
    child: Container(
      width: s,
      height: s,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        gradient: grad(cs),
        boxShadow: <BoxShadow>[
          BoxShadow(color: op(cs.first, .45), blurRadius: 9),
        ],
      ),
      child: Icon(i, size: s * .54, color: Colors.white),
    ),
  );
}

Widget empty(
  IconData i,
  String t,
  String s, {
  String? act,
  VoidCallback? onAct,
}) {
  final List<Widget> kids = <Widget>[
    Container(
      width: 86,
      height: 86,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        gradient: LinearGradient(
          colors: <Color>[op(C.teal, .25), op(C.blue, .2)],
        ),
        border: Border.all(color: C.line),
      ),
      child: Icon(i, size: 38, color: C.cyan),
    ),
    const SizedBox(height: 16),
    Text(t, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w900)),
    const SizedBox(height: 6),
    Text(
      s,
      textAlign: TextAlign.center,
      style: TextStyle(color: C.dim, fontSize: 13, height: 1.8),
    ),
  ];
  if (act != null) {
    kids.add(const SizedBox(height: 16));
    kids.add(
      SizedBox(width: 220, child: gBtn(act, Icons.public_rounded, onAct)),
    );
  }
  return Center(
    child: Padding(
      padding: const EdgeInsets.all(30),
      child: Column(mainAxisSize: MainAxisSize.min, children: kids),
    ),
  );
}

Widget sec(String t) {
  return Container(
    width: double.infinity,
    margin: const EdgeInsets.only(top: 14, bottom: 8),
    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
    decoration: BoxDecoration(
      color: C.card,
      borderRadius: BorderRadius.circular(9),
    ),
    child: Text(
      t,
      style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w900),
    ),
  );
}

Future<T?> sheet<T>(BuildContext c, WidgetBuilder b) {
  return showModalBottomSheet<T>(
    context: c,
    isScrollControlled: true,
    useRootNavigator: true,
    useSafeArea: true,
    backgroundColor: Colors.transparent,
    barrierColor: const Color(0xB3000000),
    builder: (BuildContext x) {
      final double maxH = MediaQuery.of(x).size.height * .88;
      return Padding(
        padding: EdgeInsets.only(bottom: MediaQuery.of(x).viewInsets.bottom),
        child: Container(
          constraints: BoxConstraints(maxHeight: maxH),
          decoration: BoxDecoration(
            color: C.card,
            borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
            border: Border.fromBorderSide(BorderSide(color: C.line)),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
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
                  padding: const EdgeInsets.fromLTRB(18, 12, 18, 22),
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

Widget bar(double f, {List<Color>? cs, double h = 6}) {
  final List<Color> colors = cs ?? C.ocean;
  final Widget inner = f < 0
      ? LinearProgressIndicator(
          minHeight: h,
          color: C.cyan,
          backgroundColor: Colors.transparent,
        )
      : TweenAnimationBuilder<double>(
          tween: Tween<double>(begin: 0, end: f.clamp(0.0, 1.0).toDouble()),
          duration: const Duration(milliseconds: 350),
          builder: (_, double v, __) {
            return Align(
              alignment: Alignment.centerLeft,
              child: FractionallySizedBox(
                widthFactor: v.clamp(0.004, 1.0).toDouble(),
                child: Container(
                  decoration: BoxDecoration(gradient: grad(colors)),
                ),
              ),
            );
          },
        );
  return ClipRRect(
    borderRadius: BorderRadius.circular(9),
    child: Container(height: h, color: op(C.line, .6), child: inner),
  );
}

Widget thumbOf(Task t, {double w = 46, double h = 46, double r = 23}) {
  final String? th = t.thumb;
  if (th != null && th.startsWith('local:')) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(r),
      child: Image.file(
        File('${store.dir}/thumbs/${th.substring(6)}'),
        width: w,
        height: h,
        fit: BoxFit.cover,
        cacheWidth: 200,
        errorBuilder: (_, _, _) =>
            SizedBox(width: w, height: h, child: thumbFall(t)),
      ),
    );
  }
  final Widget inner = (th != null && th.isNotEmpty)
      ? Image.network(
          th,
          fit: BoxFit.cover,
          cacheWidth: 200,
          errorBuilder: (_, __, ___) => thumbFall(t),
        )
      : thumbFall(t);
  return ClipRRect(
    borderRadius: BorderRadius.circular(r),
    child: SizedBox(width: w, height: h, child: inner),
  );
}

Widget thumbFall(Task t) {
  final List<Color> cs = t.audio
      ? <Color>[op(C.violet, .55), op(C.blue, .3)]
      : <Color>[op(C.teal, .5), op(C.blue, .3)];
  return Container(
    decoration: BoxDecoration(gradient: LinearGradient(colors: cs)),
    child: Icon(
      t.audio ? Icons.music_note_rounded : Icons.play_arrow_rounded,
      color: Colors.white,
      size: 22,
    ),
  );
}

// ══════════════════ الجذر ══════════════════

class MiniPlay {
  final VideoPlayerController controller;
  final Task task;
  const MiniPlay(this.controller, this.task);
}

final ValueNotifier<MiniPlay?> miniPlayer = ValueNotifier<MiniPlay?>(null);
const MethodChannel miniChannel = MethodChannel('download/background_playback');

Future<void> closeMini() async {
  final MiniPlay? m = miniPlayer.value;
  if (m == null) return;
  miniPlayer.value = null;
  miniChannel.setMethodCallHandler(null);
  await m.controller.dispose();
  try {
    await miniChannel.invokeMethod<void>('playbackStop');
    await (await AudioSession.instance).setActive(false);
  } catch (e) {
    store.log('mini: $e');
  }
}

Future<void> toggleMini() async {
  final VideoPlayerController? x = miniPlayer.value?.controller;
  if (x == null) return;
  x.value.isPlaying ? await x.pause() : await x.play();
  try {
    await miniChannel.invokeMethod<void>('playbackUpdate', <String, Object>{
      'title': miniPlayer.value!.task.title,
      'isPlaying': x.value.isPlaying,
      'positionMs': x.value.position.inMilliseconds,
      'durationMs': x.value.duration.inMilliseconds,
    });
  } catch (e) {
    store.log('mini: $e');
  }
}

class MiniBar extends StatelessWidget {
  const MiniBar({super.key});

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<MiniPlay?>(
      valueListenable: miniPlayer,
      builder: (_, MiniPlay? m, __) {
        if (m == null) return const SizedBox.shrink();
        return Container(
          margin: const EdgeInsets.fromLTRB(14, 0, 14, 6),
          decoration: dec(color: C.card, r: 16, bc: op(C.cyan, .4)),
          child: Row(
            children: <Widget>[
              const SizedBox(width: 8),
              thumbOf(m.task, w: 34, h: 34, r: 17),
              const SizedBox(width: 10),
              Expanded(
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () => openPlayer(m.task),
                  child: Text(
                    m.task.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 12),
                  ),
                ),
              ),
              ValueListenableBuilder<VideoPlayerValue>(
                valueListenable: m.controller,
                builder: (_, VideoPlayerValue v, __) => IconButton(
                  onPressed: toggleMini,
                  icon: Icon(
                    v.isPlaying
                        ? Icons.pause_rounded
                        : Icons.play_arrow_rounded,
                    color: C.cyan,
                  ),
                ),
              ),
              IconButton(
                onPressed: closeMini,
                icon: Icon(Icons.close_rounded, color: C.dim),
              ),
            ],
          ),
        );
      },
    );
  }
}

/// متصفح تبويب المصادر، فيبقى الشريط السفلي ظاهرًا
final GlobalKey<NavigatorState> sourcesNav = GlobalKey<NavigatorState>();

void openBrowser(String url, {bool ask = false}) {
  tabIdx.value = 0;
  sourcesNav.currentState?.push(
    MaterialPageRoute<void>(builder: (_) => BrowserHost(url, askDownload: ask)),
  );
}

class Root extends StatefulWidget {
  const Root({super.key});
  @override
  State<Root> createState() => _RootState();
}

class _RootState extends State<Root> with WidgetsBindingObserver {
  String _lastLink = '';
  StreamSubscription<Uri>? _linkSub;

  // رابط وارد من زر المشاركة: km2music://add?url=...
  void _onLink(Uri uri) {
    final String link = uri.queryParameters['url']?.trim() ?? '';
    if (uri.scheme != 'km2music' || !isLaqtaLink(link)) return;
    _lastLink = link;
    openBrowser(link, ask: true);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) unawaited(_checkClipboard());
  }

  Future<void> _checkClipboard() async {
    try {
      final ClipboardData? data = await Clipboard.getData('text/plain');
      final String link =
          RegExp(r'https?://\S+').firstMatch(data?.text ?? '')?.group(0) ?? '';
      if (!mounted || link == _lastLink || !isLaqtaLink(link)) return;
      _lastLink = link;
      snack(
        'رابط فيديو منسوخ',
        ic: Icons.content_paste_go_rounded,
        col: C.cyan,
        act: 'فتح',
        onAct: () => openBrowser(link),
      );
    } catch (e) {
      store.log('clipboard: $e');
    }
  }

  int i = 0;

  @override
  void initState() {
    super.initState();
    tabIdx.addListener(onTab);
    WidgetsBinding.instance.addObserver(this);
    _linkSub = AppLinks().uriLinkStream.listen(
      _onLink,
      onError: (Object e) => store.log('link: $e'),
    );
    WidgetsBinding.instance.addPostFrameCallback((_) {
      unawaited(_checkClipboard());
    });
    store.addListener(checkMini);
  }

  // يغلق المشغّل المصغّر إذا حُذف ملفه
  void checkMini() {
    final Task? t = miniPlayer.value?.task;
    if (t != null && (!store.tasks.contains(t) || t.folder == '__trash')) {
      unawaited(closeMini());
    }
  }

  void onTab() {
    if (mounted) setState(() => i = tabIdx.value);
  }

  @override
  void dispose() {
    tabIdx.removeListener(onTab);
    unawaited(_linkSub?.cancel() ?? Future<void>.value());
    WidgetsBinding.instance.removeObserver(this);
    store.removeListener(checkMini);
    super.dispose();
  }

  Future<void> onPop(bool did, Object? r) async {
    if (did) return;
    if (i == 0 && (sourcesNav.currentState?.canPop() ?? false)) {
      sourcesNav.currentState!.pop();
      return;
    }
    if (i != 0) {
      setState(() => i = 0);
      tabIdx.value = 0;
      return;
    }
    unawaited(SystemNavigator.pop());
  }

  @override
  Widget build(BuildContext context) {
    const List<IconData> icons = <IconData>[
      Icons.explore_outlined,
      Icons.download_outlined,
      Icons.library_music_outlined,
      Icons.grid_view_outlined,
    ];
    const List<IconData> filled = <IconData>[
      Icons.explore_rounded,
      Icons.download_rounded,
      Icons.library_music_rounded,
      Icons.grid_view_rounded,
    ];
    const List<String> labels = <String>[
      'المصادر',
      'التنزيلات',
      'المكتبة',
      'المزيد',
    ];
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: onPop,
      child: Scaffold(
        extendBody: true,
        body: IndexedStack(
          index: i,
          children: const <Widget>[
            SourcesTab(),
            DownloadsPage(),
            LibraryPage(),
            MorePage(),
          ],
        ),
        bottomNavigationBar: ListenableBuilder(
          listenable: store,
          builder: (_, __) {
            return SafeArea(
              top: false,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  const MiniBar(),
                  Container(
                    margin: const EdgeInsets.fromLTRB(14, 0, 14, 10),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 6,
                      vertical: 8,
                    ),
                    decoration: BoxDecoration(
                      color: C.card,
                      borderRadius: BorderRadius.circular(28),
                      border: Border.all(color: C.line),
                      boxShadow: <BoxShadow>[
                        BoxShadow(
                          color: op(Colors.black, C.dark ? .6 : .1),
                          blurRadius: 20,
                          offset: const Offset(0, 6),
                        ),
                      ],
                    ),
                    child: Row(
                      children: List<Widget>.generate(4, (int k) {
                        final bool on = k == i;
                        final int b = k == 1 ? store.badge : 0;
                        final List<Widget> stackKids = <Widget>[
                          AnimatedScale(
                            scale: on ? 1.18 : 1,
                            duration: const Duration(milliseconds: 260),
                            curve: Curves.easeOutBack,
                            child: AnimatedSwitcher(
                              duration: const Duration(milliseconds: 220),
                              child: Icon(
                                on ? filled[k] : icons[k],
                                key: ValueKey<bool>(on),
                                size: 23,
                                color: on ? C.cyan : C.dim,
                              ),
                            ),
                          ),
                        ];
                        if (b > 0) {
                          stackKids.add(
                            Positioned(
                              top: -5,
                              right: -9,
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 5,
                                  vertical: 1,
                                ),
                                decoration: BoxDecoration(
                                  color: C.red,
                                  borderRadius: BorderRadius.circular(9),
                                ),
                                child: Text(
                                  '$b',
                                  style: const TextStyle(
                                    fontSize: 9,
                                    fontWeight: FontWeight.w900,
                                    color: Colors.white,
                                  ),
                                ),
                              ),
                            ),
                          );
                        }
                        return Expanded(
                          child: GestureDetector(
                            behavior: HitTestBehavior.opaque,
                            onTap: () {
                              if (k == 0 && i == 0) {
                                sourcesNav.currentState?.popUntil(
                                  (Route<dynamic> r) => r.isFirst,
                                );
                              }
                              setState(() => i = k);
                              tabIdx.value = k;
                            },
                            child: AnimatedContainer(
                              duration: const Duration(milliseconds: 240),
                              padding: const EdgeInsets.symmetric(vertical: 7),
                              decoration: BoxDecoration(
                                color: on ? op(C.cyan, .12) : null,
                                borderRadius: BorderRadius.circular(20),
                              ),
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                children: <Widget>[
                                  Stack(
                                    clipBehavior: Clip.none,
                                    children: stackKids,
                                  ),
                                  const SizedBox(height: 3),
                                  Text(
                                    labels[k],
                                    style: TextStyle(
                                      fontSize: 10,
                                      fontWeight: on
                                          ? FontWeight.w900
                                          : FontWeight.w600,
                                      color: on ? C.cyan : C.dim,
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
                ],
              ),
            );
          },
        ),
      ),
    );
  }
}

// ══════════════════ المتصفح ══════════════════

const String kSniff = r'''
(function(){
  function collect(){
    var out={res:[],player:[],page:[],title:document.title,thumb:'',dur:0};
    try{
      performance.getEntriesByType('resource').forEach(function(e){
        var u=e.name;
        if(/googlevideo\.com\/videoplayback/i.test(u)||/cdninstagram|fbcdn\.net|sndcdn\.com/i.test(u)||
           /\.(m3u8|mp4|webm|mov|m4v|m4a)(\?|#|$)/i.test(u)) out.res.push(u);
      });
    }catch(e){}
    try{
      var pr=window.ytInitialPlayerResponse;
      if(!pr&&window.ytplayer&&ytplayer.config&&ytplayer.config.args) pr=ytplayer.config.args.raw_player_response;
      if(pr){
        if(pr.videoDetails){
          if(pr.videoDetails.title) out.title=pr.videoDetails.title;
          out.dur=parseInt(pr.videoDetails.lengthSeconds||'0')||0;
          var th=pr.videoDetails.thumbnail&&pr.videoDetails.thumbnail.thumbnails;
          if(th&&th.length) out.thumb=th[th.length-1].url;
        }
        var sd=pr.streamingData;
        if(sd){
          (sd.formats||[]).concat(sd.adaptiveFormats||[]).forEach(function(x){
            var u=x.url;
            if(!u&&x.signatureCipher){ try{u=new URLSearchParams(x.signatureCipher).get('url');}catch(e){} }
            if(u) out.player.push({url:u,itag:x.itag||0,mime:x.mimeType||'',q:x.qualityLabel||x.quality||'',len:x.contentLength?parseInt(x.contentLength):0,h:x.height||0});
          });
        }
      }
    }catch(e){}
    try{
      var og=document.querySelector('meta[property="og:image"]');
      if(og) out.thumb=og.getAttribute('content')||out.thumb;
      var html=document.documentElement.innerHTML,m;
      var r1=/"video_url"\s*:\s*"([^"]+)"/g; while((m=r1.exec(html))!==null) out.page.push(m[1]);
      var r2=/"contentUrl"\s*:\s*"([^"]+)"/g; while((m=r2.exec(html))!==null) out.page.push(m[1]);
      var r3=/property="og:video(?::secure_url)?"\s+content="([^"]+)"/g; while((m=r3.exec(html))!==null) out.page.push(m[1]);
    }catch(e){}
    try{
      document.querySelectorAll('video,source').forEach(function(v){
        if(v.src&&v.src.indexOf('blob:')!==0) out.page.push(v.src);
        if(v.currentSrc&&v.currentSrc.indexOf('blob:')!==0) out.page.push(v.currentSrc);
        if(v.duration&&isFinite(v.duration)&&!out.dur) out.dur=Math.round(v.duration);
      });
    }catch(e){}
    return JSON.stringify(out);
  }
  if(window.__lqT) return;
  window.__lqT=setInterval(function(){ try{ Lq.postMessage(collect()); }catch(e){} },1800);
  try{ Lq.postMessage(collect()); }catch(e){}
})();
''';

bool isVideoPage(String u) {
  final String l = u.toLowerCase();
  return l.contains('watch?v=') ||
      l.contains('/shorts/') ||
      l.contains('youtu.be/') ||
      l.contains('instagram.com/p/') ||
      l.contains('instagram.com/reel') ||
      l.contains('tiktok.com/') ||
      l.contains('/video/') ||
      l.contains('soundcloud.com/') ||
      l.contains('dailymotion.com/video') ||
      l.contains('vimeo.com/');
}

bool isLaqtaLink(String u) {
  final String h = Uri.tryParse(u)?.host ?? '';
  return <String>[
    'youtube.com',
    'youtu.be',
    'tiktok.com',
    'instagram.com',
    'facebook.com',
    'fb.watch',
    'x.com',
    'twitter.com',
    'pinterest.com',
    'pin.it',
  ].any((String d) => h == d || h.endsWith('.$d'));
}

bool isTikTokAppLink(String url) {
  final Uri? uri = Uri.tryParse(url);
  if (uri == null) return false;
  final String scheme = uri.scheme.toLowerCase();
  return scheme.startsWith('snssdk') ||
      scheme == 'tiktok' ||
      scheme == 'aweme' ||
      (scheme == 'intent' &&
          (uri.host.toLowerCase().contains('aweme') ||
              url.toLowerCase().contains('tiktok')));
}

class BrowserHost extends StatefulWidget {
  final String url;
  final bool askDownload;
  const BrowserHost(this.url, {super.key, this.askDownload = false});
  @override
  State<BrowserHost> createState() => _BrowserHostState();
}

class _BrowserHostState extends State<BrowserHost> with WidgetsBindingObserver {
  Future<void> _js(String code) async {
    try {
      await c?.runJavaScript(code);
    } catch (e) {
      store.log('webview: $e');
    }
  }

  Future<void> _backgroundAudio() async {
    try {
      final AudioSession session = await AudioSession.instance;
      await session.configure(const AudioSessionConfiguration.music());
      await session.setActive(true);
    } catch (e) {
      store.log('audio: $e');
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.inactive) {
      unawaited(_js('window.__km2Video=null;window.__km2Keep&&__km2Keep();'));
    } else if (state == AppLifecycleState.paused) {
      // النظام يوقف الفيديو بعد لحظة من الخروج، فنعيد تشغيله
      for (final int ms in <int>[200, 800, 1600]) {
        Future<void>.delayed(Duration(milliseconds: ms), () {
          if (mounted) unawaited(_js('window.__km2Resume&&__km2Resume();'));
        });
      }
    }
  }

  WebViewController? c;
  final TextEditingController urlC = TextEditingController();
  String cur = '';
  int prog = 0;
  bool probing = false;
  bool downloading = false;
  int downloadReceived = 0;
  int downloadTotal = -1;
  double downloadSpeed = 0;
  DateTime? _downloadSampleAt;
  DateTime? _downloadLastPaint;
  int _downloadSampleBytes = 0;
  bool asked = false;
  String probedFor = '';
  Timer? probeTimer;

  bool get ok => Platform.isAndroid || Platform.isIOS;

  @override
  void initState() {
    super.initState();
    cur = widget.url;
    urlC.text = widget.url;
    if (!ok) return;
    if (widget.askDownload) {
      Future<void>.delayed(const Duration(seconds: 2), () {
        if (mounted) unawaited(openLaqtaSheet(widget.url));
      });
    }
    WidgetsBinding.instance.addObserver(this);
    unawaited(_backgroundAudio());
    try {
      final PlatformWebViewControllerCreationParams params =
          WebViewPlatform.instance is WebKitWebViewPlatform
          ? WebKitWebViewControllerCreationParams(
              allowsInlineMediaPlayback: true,
              mediaTypesRequiringUserAction: const <PlaybackMediaTypes>{},
            )
          : const PlatformWebViewControllerCreationParams();
      final WebViewController w = WebViewController.fromPlatformCreationParams(
        params,
      );
      w.setJavaScriptMode(JavaScriptMode.unrestricted);
      w.setBackgroundColor(C.bg);
      w.setUserAgent(Platform.isIOS ? uaIPhone : uaMobile);
      w.addJavaScriptChannel('Lq', onMessageReceived: onMsg);
      w.setNavigationDelegate(
        NavigationDelegate(
          onPageStarted: onPageStarted,
          onProgress: onProgress,
          onUrlChange: onUrlChange,
          onPageFinished: onPageFinished,
          onNavigationRequest: onNavigationRequest,
        ),
      );
      c = w;
      store.web = w;
      unawaited(w.loadRequest(Uri.parse(widget.url)));
    } catch (e) {
      store.log('webview: $e');
      c = null;
    }
  }

  void _inline() {
    unawaited(
      c?.runJavaScript(kInline).catchError((Object e) {}) ??
          Future<void>.value(),
    );
  }

  void onPageStarted(String u) {
    _inline();
    if (isTikTokAppLink(u)) {
      stopProbe();
      return;
    }
    if (!mounted) return;
    setState(() {
      cur = u;
      urlC.text = u;
      asked = false;
      store.cap = null;
    });
  }

  void onProgress(int p) {
    _inline();
    if (mounted) setState(() => prog = p);
  }

  void onUrlChange(UrlChange x) {
    final String u = x.url ?? '';
    if (isTikTokAppLink(u)) {
      stopProbe();
      return;
    }
    if (!mounted) return;
    setState(() {
      cur = u;
      urlC.text = u;
    });
    if (isVideoPage(u) && probedFor != u) {
      probedFor = u;
      asked = false;
      startProbe();
    }
  }

  void onPageFinished(String u) {
    _inline();
    if (isTikTokAppLink(u)) {
      stopProbe();
      return;
    }
    unawaited(c?.runJavaScript(kSniff) ?? Future<void>.value());
    if (mounted) setState(() => prog = 100);
    if (isVideoPage(u) && !asked) startProbe();
  }

  NavigationDecision onNavigationRequest(NavigationRequest request) {
    if (isTikTokAppLink(request.url)) {
      stopProbe();
      store.log('blocked TikTok app deep link: ${request.url}');
      return NavigationDecision.prevent;
    }
    return NavigationDecision.navigate;
  }

  void onMsg(JavaScriptMessage m) {
    if (!mounted) return;
    try {
      final Map<String, dynamic> j =
          jsonDecode(m.message) as Map<String, dynamic>;
      final Capture cap = store.parseCapture(j, cur);
      if (cap.opts.isEmpty) return;
      store.setCap(cap);
      if (probing && !asked) {
        asked = true;
        stopProbe();
        openSheet(cap);
      }
    } catch (_) {}
  }

  void startProbe() {
    stopProbe();
    if (isLaqtaLink(cur)) {
      return;
    }
    if (!mounted) return;
    setState(() => probing = true);
    probeTimer = Timer(const Duration(seconds: 20), () {
      if (!mounted) return;
      stopProbe();
      final Capture? cap = store.cap;
      if (!asked && cap != null && cap.opts.isNotEmpty) {
        asked = true;
        openSheet(cap);
      } else if (!asked) {
        snack(
          'شغّل الفيديو داخل الصفحة ثم اضغط زر التحميل',
          ic: Icons.play_arrow_rounded,
          col: C.amber,
        );
      }
    });
  }

  void stopProbe() {
    probeTimer?.cancel();
    probeTimer = null;
    if (mounted) setState(() => probing = false);
  }

  Future<void> manual() async {
    final WebViewController? w = c;
    if (w == null || !mounted) return;
    setState(() => probing = true);
    try {
      await w.runJavaScript('window.__lqT=null;');
      await w.runJavaScript(kSniff);
      await Future<void>.delayed(const Duration(milliseconds: 800));
      if (!mounted) return;
      stopProbe();
      final Capture? cap = store.cap;
      if (cap != null && cap.opts.isNotEmpty) {
        openSheet(cap);
      } else {
        snack(
          'لم يُعثر على وسائط — شغّل الفيديو أولًا',
          ic: Icons.info_rounded,
          col: C.amber,
        );
      }
    } catch (_) {
      if (mounted) stopProbe();
    }
  }

  void updateDownloadProgress(int received, int total) {
    final DateTime now = DateTime.now();
    final DateTime? sampledAt = _downloadSampleAt;
    final Duration elapsed = sampledAt == null
        ? Duration.zero
        : now.difference(sampledAt);
    final bool completed = total > 0 && received >= total;
    final bool totalChanged = total != downloadTotal;
    if (!totalChanged &&
        !completed &&
        _downloadLastPaint != null &&
        now.difference(_downloadLastPaint!).inMilliseconds < 300) {
      return;
    }

    final double speed = elapsed.inMilliseconds <= 0
        ? downloadSpeed
        : math
              .max(
                0,
                (received - _downloadSampleBytes) /
                    (elapsed.inMilliseconds / 1000),
              )
              .toDouble();
    _downloadSampleAt = now;
    _downloadSampleBytes = received;
    _downloadLastPaint = now;
    if (mounted) {
      setState(() {
        downloadReceived = received;
        downloadTotal = total;
        downloadSpeed = speed;
      });
    }
  }

  Widget downloadProgressView() {
    final bool knownTotal = downloadTotal > 0;
    final double? value = knownTotal
        ? (downloadReceived / downloadTotal).clamp(0.0, 1.0)
        : null;
    final int percent = value == null ? 0 : (value * 100).round();
    final String status = downloadReceived == 0
        ? 'جارٍ تجهيز رابط التحميل…'
        : knownTotal
        ? 'جارٍ التحميل — $percent%'
        : 'جارٍ التحميل — ${fSize(downloadReceived)}';
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        decoration: dec(color: C.card, r: 12),
        child: Column(
          children: [
            Text(
              status,
              style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w800),
            ),
            const SizedBox(height: 7),
            LinearProgressIndicator(value: value, minHeight: 4),
            const SizedBox(height: 5),
            Text(
              knownTotal
                  ? '${fSize(downloadReceived)} من ${fSize(downloadTotal)}  •  المتبقي ${fEta(downloadSpeed, downloadTotal - downloadReceived)}'
                  : '${fSize(downloadReceived)}  •  ${fSpeed(downloadSpeed)}',
              style: TextStyle(color: C.dim, fontSize: 10),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> openLaqtaSheet(String link) async {
    String title = await c?.getTitle() ?? '';
    title = title.replaceAll(' - YouTube', '').trim();
    if (title.isEmpty) {
      title = 'لقطة ${DateTime.now().millisecondsSinceEpoch}';
    }
    if (!mounted) return;
    final bool youtube = link.contains('youtu');
    final bool insta = !youtube && !link.contains('tiktok.com');
    final (String, bool)? pick = await sheet<(String, bool)>(context, (
      BuildContext x,
    ) {
      Widget item(IconData i, String t, String q, {bool play = false}) =>
          ListTile(
            leading: Icon(i, color: C.cyan),
            title: Text(t, style: const TextStyle(fontSize: 13)),
            onTap: () => Navigator.pop(x, (q, play)),
          );
      return Column(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          const Text(
            'تحميل',
            style: TextStyle(fontSize: 15, fontWeight: FontWeight.w900),
          ),
          Text(
            title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(color: C.dim, fontSize: 11),
          ),
          if (youtube) item(Icons.hd_rounded, 'فيديو 1080p', '1080p'),
          item(Icons.videocam_rounded, 'فيديو 720p', '720p'),
          if (!insta) item(Icons.speed_rounded, 'فيديو سريع (360p)', '360p'),
          if (!insta) item(Icons.graphic_eq_rounded, 'صوت فقط', 'audio'),
          item(
            Icons.play_circle_outline_rounded,
            'تحميل ثم تشغيل في الخلفية',
            '720p',
            play: true,
          ),
        ],
      );
    });
    if (pick == null || !mounted) return;
    final (String quality, bool play) = pick;

    final TextEditingController name = TextEditingController(text: title);
    final String? fileName = await showDialog<String>(
      context: context,
      builder: (BuildContext x) => AlertDialog(
        title: const Text('تحميل', style: TextStyle(fontSize: 16)),
        content: TextField(controller: name, autofocus: true),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.pop(x),
            child: const Text('إلغاء'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(x, name.text.trim()),
            child: const Text('تحميل'),
          ),
        ],
      ),
    );
    Future<void>.delayed(const Duration(milliseconds: 400), name.dispose);
    if (fileName == null) return;

    snack('جارٍ تجهيز الرابط…', ic: Icons.hourglass_top_rounded, col: C.cyan);
    try {
      final String url = await laqtaResolve(link, quality);
      store.save();
      final bool audio = quality == 'audio';
      final StreamOpt opt = StreamOpt(
        url: url,
        label: audio ? 'صوت' : quality,
        kind: audio ? 'audio' : 'ready',
        mime: audio ? 'audio/mp4' : 'video/mp4',
        container: audio ? 'm4a' : 'mp4',
      );
      await store.start(
        opt,
        Capture(title, '', laqtaThumb, null, <StreamOpt>[opt]),
        fileName,
      );
      if (play) _playWhenDone(store.tasks.first);
    } catch (e) {
      store.log('laqta: $e');
      snack(
        errText(e),
        ic: Icons.error_rounded,
        col: C.red,
        act: 'طريقة احتياطية',
        onAct: () {
          if (mounted) unawaited(downloadViaSite());
        },
      );
    }
  }

  void _playWhenDone(Task t) {
    void check() {
      if (t.isDone) {
        store.removeListener(check);
        openPlayer(t);
      } else if (t.removed || t.state == TS.fail) {
        store.removeListener(check);
      }
    }

    store.addListener(check);
  }

  /// من الصفحة أولًا، ثم من الرابط المنسوخ
  Future<String> _tiktokVideo() async {
    try {
      final Object? result = await c?.runJavaScriptReturningResult(
        kTikTokCurrent,
      );
      final String found = '${result ?? ''}'.replaceAll('"', '').trim();
      if (found.startsWith('http')) return found;
      final ClipboardData? data = await Clipboard.getData('text/plain');
      final String copied =
          RegExp(r'https?://\S*tiktok\.com/\S+')
              .firstMatch(data?.text ?? '')
              ?.group(0) ??
          '';
      return copied;
    } catch (e) {
      store.log('tiktok: $e');
      return '';
    }
  }

  Future<void> downloadLink() async {
    String link = urlC.text.trim();
    final bool tiktokFeed =
        link.contains('tiktok.com') &&
        !link.contains('/video/') &&
        !link.contains('vm.tiktok.com') &&
        !link.contains('vt.tiktok.com');
    if (tiktokFeed) {
      link = await _tiktokVideo();
      if (!mounted) return;
      if (link.isEmpty) {
        snack(
          'اضغط «مشاركة» تحت الفيديو لنسخ رابطه، ثم اضغط التحميل',
          ic: Icons.link_rounded,
          col: C.amber,
        );
        return;
      }
    }
    if (isLaqtaLink(link)) {
      await openLaqtaSheet(link);
    } else {
      await manual();
    }
  }

  Future<void> downloadViaSite() async {
    if (downloading) return;
    final String link = urlC.text.trim();
    if (link.isEmpty) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('أدخل رابطًا أولًا')));
      return;
    }

    setState(() {
      downloading = true;
      downloadReceived = 0;
      downloadTotal = -1;
      downloadSpeed = 0;
      _downloadSampleAt = DateTime.now();
      _downloadSampleBytes = 0;
      _downloadLastPaint = null;
    });
    try {
      final String title = safeName(
        'لقطة ${DateTime.now().millisecondsSinceEpoch}',
      );
      final String savePath = await uniq(store.dir, title, 'mp4');
      await LaqtaService.download(
        context,
        link,
        savePath: savePath,
        onSaved: (File file) => store.addSavedVideo(file, link, title),
        onProgress: updateDownloadProgress,
      );
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('تعذّر بدء التنزيل: $error')));
      }
    } finally {
      if (mounted) setState(() => downloading = false);
    }
  }

  void openSheet(Capture cap) {
    if (!mounted) return;
    sheet<void>(context, (_) => DownloadSheet(cap));
  }

  void load(String v) {
    String u = v.trim();
    if (u.isEmpty) return;
    if (!RegExp(r'^https?://').hasMatch(u)) {
      u = (u.contains('.') && !u.contains(' '))
          ? 'https://$u'
          : 'https://www.google.com/search?q=${Uri.encodeComponent(u)}';
    }
    if (!mounted) return;
    setState(() {
      cur = u;
      asked = false;
      store.cap = null;
    });
    unawaited(c?.loadRequest(Uri.parse(u)) ?? Future<void>.value());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    probeTimer?.cancel();
    urlC.dispose();
    store.web = null;
    super.dispose();
  }

  Widget toolbar() {
    final WebViewController? w = c;
    return Padding(
      padding: const EdgeInsets.fromLTRB(10, 8, 10, 6),
      child: Row(
        children: <Widget>[
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 3),
            decoration: dec(color: C.card, r: 20),
            child: Row(
              children: <Widget>[
                IconButton(
                  onPressed: downloading ? null : downloadLink,
                  visualDensity: VisualDensity.compact,
                  icon: Icon(
                    Icons.file_download_outlined,
                    color: C.cyan,
                    size: 21,
                  ),
                ),
                IconButton(
                  onPressed: () async {
                    if (w != null && await w.canGoBack()) unawaited(w.goBack());
                  },
                  visualDensity: VisualDensity.compact,
                  icon: Icon(
                    Icons.arrow_back_ios_new_rounded,
                    color: C.dim,
                    size: 19,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 6),
          IconButton(
            onPressed: () => w?.reload(),
            visualDensity: VisualDensity.compact,
            icon: Icon(Icons.refresh_rounded, color: C.dim, size: 20),
          ),
          Expanded(
            child: Container(
              height: 38,
              alignment: Alignment.center,
              decoration: dec(color: C.card, r: 20),
              child: Directionality(
                textDirection: TextDirection.ltr,
                child: TextField(
                  controller: urlC,
                  onSubmitted: load,
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 11.5, color: C.text),
                  decoration: const InputDecoration(
                    border: InputBorder.none,
                    isDense: true,
                    contentPadding: EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 9,
                    ),
                  ),
                ),
              ),
            ),
          ),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 3),
            decoration: dec(color: C.card, r: 20),
            child: Row(
              children: <Widget>[
                IconButton(
                  onPressed: () async {
                    if (w != null && await w.canGoForward())
                      unawaited(w.goForward());
                  },
                  visualDensity: VisualDensity.compact,
                  icon: Icon(
                    Icons.arrow_forward_ios_rounded,
                    color: C.dim,
                    size: 19,
                  ),
                ),
                IconButton(
                  onPressed: () => Navigator.of(context).maybePop(),
                  visualDensity: VisualDensity.compact,
                  icon: Icon(Icons.close_rounded, color: C.text, size: 21),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget probingToast() {
    return Positioned(
      left: 0,
      right: 0,
      top: 100,
      child: Center(
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
          decoration: BoxDecoration(
            color: op(C.card, .95),
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: C.line),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              SizedBox(
                width: 18,
                height: 18,
                child: CircularProgressIndicator(
                  strokeWidth: 2.2,
                  color: C.cyan,
                ),
              ),
              SizedBox(width: 12),
              Text(
                'جاري الحصول على معلومات الفيديو',
                style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w800),
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final WebViewController? w = c;
    final List<Widget> body = <Widget>[];
    if (ok && w != null) {
      body.add(Positioned.fill(child: WebViewWidget(controller: w)));
    } else {
      body.add(
        Positioned.fill(
          child: empty(
            Icons.public_off_rounded,
            'المتصفح غير متاح',
            'يعمل على أندرويد و iOS فقط.',
          ),
        ),
      );
    }
    if (probing) body.add(probingToast());

    return Scaffold(
      backgroundColor: C.bg,
      body: SafeArea(
        child: Column(
          children: <Widget>[
            toolbar(),
            if (downloading) downloadProgressView(),
            if (prog < 100) bar(prog / 100, cs: C.ocean, h: 2.5),
            Expanded(child: Stack(children: body)),
          ],
        ),
      ),
    );
  }
}

class DownloadSheet extends StatelessWidget {
  final Capture cap;
  const DownloadSheet(this.cap, {super.key});

  Future<void> nameThen(
    BuildContext ctx,
    StreamOpt o, {
    StreamOpt? audio,
  }) async {
    final NavigatorState nav = Navigator.of(ctx);
    final TextEditingController c = TextEditingController(text: cap.title);
    final String? name = await showDialog<String>(
      context: ctx,
      builder: (BuildContext x) {
        return AlertDialog(
          title: const Text(
            'تحميل',
            style: TextStyle(fontSize: 16, fontWeight: FontWeight.w900),
          ),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Text(
                'أدخل اسم الملف',
                style: TextStyle(color: C.dim, fontSize: 12),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: c,
                autofocus: true,
                style: const TextStyle(fontSize: 13),
                decoration: InputDecoration(
                  filled: true,
                  fillColor: C.surface,
                  isDense: true,
                  suffixIcon: IconButton(
                    onPressed: () => c.clear(),
                    icon: Icon(Icons.cancel_rounded, size: 17, color: C.dim),
                  ),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(10),
                    borderSide: BorderSide(color: C.line),
                  ),
                ),
              ),
              const SizedBox(height: 10),
              Row(
                children: <Widget>[
                  const Icon(Icons.bolt_rounded, color: C.lime, size: 16),
                  const SizedBox(width: 6),
                  Text(
                    '${store.connections} اتصالات متوازية',
                    style: const TextStyle(
                      color: C.lime,
                      fontSize: 11.5,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ],
              ),
            ],
          ),
          actions: <Widget>[
            TextButton(
              onPressed: () => Navigator.pop(x),
              child: Text('إلغاء', style: TextStyle(color: C.dim)),
            ),
            TextButton(
              onPressed: () => Navigator.pop(x, c.text.trim()),
              child: const Text(
                'تحميل',
                style: TextStyle(color: C.blue, fontWeight: FontWeight.w900),
              ),
            ),
          ],
        );
      },
    );
    Future<void>.delayed(const Duration(milliseconds: 400), c.dispose);
    if (name == null) return;
    nav.pop();
    try {
      await store.start(o, cap, name, audio: audio);
    } catch (e) {
      snack(errText(e), ic: Icons.error_rounded, col: C.red);
    }
  }

  Widget row(IconData i, String t, String sub, VoidCallback onTap) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 7),
      child: Material(
        color: C.surface,
        borderRadius: BorderRadius.circular(12),
        child: InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: onTap,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
            decoration: dec(color: C.surface, r: 12),
            child: Row(
              children: <Widget>[
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Text(
                        t,
                        style: const TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(sub, style: TextStyle(color: C.dim, fontSize: 10.5)),
                    ],
                  ),
                ),
                Icon(i, color: C.text, size: 21),
              ],
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final NavigatorState nav = Navigator.of(context);
    final StreamOpt? fast = cap.ready.isNotEmpty ? cap.ready.first : null;
    final StreamOpt? audio = cap.bestAudio;
    final StreamOpt? small = cap.smallAudio;
    final List<StreamOpt> vids = cap.videos;

    final List<Widget> kids = <Widget>[
      Text(
        cap.title,
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
        textAlign: TextAlign.center,
        style: const TextStyle(
          fontSize: 14,
          fontWeight: FontWeight.w900,
          height: 1.5,
        ),
      ),
      const SizedBox(height: 4),
      Text(
        cap.duration != null ? fDur(cap.duration) : 'المدة غير معروفة',
        textAlign: TextAlign.center,
        style: TextStyle(color: C.dim, fontSize: 11),
      ),
      const SizedBox(height: 14),
      const Text(
        'تحميل',
        textAlign: TextAlign.center,
        style: TextStyle(fontSize: 15, fontWeight: FontWeight.w900),
      ),
      const SizedBox(height: 10),
    ];

    if (fast != null) {
      kids.add(
        row(
          Icons.videocam_rounded,
          'فيديو سريع (${fast.label})',
          fast.bytes > 0 ? fSize(fast.bytes) : 'صورة + صوت جاهزان',
          () => nameThen(context, fast),
        ),
      );
    }
    if (fast == null && vids.isNotEmpty && audio != null) {
      kids.add(
        row(
          Icons.videocam_rounded,
          'فيديو سريع (${vids.last.label} + صوت)',
          'يُدمج تلقائيًا في ملف واحد',
          () => nameThen(context, vids.last, audio: audio),
        ),
      );
    }
    if (fast == null && vids.isNotEmpty && audio == null) {
      kids.add(
        row(
          Icons.videocam_rounded,
          'فيديو ${vids.last.label} (بدون صوت)',
          'شغّل الفيديو لالتقاط الصوت أولًا',
          () => nameThen(context, vids.last),
        ),
      );
    }
    for (final StreamOpt o in cap.files.take(2)) {
      kids.add(
        row(
          Icons.movie_rounded,
          'وسائط ${o.container.toUpperCase()}',
          o.bytes > 0 ? fSize(o.bytes) : 'الحجم يُحدد عند التنزيل',
          () => nameThen(context, o),
        ),
      );
    }
    if (audio != null) {
      kids.add(
        row(
          Icons.graphic_eq_rounded,
          'تحميل صوت فقط',
          audio.label,
          () => nameThen(context, audio),
        ),
      );
    }
    if (small != null && (audio == null || small.url != audio.url)) {
      kids.add(
        row(
          Icons.compress_rounded,
          'صوت (حجم صغير)',
          small.label,
          () => nameThen(context, small),
        ),
      );
    }
    kids.add(
      row(
        Icons.more_horiz_rounded,
        'المزيد من الجودات',
        '${cap.opts.length} رابط مُلتقط',
        () {
          nav.pop();
          final NavigatorState? root = navKey.currentState;
          if (root == null) return;
          sheet<void>(root.context, (_) => QualitiesSheet(cap));
        },
      ),
    );
    kids.add(const SizedBox(height: 6));
    kids.add(
      TextButton(
        onPressed: () => nav.pop(),
        child: const Text(
          'إلغاء',
          style: TextStyle(
            color: C.blue,
            fontWeight: FontWeight.w900,
            fontSize: 14,
          ),
        ),
      ),
    );

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: kids,
    );
  }
}

class QualitiesSheet extends StatefulWidget {
  final Capture cap;
  const QualitiesSheet(this.cap, {super.key});
  @override
  State<QualitiesSheet> createState() => _QualitiesSheetState();
}

class _QualitiesSheetState extends State<QualitiesSheet> {
  final Map<String, Probe> probed = <String, Probe>{};
  final Set<String> loading = <String>{};
  final Map<String, String> errs = <String, String>{};

  Future<void> doProbe(StreamOpt o) async {
    if (!mounted) return;
    setState(() {
      loading.add(o.url);
      errs.remove(o.url);
    });
    try {
      final Probe p = await store.probe(o.url, widget.cap.page);
      if (!mounted) return;
      setState(() {
        probed[o.url] = p;
        loading.remove(o.url);
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        loading.remove(o.url);
        errs[o.url] = errText(e);
      });
    }
  }

  StreamOpt eff(StreamOpt o) {
    final Probe? p = probed[o.url];
    if (p == null) return o;
    return o.copy(
      bytes: p.bytes > 0 ? p.bytes : o.bytes,
      container: p.container.isEmpty ? o.container : p.container,
    );
  }

  Future<void> grab(NavigatorState nav, StreamOpt o, {StreamOpt? audio}) async {
    final StreamOpt e = eff(o);
    nav.pop();
    try {
      await store.start(e, widget.cap, widget.cap.title, audio: audio);
    } catch (err) {
      snack(errText(err), ic: Icons.error_rounded, col: C.red);
    }
  }

  Widget tile(
    NavigatorState nav,
    StreamOpt raw,
    IconData ic,
    List<Color> cs,
    VoidCallback onTap,
  ) {
    final StreamOpt o = eff(raw);
    final bool busy = loading.contains(o.url);
    final String? err = errs[o.url];
    final bool merged = o.isVideo && widget.cap.bestAudio != null;
    final List<String> bits = <String>[];
    if (o.itag > 0) bits.add('itag ${o.itag}');
    bits.add(o.container.toUpperCase());
    bits.add(o.bytes > 0 ? fSize(o.bytes) : 'الحجم غير معروف');
    if (merged) bits.add('+ صوت');
    if (o.isVideo && !merged) bits.add('بدون صوت');

    final Widget probeBtn = GestureDetector(
      onTap: busy ? null : () => doProbe(raw),
      child: Container(
        width: 42,
        height: 30,
        margin: const EdgeInsets.only(left: 6),
        decoration: dec(color: op(C.cyan, .12), r: 9, bc: op(C.cyan, .4)),
        alignment: Alignment.center,
        child: busy
            ? SizedBox(
                width: 13,
                height: 13,
                child: CircularProgressIndicator(strokeWidth: 2, color: C.cyan),
              )
            : Text(
                'فحص',
                style: TextStyle(
                  color: C.cyan,
                  fontSize: 10.5,
                  fontWeight: FontWeight.w900,
                ),
              ),
      ),
    );

    final List<Widget> colKids = <Widget>[
      Text(
        o.label,
        style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13),
      ),
      const SizedBox(height: 2),
      Text(bits.join(' · '), style: TextStyle(color: C.dim, fontSize: 10)),
    ];
    if (err != null) {
      colKids.add(const SizedBox(height: 3));
      colKids.add(
        Text(err, style: const TextStyle(color: C.red, fontSize: 10)),
      );
    }

    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Material(
        color: C.surface,
        borderRadius: BorderRadius.circular(12),
        child: InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: onTap,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
            decoration: dec(color: C.surface, r: 12),
            child: Row(
              children: <Widget>[
                Icon(ic, color: cs.first, size: 21),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: colKids,
                  ),
                ),
                probeBtn,
                cBtn(Icons.download_rounded, cs, 30, onTap),
              ],
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final NavigatorState nav = Navigator.of(context);
    final Capture cap = widget.cap;
    final StreamOpt? a = cap.bestAudio;
    final List<Widget> kids = <Widget>[
      Text(
        cap.title,
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
        style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w900),
      ),
      const SizedBox(height: 12),
    ];
    if (cap.ready.isNotEmpty) kids.add(sec('✅ صورة + صوت جاهزان'));
    for (final StreamOpt o in cap.ready) {
      kids.add(
        tile(nav, o, Icons.videocam_rounded, C.turbo, () => grab(nav, o)),
      );
    }
    if (cap.videos.isNotEmpty) kids.add(sec('🎬 فيديو + صوت (دمج تلقائي)'));
    if (cap.videos.isNotEmpty && a == null) {
      kids.add(
        Container(
          padding: const EdgeInsets.all(10),
          margin: const EdgeInsets.only(bottom: 8),
          decoration: dec(color: op(C.amber, .1), r: 11, bc: op(C.amber, .4)),
          child: Row(
            children: <Widget>[
              Icon(Icons.warning_amber_rounded, color: C.amber, size: 18),
              SizedBox(width: 8),
              Expanded(
                child: Text(
                  'لم يُلتقط مسار صوت — شغّل الفيديو حتى يبدأ الصوت ثم أعد المحاولة.',
                  style: TextStyle(color: C.text, fontSize: 11, height: 1.6),
                ),
              ),
            ],
          ),
        ),
      );
    }
    for (final StreamOpt o in cap.videos) {
      kids.add(
        tile(
          nav,
          o,
          Icons.merge_type_rounded,
          C.ocean,
          () => grab(nav, o, audio: a),
        ),
      );
    }
    if (cap.files.isNotEmpty) kids.add(sec('📦 وسائط مباشرة'));
    for (final StreamOpt o in cap.files) {
      kids.add(tile(nav, o, Icons.movie_rounded, C.ocean, () => grab(nav, o)));
    }
    if (cap.audios.isNotEmpty) kids.add(sec('🎵 صوت فقط'));
    for (final StreamOpt o in cap.audios) {
      kids.add(
        tile(nav, o, Icons.graphic_eq_rounded, C.grape, () => grab(nav, o)),
      );
    }
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: kids,
    );
  }
}

// ══════════════════ المصادر ══════════════════

class SourcesTab extends StatelessWidget {
  const SourcesTab({super.key});

  @override
  Widget build(BuildContext context) {
    return Navigator(
      key: sourcesNav,
      onGenerateRoute: (_) =>
          MaterialPageRoute<void>(builder: (_) => const SourcesPage()),
    );
  }
}

class SourcesPage extends StatefulWidget {
  const SourcesPage({super.key});
  @override
  State<SourcesPage> createState() => _SourcesPageState();
}

class _SourcesPageState extends State<SourcesPage> {
  final TextEditingController q = TextEditingController();
  final PageController pc = PageController();
  int page = 0;
  Timer? auto;

  @override
  void initState() {
    super.initState();
    auto = Timer.periodic(const Duration(seconds: 4), (_) {
      if (!mounted || !pc.hasClients) return;
      pc.animateToPage(
        (page + 1) % kPromos.length,
        duration: const Duration(milliseconds: 450),
        curve: Curves.easeOut,
      );
    });
  }

  @override
  void dispose() {
    auto?.cancel();
    pc.dispose();
    q.dispose();
    super.dispose();
  }

  void open(String url) {
    Navigator.of(context)
        .push(MaterialPageRoute<void>(builder: (_) => BrowserHost(url)));
  }

  void go() {
    final String t = q.text.trim();
    if (t.isEmpty) {
      snack('اكتب كلمة أو الصق رابطًا', ic: Icons.search_rounded, col: C.amber);
      return;
    }
    final bool hasWebScheme = RegExp(
      r'^https?://',
      caseSensitive: false,
    ).hasMatch(t);
    final bool looksLikeUrl = RegExp(
      r'^(?:[\w-]+\.)+[a-zA-Z]{2,}(?::\d+)?(?:[/?#].*)?$',
    ).hasMatch(t);
    if (hasWebScheme || looksLikeUrl) {
      final String url = hasWebScheme ? t : 'https://$t';
      if (RegExp(
        r'\.(mp4|m4a|webm|mov|m4v|mp3)(\?|$)',
        caseSensitive: false,
      ).hasMatch(url)) {
        unawaited(
          store.direct(url, 'وسائط ${DateTime.now().millisecondsSinceEpoch}'),
        );
        return;
      }
      if (url.toLowerCase().contains('.m3u8')) {
        unawaited(
          store.hlsTask(
            url,
            'بث ${DateTime.now().millisecondsSinceEpoch}',
            null,
          ),
        );
        return;
      }
      if (!mounted) return;
      open(url);
    } else {
      if (!mounted) return;
      open('https://www.google.com/search?q=${Uri.encodeComponent(t)}');
    }
  }

  Future<void> pasteGo() async {
    final ClipboardData? d = await Clipboard.getData('text/plain');
    final String t = d?.text?.trim() ?? '';
    if (!mounted) return;
    if (t.isEmpty) {
      snack(
        'الحافظة فارغة — انسخ رابط الفيديو',
        ic: Icons.content_paste_rounded,
        col: C.amber,
      );
      return;
    }
    q.text = t;
    go();
  }

  Widget promo(int i) {
    final List<String> p = kPromos[i];
    final List<List<Color>> pal = <List<Color>>[
      <Color>[Color(0xFF16A34A), Color(0xFF0E9FB4), Color(0xFF2E7BFF)],
      <Color>[Color(0xFF7C3AED), Color(0xFFDB2777)],
      <Color>[Color(0xFF0E9FB4), Color(0xFF2E7BFF)],
    ];
    return Container(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          colors: pal[i % pal.length],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
      ),
      child: Stack(
        children: <Widget>[
          Positioned(
            right: -30,
            top: -30,
            child: Container(
              width: 140,
              height: 140,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: op(Colors.white, .12),
              ),
            ),
          ),
          Positioned(
            left: -20,
            bottom: -40,
            child: Container(
              width: 120,
              height: 120,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: op(Colors.black, .18),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Row(
                  children: <Widget>[
                    Container(
                      width: 44,
                      height: 44,
                      decoration: BoxDecoration(
                        color: op(Colors.black, .3),
                        borderRadius: BorderRadius.circular(13),
                      ),
                      child: const Icon(
                        Icons.bolt_rounded,
                        color: Colors.white,
                        size: 24,
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        p[0],
                        style: const TextStyle(
                          fontSize: 17,
                          fontWeight: FontWeight.w900,
                          color: Colors.white,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Text(
                  p[1],
                  maxLines: 2,
                  style: const TextStyle(
                    fontSize: 12,
                    color: Colors.white,
                    height: 1.6,
                  ),
                ),
                const Spacer(),
                GestureDetector(
                  onTap: () => tabIdx.value = 1,
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 18,
                      vertical: 8,
                    ),
                    decoration: BoxDecoration(
                      color: op(Colors.black, .45),
                      borderRadius: BorderRadius.circular(20),
                      border: Border.all(color: op(Colors.white, .3)),
                    ),
                    child: Text(
                      p[2],
                      style: const TextStyle(
                        color: Colors.white,
                        fontWeight: FontWeight.w900,
                        fontSize: 12,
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

  Widget bigBtn(String t, IconData i, List<Color> cs, VoidCallback onTap) {
    return Expanded(
      child: GestureDetector(
        onTap: onTap,
        behavior: HitTestBehavior.opaque,
        child: Container(
          height: 52,
          decoration: dec(color: C.card, r: 13),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: <Widget>[
              Text(
                t,
                style: const TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w900,
                ),
              ),
              const SizedBox(width: 10),
              Container(
                width: 30,
                height: 30,
                decoration: BoxDecoration(
                  gradient: grad(cs),
                  borderRadius: BorderRadius.circular(9),
                ),
                child: Icon(i, color: Colors.white, size: 19),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget sourceRow(Source s) {
    return InkWell(
      onTap: () => open(s.url),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
        child: Row(
          children: <Widget>[
            Icon(Icons.chevron_left_rounded, color: C.cyan, size: 20),
            const Spacer(),
            Text(
              s.name,
              style: const TextStyle(
                fontSize: 13.5,
                fontWeight: FontWeight.w800,
              ),
            ),
            const SizedBox(width: 10),
            Container(
              width: 32,
              height: 32,
              decoration: BoxDecoration(
                gradient: grad(s.cs),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Icon(s.icon, color: Colors.white, size: 19),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final List<Widget> dots = <Widget>[];
    for (int i = 0; i < kPromos.length; i++) {
      dots.add(
        AnimatedContainer(
          duration: const Duration(milliseconds: 250),
          margin: const EdgeInsets.symmetric(horizontal: 3),
          width: i == page ? 16 : 6,
          height: 6,
          decoration: BoxDecoration(
            color: i == page ? C.cyan : C.line,
            borderRadius: BorderRadius.circular(9),
          ),
        ),
      );
    }

    final List<Widget> srcKids = <Widget>[];
    for (int i = 0; i < kSources.length; i++) {
      srcKids.add(sourceRow(kSources[i]));
      if (i != kSources.length - 1)
        srcKids.add(Divider(height: 1, color: C.line));
    }

    return SafeArea(
      bottom: false,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(14, 6, 14, 130),
        children: <Widget>[
          Row(
            children: <Widget>[
              GestureDetector(
                onTap: () {
                  unawaited(
                    Clipboard.setData(
                      ClipboardData(
                        text: 'KM2 MUSIC — مقاطعك المفضلة في مكان واحد.',
                      ),
                    ),
                  );
                  snack(
                    'نُسخ نص المشاركة',
                    ic: Icons.ios_share_rounded,
                    col: C.cyan,
                  );
                },
                child: const Row(
                  children: <Widget>[
                    Icon(Icons.ios_share_rounded, color: C.blue, size: 19),
                    SizedBox(width: 5),
                    Text(
                      'مشاركة',
                      style: TextStyle(
                        color: C.blue,
                        fontSize: 12.5,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ],
                ),
              ),
              const Spacer(),
              const WaveLogo(size: 44),
              const Spacer(),
              GestureDetector(
                onTap: () => sheet<void>(context, (_) => const HelpSheet()),
                child: const Row(
                  children: <Widget>[
                    Text(
                      'المساعدة',
                      style: TextStyle(
                        color: C.blue,
                        fontSize: 12.5,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    SizedBox(width: 5),
                    Icon(Icons.info_outline_rounded, color: C.blue, size: 19),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          SizedBox(
            height: 168,
            child: ClipRRect(
              borderRadius: BorderRadius.circular(16),
              child: PageView.builder(
                controller: pc,
                itemCount: kPromos.length,
                onPageChanged: (int i) {
                  if (mounted) setState(() => page = i);
                },
                itemBuilder: (_, int i) => promo(i),
              ),
            ),
          ),
          const SizedBox(height: 8),
          Row(mainAxisAlignment: MainAxisAlignment.center, children: dots),
          const SizedBox(height: 14),
          Row(
            children: <Widget>[
              GestureDetector(
                onTap: pasteGo,
                child: Container(
                  width: 42,
                  height: 42,
                  decoration: dec(color: C.card, r: 12),
                  child: Icon(
                    Icons.content_paste_go_rounded,
                    color: C.cyan,
                    size: 20,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Container(
                  height: 42,
                  decoration: dec(color: C.card, r: 12),
                  child: TextField(
                    controller: q,
                    onSubmitted: (_) => go(),
                    textInputAction: TextInputAction.search,
                    style: const TextStyle(fontSize: 13),
                    decoration: InputDecoration(
                      hintText: 'الصق رابط فيديو أو أدخله مباشرة',
                      hintStyle: TextStyle(color: C.dim, fontSize: 12.5),
                      suffixIcon: Icon(
                        Icons.search_rounded,
                        color: C.dim,
                        size: 20,
                      ),
                      border: InputBorder.none,
                      contentPadding: EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 12,
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Row(
            children: <Widget>[
              bigBtn('يوتيوب', Icons.play_arrow_rounded, const <Color>[
                Color(0xFFFF0033),
                Color(0xFFB3001B),
              ], () => open('https://m.youtube.com')),
              const SizedBox(width: 10),
              bigBtn('ريلز إنستا', Icons.camera_alt_rounded, const <Color>[
                Color(0xFFFF7A18),
                Color(0xFFE23A4E),
              ], () => open('https://www.instagram.com/reels/')),
            ],
          ),
          const SizedBox(height: 14),
          Container(
            decoration: dec(color: C.surface, r: 14),
            child: Column(children: srcKids),
          ),
        ],
      ),
    );
  }
}

class HelpSheet extends StatelessWidget {
  const HelpSheet({super.key});

  Widget step(String n, String t, String s) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Container(
            width: 26,
            height: 26,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              gradient: grad(C.wave),
              shape: BoxShape.circle,
            ),
            child: Text(
              n,
              style: const TextStyle(
                color: Colors.black,
                fontWeight: FontWeight.w900,
                fontSize: 12,
              ),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  t,
                  style: const TextStyle(
                    fontWeight: FontWeight.w900,
                    fontSize: 13,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  s,
                  style: TextStyle(color: C.dim, fontSize: 11.5, height: 1.7),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final NavigatorState nav = Navigator.of(context);
    final List<Widget> kids = <Widget>[
      Row(
        children: <Widget>[
          Icon(Icons.help_outline_rounded, color: C.cyan, size: 22),
          SizedBox(width: 8),
          Text(
            'كيف تستخدم KM2 MUSIC',
            style: TextStyle(fontSize: 16, fontWeight: FontWeight.w900),
          ),
        ],
      ),
      const SizedBox(height: 14),
      step('١', 'افتح الفيديو', 'من المصادر، أو الصق الرابط.'),
      step('٢', 'اضغط زر التحميل', 'اختر الجودة واكتب اسم الملف.'),
      step('٣', 'تابع التنزيل', 'يستمر في الخلفية ويصلك إشعار.'),
      step('٤', 'شغّل', 'من المكتبة، واضغط رجوع ليبقى المشغّل المصغّر.'),
      const SizedBox(height: 12),
      gBtn('فهمت', Icons.check_rounded, () => nav.pop()),
    ];
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: kids,
    );
  }
}

// ══════════════════ التنزيلات ══════════════════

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
          final bool anyRun = a.any(
            (Task t) => t.running || t.state == TS.queued,
          );
          final bool anyPause = a.any((Task t) => t.state == TS.pause);
          final List<Widget> head = <Widget>[
            const Text(
              'التنزيلات',
              style: TextStyle(fontSize: 22, fontWeight: FontWeight.w900),
            ),
            const Spacer(),
          ];
          if (store.speedSum > 0)
            head.add(chip('⚡ ${fSpeed(store.speedSum)}', C.lime));
          if (anyRun) {
            head.add(
              IconButton(
                onPressed: store.pauseAll,
                visualDensity: VisualDensity.compact,
                icon: const Icon(
                  Icons.pause_circle_outline_rounded,
                  color: C.amber,
                ),
              ),
            );
          } else if (anyPause) {
            head.add(
              IconButton(
                onPressed: store.resumeAll,
                visualDensity: VisualDensity.compact,
                icon: const Icon(
                  Icons.play_circle_outline_rounded,
                  color: C.green,
                ),
              ),
            );
          }
          return Column(
            children: <Widget>[
              Padding(
                padding: const EdgeInsets.fromLTRB(14, 12, 14, 6),
                child: Row(children: head),
              ),
              Expanded(
                child: a.isEmpty
                    ? empty(
                        Icons.download_for_offline_rounded,
                        'لا تنزيلات نشطة',
                        'افتح المصادر → شغّل الفيديو → نزّل.',
                        act: 'المصادر',
                        onAct: () => tabIdx.value = 0,
                      )
                    : ListView.builder(
                        padding: const EdgeInsets.fromLTRB(14, 10, 14, 130),
                        itemCount: a.length,
                        itemBuilder: (_, int k) => TaskCard(a[k]),
                      ),
              ),
            ],
          );
        },
      ),
    );
  }
}

class ConnStrip extends StatelessWidget {
  final List<Conn> conns, aConns;
  const ConnStrip({super.key, required this.conns, required this.aConns});

  @override
  Widget build(BuildContext context) {
    final List<Widget> bars = <Widget>[];
    for (final Conn c in conns) {
      bars.add(
        Expanded(
          child: Padding(
            padding: const EdgeInsets.only(left: 2),
            child: bar(c.len > 0 ? c.done / c.len : 0, cs: C.turbo, h: 3),
          ),
        ),
      );
    }
    for (final Conn c in aConns) {
      bars.add(
        Expanded(
          child: Padding(
            padding: const EdgeInsets.only(left: 2),
            child: bar(c.len > 0 ? c.done / c.len : 0, cs: C.grape, h: 3),
          ),
        ),
      );
    }
    if (bars.isEmpty) return const SizedBox.shrink();
    return Directionality(
      textDirection: TextDirection.ltr,
      child: Row(children: bars),
    );
  }
}

class TaskCard extends StatelessWidget {
  final Task t;
  const TaskCard(this.t, {super.key});

  @override
  Widget build(BuildContext context) {
    final bool busy = t.merging || t.assembling;
    final String label = busy
        ? t.stage
        : (t.running
              ? 'جارٍ'
              : (t.state == TS.fail
                    ? 'فشل'
                    : (t.state == TS.queued ? 'بالانتظار' : 'متوقف')));
    final Color col = busy
        ? C.violet
        : (t.state == TS.fail ? C.red : (t.running ? C.lime : C.amber));
    final List<Widget> chipKids = <Widget>[
      chip(t.quality, C.violet),
      chip(label, col),
    ];
    if (t.running && t.liveConns > 0)
      chipKids.add(chip('${t.liveConns} اتصال', C.cyan));
    if (t.merge) chipKids.add(chip('دمج', C.blue));
    if (t.silent) chipKids.add(chip('بدون صوت', C.amber));

    final List<Widget> actions = <Widget>[];
    if (t.state == TS.fail) {
      actions.add(
        GestureDetector(
          onTap: () => store.resume(t),
          child: Icon(Icons.refresh_rounded, color: C.cyan, size: 20),
        ),
      );
    } else if (!busy) {
      final bool act = t.running || t.state == TS.queued;
      actions.add(
        GestureDetector(
          onTap: () => act ? store.pause(t) : store.resume(t),
          child: Icon(
            act
                ? Icons.pause_circle_filled_rounded
                : Icons.play_circle_fill_rounded,
            color: C.amber,
            size: 26,
          ),
        ),
      );
    }
    actions.add(const SizedBox(width: 4));
    actions.add(
      GestureDetector(
        onTap: () => store.cancel(t),
        child: const Icon(Icons.close_rounded, color: C.red, size: 20),
      ),
    );

    String stats;
    if (busy) {
      stats = '${t.stage}…';
    } else {
      final String size =
          '${fSize(t.got)}${t.total > 0 ? ' / ${fSize(t.total)}' : ''}';
      stats = !t.hls && t.total <= 0 && t.ratio <= 0
          ? 'جارٍ التحميل… الحجم غير معروف'
          : t.hls
          ? '${t.pct}% • $size • ${t.segIndex}/${t.segCount}'
          : '${t.pct}% • $size';
    }

    final List<Widget> statRow = <Widget>[
      Expanded(
        child: Text(
          stats,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(color: C.dim, fontSize: 10.5),
        ),
      ),
    ];
    if (t.running && !busy) {
      statRow.add(
        Text(
          fSpeed(t.speed),
          style: const TextStyle(
            color: C.lime,
            fontSize: 10.5,
            fontWeight: FontWeight.w800,
          ),
        ),
      );
      if (t.left > 0) {
        statRow.add(
          Text('  •  ', style: TextStyle(color: C.dim, fontSize: 10.5)),
        );
        statRow.add(
          Text(
            fEta(t.speed, t.left),
            style: TextStyle(color: C.dim, fontSize: 10.5),
          ),
        );
      }
    } else if (t.state == TS.fail && t.error != null) {
      statRow.add(
        Flexible(
          child: Text(
            t.error!,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(color: C.red, fontSize: 10.5),
          ),
        ),
      );
    }

    final List<Widget> body = <Widget>[
      Row(
        children: <Widget>[
          thumbOf(t, w: 42, h: 42, r: 21),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  t.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                const SizedBox(height: 4),
                Wrap(spacing: 5, runSpacing: 3, children: chipKids),
              ],
            ),
          ),
          Row(mainAxisSize: MainAxisSize.min, children: actions),
        ],
      ),
      const SizedBox(height: 9),
    ];
    if (t.conns.length > 1 || t.aConns.length > 1) {
      body.add(ConnStrip(conns: t.conns, aConns: t.aConns));
      body.add(const SizedBox(height: 6));
    }
    body.add(
      bar(t.state == TS.fail ? 0 : t.frac, cs: busy ? C.ocean : C.turbo),
    );
    body.add(const SizedBox(height: 5));
    body.add(Row(children: statRow));

    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.all(11),
      decoration: dec(
        color: C.card,
        r: 15,
        bc: t.running ? op(C.cyan, .3) : null,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: body,
      ),
    );
  }
}

// ══════════════════ المكتبة ══════════════════

class LibraryPage extends StatefulWidget {
  const LibraryPage({super.key});
  @override
  State<LibraryPage> createState() => _LibraryPageState();
}

class _LibraryPageState extends State<LibraryPage> {
  String q = '';
  int sort = 0;
  String folderView = '';

  List<Task> view() {
    final List<Task> l = store.files
        .where(
          (Task t) =>
              t.folder == folderView &&
              (q.isEmpty || t.title.toLowerCase().contains(q.toLowerCase())),
        )
        .toList();
    if (sort == 1) {
      l.sort((Task a, Task b) => a.title.compareTo(b.title));
    } else if (sort == 2) {
      l.sort((Task a, Task b) => b.vTotal.compareTo(a.vTotal));
    } else {
      l.sort(
        (Task a, Task b) =>
            (b.finished ?? b.created).compareTo(a.finished ?? a.created),
      );
    }
    return l;
  }

  Future<String?> ask(String title, String hint, [String initial = '']) async {
    final NavigatorState nav = Navigator.of(context);
    final TextEditingController c = TextEditingController(text: initial);
    final String? n = await showDialog<String>(
      context: nav.context,
      builder: (BuildContext x) {
        return AlertDialog(
          title: Text(
            title,
            style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w900),
          ),
          content: TextField(
            controller: c,
            autofocus: true,
            decoration: InputDecoration(hintText: hint),
          ),
          actions: <Widget>[
            TextButton(
              onPressed: () => Navigator.pop(x),
              child: Text('إلغاء', style: TextStyle(color: C.dim)),
            ),
            TextButton(
              onPressed: () => Navigator.pop(x, c.text.trim()),
              child: Text(
                'حفظ',
                style: TextStyle(color: C.cyan, fontWeight: FontWeight.w900),
              ),
            ),
          ],
        );
      },
    );
    Future<void>.delayed(const Duration(milliseconds: 400), c.dispose);
    return n;
  }

  Widget act(IconData i, Color c, String l, VoidCallback onTap) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 7),
      child: Material(
        color: C.surface,
        borderRadius: BorderRadius.circular(12),
        child: InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: onTap,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 12),
            decoration: dec(color: C.surface, r: 12),
            child: Row(
              children: <Widget>[
                Icon(i, color: c, size: 19),
                const SizedBox(width: 11),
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

  void fileMenu(Task t) {
    sheet<void>(context, (BuildContext c) {
      final NavigatorState nav = Navigator.of(c);
      return Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(
            t.title,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 14),
          ),
          const SizedBox(height: 4),
          Text(
            '${fSize(t.vTotal)} • ${t.quality} • ${t.ext.toUpperCase()}',
            style: TextStyle(color: C.dim, fontSize: 11),
          ),
          const SizedBox(height: 12),
          act(Icons.play_arrow_rounded, C.green, 'تشغيل', () {
            nav.pop();
            openPlayer(t);
          }),
          if (!t.audio && (Platform.isAndroid || Platform.isIOS))
            act(Icons.save_alt_rounded, C.cyan, 'حفظ في الاستوديو', () {
              nav.pop();
              unawaited(saveToGallery(t));
            }),
          act(Icons.playlist_add_rounded, C.cyan, 'إضافة إلى قائمة', () {
            nav.pop();
            final NavigatorState? root = navKey.currentState;
            if (root != null) pickList(root, t);
          }),
          act(Icons.drive_file_move_rounded, C.blue, 'نقل إلى مجلد', () {
            nav.pop();
            final NavigatorState? root = navKey.currentState;
            if (root != null) pickFolder(root, t);
          }),
          act(
            Icons.drive_file_rename_outline_rounded,
            C.amber,
            'إعادة تسمية',
            () async {
              nav.pop();
              final String? n = await ask(
                'إعادة تسمية',
                'الاسم الجديد',
                t.title,
              );
              if (n != null && n.isNotEmpty) {
                final bool ok = await store.rename(t, n);
                snack(
                  ok ? 'تمت إعادة التسمية' : 'تعذرت',
                  ic: ok ? Icons.check_circle_rounded : Icons.error_rounded,
                  col: ok ? C.green : C.red,
                );
              }
            },
          ),
          if (t.ext == 'mp4')
            act(Icons.graphic_eq_rounded, C.cyan, 'استخراج الصوت', () {
              nav.pop();
              unawaited(store.extractAudio(t));
            }),
          act(Icons.open_in_new_rounded, C.violet, 'فتح بمشغل خارجي', () {
            nav.pop();
            unawaited(openExt(t.path));
          }),
          act(Icons.copy_rounded, C.dim, 'نسخ المسار', () {
            nav.pop();
            unawaited(Clipboard.setData(ClipboardData(text: t.path)));
            snack('نُسخ المسار', ic: Icons.copy_rounded, col: C.cyan);
          }),
          act(Icons.delete_outline_rounded, C.red, 'حذف', () {
            nav.pop();
            store.toTrash(t);
          }),
        ],
      );
    });
  }

  Future<void> saveToGallery(Task t) async {
    try {
      if (!await File(t.path).exists()) {
        throw FileSystemException('ملف الفيديو غير موجود', t.path);
      }
      await Gal.putVideo(t.path);
      snack(
        'تم حفظ الفيديو في الاستوديو',
        ic: Icons.check_circle_rounded,
        col: C.green,
      );
    } catch (error) {
      store.log('save to gallery: $error');
      snack(
        'تعذّر حفظ الفيديو في الاستوديو: ${errText(error)}',
        ic: Icons.error_rounded,
        col: C.red,
      );
    }
  }

  void pickFolder(NavigatorState root, Task t) {
    sheet<void>(root.context, (BuildContext c) {
      final NavigatorState nav = Navigator.of(c);
      final List<Widget> kids = <Widget>[
        const Text(
          'نقل إلى مجلد',
          style: TextStyle(fontSize: 15, fontWeight: FontWeight.w900),
        ),
        const SizedBox(height: 10),
        act(Icons.folder_off_rounded, C.dim, 'بدون مجلد', () {
          nav.pop();
          store.move(t, '');
        }),
      ];
      for (final String f in store.folders) {
        kids.add(
          act(Icons.folder_rounded, C.amber, f, () {
            nav.pop();
            store.move(t, f);
            snack('نُقل إلى $f', ic: Icons.folder_rounded, col: C.green);
          }),
        );
      }
      if (store.folders.isEmpty) {
        kids.add(
          Padding(
            padding: EdgeInsets.all(8),
            child: Text(
              'لا مجلدات — أنشئ واحدًا من «إنشاء مجلد».',
              style: TextStyle(color: C.dim, fontSize: 12),
            ),
          ),
        );
      }
      return Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: kids,
      );
    });
  }

  void pickList(NavigatorState root, Task t) {
    sheet<void>(root.context, (BuildContext c) {
      final NavigatorState nav = Navigator.of(c);
      final List<Widget> kids = <Widget>[
        const Text(
          'إضافة إلى قائمة',
          style: TextStyle(fontSize: 15, fontWeight: FontWeight.w900),
        ),
        const SizedBox(height: 10),
      ];
      for (final Playlist p in store.lists) {
        kids.add(
          act(Icons.queue_music_rounded, C.cyan, p.name, () {
            nav.pop();
            store.addToList(p, t);
          }),
        );
      }
      kids.add(
        act(Icons.add_rounded, C.green, 'قائمة جديدة', () async {
          nav.pop();
          final String? n = await ask('قائمة جديدة', 'اسم القائمة');
          if (n != null && n.isNotEmpty) {
            final Playlist p = store.newList(n);
            store.addToList(p, t);
          }
        }),
      );
      return Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: kids,
      );
    });
  }

  Widget toolW(IconData i, String t) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: dec(color: C.card, r: 11),
      child: Row(
        children: <Widget>[
          Icon(i, color: C.cyan, size: 17),
          const SizedBox(width: 6),
          Text(
            t,
            style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w800),
          ),
        ],
      ),
    );
  }

  Widget folderRow(
    String name,
    int count,
    VoidCallback onTap, {
    IconData icon = Icons.folder_rounded,
    Color color = C.blue,
  }) {
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 11, horizontal: 4),
        child: Row(
          children: <Widget>[
            Icon(Icons.more_horiz_rounded, color: C.dim, size: 18),
            const Spacer(),
            Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: <Widget>[
                Text(
                  name,
                  style: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                Text(
                  '$count ملف',
                  style: TextStyle(color: C.dim, fontSize: 10.5),
                ),
              ],
            ),
            const SizedBox(width: 10),
            Icon(icon, color: color, size: 24),
          ],
        ),
      ),
    );
  }

  Widget listRow(Playlist p) {
    final List<Task> items = store.listOf(p);
    return InkWell(
      onTap: () {
        sheet<void>(context, (BuildContext c) {
          final NavigatorState nav = Navigator.of(c);
          final List<Widget> kids = <Widget>[
            Text(
              p.name,
              style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w900),
            ),
            const SizedBox(height: 10),
          ];
          if (items.isEmpty)
            kids.add(
              Text(
                'القائمة فارغة.',
                style: TextStyle(color: C.dim, fontSize: 12),
              ),
            );
          for (final Task t in items) {
            kids.add(
              Padding(
                padding: const EdgeInsets.only(bottom: 7),
                child: Row(
                  children: <Widget>[
                    GestureDetector(
                      onTap: () => store.removeFromList(p, t),
                      child: Icon(
                        Icons.remove_circle_outline_rounded,
                        color: C.dim,
                        size: 17,
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: GestureDetector(
                        onTap: () {
                          nav.pop();
                          openPlayer(t);
                        },
                        child: Text(
                          t.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 12.5),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            );
          }
          kids.add(const SizedBox(height: 8));
          kids.add(
            gBtn('حذف القائمة', Icons.delete_outline_rounded, () {
              nav.pop();
              store.deleteList(p);
            }, cs: C.hot),
          );
          return Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: kids,
          );
        });
      },
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 11, horizontal: 4),
        child: Row(
          children: <Widget>[
            Icon(Icons.more_horiz_rounded, color: C.dim, size: 18),
            const Spacer(),
            Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: <Widget>[
                Text(
                  p.name,
                  style: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                Text(
                  '${items.length} ملف',
                  style: TextStyle(color: C.dim, fontSize: 10.5),
                ),
              ],
            ),
            const SizedBox(width: 10),
            Container(
              width: 26,
              height: 26,
              decoration: BoxDecoration(
                gradient: grad(C.wave),
                borderRadius: BorderRadius.circular(8),
              ),
              child: const Icon(
                Icons.queue_music_rounded,
                color: Colors.black,
                size: 16,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget fileRow(Task t) {
    final bool sel = store.selected.contains(t.id);
    final Widget lead = store.selectMode
        ? Padding(
            padding: const EdgeInsets.only(left: 6),
            child: Icon(
              sel ? Icons.check_circle_rounded : Icons.circle_outlined,
              color: sel ? C.cyan : C.dim,
              size: 19,
            ),
          )
        : GestureDetector(
            onTap: () => fileMenu(t),
            child: Icon(Icons.more_horiz_rounded, color: C.dim, size: 18),
          );
    final String meta = t.durSec > 0
        ? fDur(Duration(seconds: t.durSec))
        : t.quality;
    return InkWell(
      onTap: () => store.selectMode ? store.toggleSelect(t.id) : openPlayer(t),
      onLongPress: () => fileMenu(t),
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 9, horizontal: 4),
        decoration: BoxDecoration(
          border: Border(bottom: BorderSide(color: C.line)),
          color: sel ? op(C.cyan, .08) : null,
        ),
        child: Row(
          children: <Widget>[
            lead,
            const Spacer(),
            Flexible(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: <Widget>[
                  Text(
                    t.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    textAlign: TextAlign.right,
                    style: const TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    '${fDate(t.finished ?? t.created)}   $meta   ${fSize(t.vTotal)}',
                    style: TextStyle(color: C.dim, fontSize: 10),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 10),
            thumbOf(t),
          ],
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
          final List<Task> items = view();
          final List<Task> tr = store.trash;
          final List<Widget> tail = <Widget>[];
          if (store.selectMode) {
            tail.add(
              GestureDetector(
                onTap: store.selectAll,
                child: chip('الكل', C.cyan),
              ),
            );
            tail.add(const SizedBox(width: 6));
            tail.add(
              GestureDetector(
                onTap: store.selected.isEmpty ? null : store.bulkTrash,
                child: chip('حذف (${store.selected.length})', C.red),
              ),
            );
          }
          final List<Widget> list = <Widget>[];
          if (folderView.isEmpty) {
            list.add(sec('المجلدات'));
            for (final String f in store.folders) {
              final int n = store.files.where((Task t) => t.folder == f).length;
              list.add(folderRow(f, n, () => setState(() => folderView = f)));
            }
            list.add(
              folderRow(
                'الملفات المحذوفة',
                tr.length,
                () {
                  sheet<void>(context, (_) => TrashSheet(trash: tr));
                },
                icon: Icons.delete_outline_rounded,
                color: C.red,
              ),
            );
            if (store.lists.isNotEmpty) list.add(sec('القوائم'));
            for (final Playlist p in store.lists) {
              list.add(listRow(p));
            }
          }
          list.add(sec('الملفات (${items.length})'));
          if (items.isEmpty) {
            list.add(
              Padding(
                padding: const EdgeInsets.only(top: 30),
                child: empty(
                  Icons.music_video_rounded,
                  'لا ملفات هنا',
                  'حمّل من تبويب المصادر وستظهر هنا.',
                  act: 'المصادر',
                  onAct: () => tabIdx.value = 0,
                ),
              ),
            );
          } else {
            for (final Task t in items) {
              list.add(fileRow(t));
            }
          }
          return Column(
            children: <Widget>[
              Padding(
                padding: const EdgeInsets.fromLTRB(14, 12, 14, 6),
                child: Row(
                  children: <Widget>[
                    GestureDetector(
                      onTap: () => store.setSelectMode(!store.selectMode),
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 16,
                          vertical: 8,
                        ),
                        decoration: dec(
                          color: store.selectMode ? op(C.cyan, .16) : C.card,
                          r: 20,
                          bc: store.selectMode ? op(C.cyan, .5) : null,
                        ),
                        child: Text(
                          store.selectMode ? 'إلغاء' : 'تحديد',
                          style: const TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w900,
                          ),
                        ),
                      ),
                    ),
                    const Spacer(),
                    Text(
                      folderView.isEmpty ? 'المكتبة' : folderView,
                      style: const TextStyle(
                        fontSize: 17,
                        fontWeight: FontWeight.w900,
                      ),
                    ),
                    const Spacer(),
                    if (folderView.isNotEmpty)
                      GestureDetector(
                        onTap: () => setState(() => folderView = ''),
                        child: Icon(
                          Icons.arrow_forward_rounded,
                          color: C.cyan,
                          size: 22,
                        ),
                      )
                    else
                      const SizedBox(width: 22),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 14),
                child: Container(
                  height: 40,
                  decoration: dec(color: C.card, r: 12),
                  child: TextField(
                    onChanged: (String v) => setState(() => q = v),
                    style: const TextStyle(fontSize: 13),
                    decoration: InputDecoration(
                      hintText: 'البحث',
                      hintStyle: TextStyle(color: C.dim, fontSize: 12.5),
                      suffixIcon: Icon(
                        Icons.search_rounded,
                        color: C.dim,
                        size: 19,
                      ),
                      border: InputBorder.none,
                      contentPadding: EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 11,
                      ),
                    ),
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(14, 10, 14, 0),
                child: Row(
                  children: <Widget>[
                    GestureDetector(
                      onTap: () async {
                        final String? n = await ask('إنشاء مجلد', 'اسم المجلد');
                        if (n != null && n.isNotEmpty) {
                          store.addFolder(n);
                          snack(
                            'أُنشئ المجلد',
                            ic: Icons.create_new_folder_rounded,
                            col: C.green,
                          );
                        }
                      },
                      child: toolW(
                        Icons.create_new_folder_outlined,
                        'إنشاء مجلد',
                      ),
                    ),
                    const SizedBox(width: 10),
                    PopupMenuButton<int>(
                      initialValue: sort,
                      color: C.card,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                      onSelected: (int v) => setState(() => sort = v),
                      itemBuilder: (_) => const <PopupMenuEntry<int>>[
                        PopupMenuItem<int>(
                          value: 0,
                          child: Text('الأحدث', style: TextStyle(fontSize: 13)),
                        ),
                        PopupMenuItem<int>(
                          value: 1,
                          child: Text('الاسم', style: TextStyle(fontSize: 13)),
                        ),
                        PopupMenuItem<int>(
                          value: 2,
                          child: Text('الحجم', style: TextStyle(fontSize: 13)),
                        ),
                      ],
                      child: toolW(Icons.sort_rounded, 'ترتيب'),
                    ),
                    const Spacer(),
                    ...tail,
                  ],
                ),
              ),
              Expanded(
                child: ListView(
                  padding: const EdgeInsets.fromLTRB(14, 4, 14, 130),
                  children: list,
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

class TrashSheet extends StatelessWidget {
  final List<Task> trash;
  const TrashSheet({super.key, required this.trash});

  @override
  Widget build(BuildContext context) {
    final List<Widget> kids = <Widget>[
      const Text(
        'الملفات المحذوفة',
        style: TextStyle(fontSize: 15, fontWeight: FontWeight.w900),
      ),
      const SizedBox(height: 10),
    ];
    if (trash.isEmpty) {
      kids.add(
        Padding(
          padding: EdgeInsets.all(10),
          child: Text(
            'لا ملفات محذوفة.',
            style: TextStyle(color: C.dim, fontSize: 12),
          ),
        ),
      );
    }
    for (final Task t in trash) {
      kids.add(
        Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: Row(
            children: <Widget>[
              thumbOf(t, w: 38, h: 38, r: 19),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  t.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              GestureDetector(
                onTap: () {
                  store.restore(t);
                  snack(
                    'تمت الاستعادة',
                    ic: Icons.restore_from_trash_rounded,
                    col: C.green,
                  );
                },
                child: const Icon(
                  Icons.restore_from_trash_rounded,
                  color: C.green,
                  size: 20,
                ),
              ),
              const SizedBox(width: 10),
              GestureDetector(
                onTap: () => unawaited(store.purge(t)),
                child: const Icon(
                  Icons.delete_forever_rounded,
                  color: C.red,
                  size: 20,
                ),
              ),
            ],
          ),
        ),
      );
    }
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: kids,
    );
  }
}

// ══════════════════ المزيد ══════════════════

class MorePage extends StatelessWidget {
  const MorePage({super.key});

  Widget title(String t) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(6, 18, 6, 8),
      child: Text(
        t,
        style: TextStyle(
          color: C.dim,
          fontSize: 12,
          fontWeight: FontWeight.w900,
        ),
      ),
    );
  }

  Widget stat(IconData i, String l, String v, Color c) {
    return Expanded(
      child: Container(
        padding: const EdgeInsets.all(12),
        decoration: dec(color: C.card, r: 14, bc: op(c, .35)),
        child: Column(
          children: <Widget>[
            Icon(i, color: c, size: 20),
            const SizedBox(height: 4),
            Text(
              v,
              style: TextStyle(
                fontSize: 17,
                fontWeight: FontWeight.w900,
                color: c,
              ),
            ),
            const SizedBox(height: 2),
            Text(l, style: TextStyle(color: C.dim, fontSize: 10.5)),
          ],
        ),
      ),
    );
  }

  Widget row(IconData i, Color c, String t, String s, VoidCallback onTap) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Material(
        color: C.card,
        borderRadius: BorderRadius.circular(14),
        child: InkWell(
          borderRadius: BorderRadius.circular(14),
          onTap: onTap,
          child: Container(
            padding: const EdgeInsets.all(13),
            decoration: dec(color: C.card, r: 14),
            child: Row(
              children: <Widget>[
                Container(
                  width: 36,
                  height: 36,
                  decoration: BoxDecoration(
                    color: op(c, .14),
                    borderRadius: BorderRadius.circular(11),
                  ),
                  child: Icon(i, color: c, size: 19),
                ),
                const SizedBox(width: 11),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Text(
                        t,
                        style: const TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                      Text(
                        s,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(color: C.dim, fontSize: 10.5),
                      ),
                    ],
                  ),
                ),
                Icon(Icons.chevron_left_rounded, color: C.dim, size: 19),
              ],
            ),
          ),
        ),
      ),
    );
  }

  void _pickTheme(BuildContext context) {
    sheet<void>(context, (BuildContext x) {
      return Column(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          for (int m = 0; m < kThemeNames.length; m++)
            ListTile(
              title: Text(kThemeNames[m]),
              trailing: themeMode.value == m
                  ? Icon(Icons.check_rounded, color: C.cyan)
                  : null,
              onTap: () {
                Navigator.pop(x);
                themeMode.value = m;
                store.save();
              },
            ),
        ],
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      bottom: false,
      child: ListenableBuilder(
        listenable: store,
        builder: (_, __) {
          final int n = store.files.length;
          int size = 0;
          for (final Task t in store.files) {
            size += math.max(0, t.vTotal);
          }
          return ListView(
            padding: const EdgeInsets.fromLTRB(14, 10, 14, 130),
            children: <Widget>[
              Container(
                padding: const EdgeInsets.symmetric(vertical: 18),
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topRight,
                    end: Alignment.bottomLeft,
                    colors: <Color>[
                      op(const Color(0xFFD12BFF), .18),
                      op(const Color(0xFF1E8BFF), .18),
                    ],
                  ),
                  borderRadius: BorderRadius.circular(24),
                  border: Border.all(color: C.line),
                ),
                child: Column(
                  children: <Widget>[
                    const WaveLogo(size: 62),
                    const SizedBox(height: 10),
                    const Text(
                      'KM2 MUSIC',
                      style: TextStyle(
                        fontSize: 22,
                        fontWeight: FontWeight.w900,
                      ),
                    ),
                    const SizedBox(height: 6),
                    chip('الإصدار 19.8', C.cyan),
                  ],
                ),
              ),
              const SizedBox(height: 12),
              Row(
                children: <Widget>[
                  stat(Icons.folder_rounded, 'الملفات', '$n', C.cyan),
                  const SizedBox(width: 10),
                  stat(Icons.sd_storage_rounded, 'الحجم', fSize(size), C.green),
                  const SizedBox(width: 10),
                  stat(
                    Icons.queue_music_rounded,
                    'القوائم',
                    '${store.lists.length}',
                    C.violet,
                  ),
                ],
              ),
              title('الإعدادات'),
              row(
                C.dark ? Icons.dark_mode_rounded : Icons.light_mode_rounded,
                C.amber,
                'المظهر',
                kThemeNames[themeMode.value],
                () => _pickTheme(context),
              ),
              title('المعلومات'),
              row(
                Icons.help_outline_rounded,
                C.cyan,
                'المساعدة',
                'كيف تحمّل من كل مصدر',
                () {
                  sheet<void>(context, (_) => const HelpSheet());
                },
              ),
              ValueListenableBuilder<String>(
                valueListenable: laqtaQuota,
                builder: (_, String q, __) => row(
                  Icons.data_usage_rounded,
                  C.green,
                  'حصة RapidAPI',
                  q.isEmpty ? 'تظهر بعد أول تحميل من يوتيوب أو إنستغرام' : q,
                  () {},
                ),
              ),
              title('البيانات'),
              row(
                Icons.delete_sweep_rounded,
                C.red,
                'مسح كل الملفات',
                'حذف نهائي من الجهاز',
                () async {
                  final NavigatorState nav = Navigator.of(context);
                  final bool? ok = await showDialog<bool>(
                    context: nav.context,
                    builder: (BuildContext x) {
                      return AlertDialog(
                        title: const Text(
                          'مسح كل الملفات',
                          style: TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w900,
                          ),
                        ),
                        content: Text(
                          'سيُحذف كل ملفات المكتبة نهائيًا من الجهاز.',
                          style: TextStyle(color: C.dim, fontSize: 13),
                        ),
                        actions: <Widget>[
                          TextButton(
                            onPressed: () => Navigator.pop(x, false),
                            child: Text(
                              'إلغاء',
                              style: TextStyle(color: C.dim),
                            ),
                          ),
                          TextButton(
                            onPressed: () => Navigator.pop(x, true),
                            child: const Text(
                              'حذف',
                              style: TextStyle(
                                color: C.red,
                                fontWeight: FontWeight.w900,
                              ),
                            ),
                          ),
                        ],
                      );
                    },
                  );
                  if (ok == true) {
                    await store.clearAllFiles();
                    snack(
                      'مُسحت الملفات',
                      ic: Icons.delete_sweep_rounded,
                      col: C.amber,
                    );
                  }
                },
              ),
              const SizedBox(height: 28),
              Center(
                child: Text.rich(
                  TextSpan(
                    text: 'طُوّر بواسطة ',
                    style: TextStyle(color: C.dim, fontSize: 12),
                    children: <InlineSpan>[
                      TextSpan(
                        text: 'KASEM',
                        style: TextStyle(
                          color: C.cyan,
                          fontWeight: FontWeight.w900,
                          letterSpacing: 2,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

// ══════════════════ المشغّل ══════════════════

class PlayerPage extends StatefulWidget {
  final Task task;
  const PlayerPage({super.key, required this.task});
  @override
  State<PlayerPage> createState() => _PlayerPageState();
}

class _PlayerPageState extends State<PlayerPage> with WidgetsBindingObserver {
  static const MethodChannel _playbackChannel = MethodChannel(
    'download/background_playback',
  );

  VideoPlayerController? c;
  late Task currentTask;
  bool ready = false;
  bool failed = false;
  bool showUi = true;
  bool loop = false;
  bool fixing = true;
  double speed = 1;
  Timer? hide;
  String failMsg = '';
  String diag = '';
  String path = '';
  bool _appResumed = true;
  bool _playerWakelock = false;
  bool _wasPlaying = false;
  bool _playbackServiceActive = false;
  bool _changingTrack = false;
  DateTime _lastPlaybackUpdate = DateTime.fromMillisecondsSinceEpoch(0);
  bool? _lastPlaybackPlaying;
  Future<void> _playbackSync = Future<void>.value();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    currentTask = widget.task;
    path = currentTask.path;
    _playbackChannel.setMethodCallHandler(_handleRemoteAction);
    final MiniPlay? m = miniPlayer.value;
    if (m != null && m.task.id == currentTask.id) {
      c = m.controller..addListener(tick);
      ready = true;
      fixing = false;
      _playbackServiceActive = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        miniPlayer.value = null;
        schedule();
      });
    } else {
      unawaited(
        closeMini().then((_) {
          _playbackChannel.setMethodCallHandler(_handleRemoteAction);
          return prepare();
        }),
      );
    }
  }

  Future<void> _handleRemoteAction(MethodCall call) async {
    if (call.method != 'remoteAction') return;
    final Object? arguments = call.arguments;
    final String? action = arguments is String
        ? arguments
        : arguments is Map
        ? arguments['action'] as String?
        : null;
    if (action == null || !mounted) return;
    switch (action) {
      case 'play':
        if (!(c?.value.isPlaying ?? false)) await toggle();
        return;
      case 'pause':
        if (c?.value.isPlaying ?? false) await toggle();
        return;
      case 'toggle':
        await toggle();
        return;
      case 'next':
        await _changeTrack(1);
        return;
      case 'previous':
        await _changeTrack(-1);
        return;
      case 'seekTo':
        final Object? positionMs = arguments is Map
            ? arguments['positionMs']
            : null;
        if (positionMs is int) {
          await c?.seekTo(Duration(milliseconds: positionMs));
          schedule();
        }
        return;
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _appResumed = state == AppLifecycleState.resumed;
    _syncPlayerWakelock();
    if (!Platform.isIOS) return;
    if (state == AppLifecycleState.inactive) {
      _wasPlaying = c?.value.isPlaying ?? false;
    } else if (state == AppLifecycleState.paused && _wasPlaying) {
      // iOS يوقف الفيديو عند الخروج، فنعيد تشغيله
      Future<void>.delayed(const Duration(milliseconds: 300), () async {
        if (mounted && !_appResumed) await c?.play();
      });
    }
  }

  Future<void> prepare() async {
    if (!mounted) return;
    setState(() {
      fixing = true;
      failed = false;
      failMsg = '';
    });
    try {
      File f = File(path);
      if (!await f.exists()) {
        finishFail('الملف غير موجود على الجهاز', 'المسار: $path');
        return;
      }
      final int size = await f.length();
      if (size < 2048) {
        finishFail('الملف تالف أو غير مكتمل', 'الحجم: ${fSize(size)}');
        return;
      }
      final Uint8List hb = await headBytes(f, 16);
      final String real = sniffContainer(hb);
      final String hex = hb
          .take(8)
          .map((int b) => b.toRadixString(16).padLeft(2, '0'))
          .join(' ');
      if (real == 'frag') {
        finishFail(
          'بث مجزّأ بلا مقطع تهيئة',
          'الحاوية: fMP4 مجزّأ\nالبايتات: $hex\nالحجم: ${fSize(size)}',
        );
        return;
      }
      if (real != 'unknown' && real != currentTask.ext) {
        final int dot = path.lastIndexOf('.');
        final String base = dot > store.dir.length
            ? path.substring(store.dir.length + 1, dot)
            : safeName(currentTask.title);
        final String np = await uniq(store.dir, base, real);
        await f.rename(np);
        path = np;
        store.fixPath(currentTask, np, real);
        f = File(np);
      }
      final String d =
          'الحجم: ${fSize(size)}\nالحاوية: ${real == 'unknown' ? 'غير معروفة' : real}\nالبايتات: $hex';
      if (!mounted) return;
      setState(() => diag = d);
      await initController(f);
    } catch (e) {
      finishFail('تعذر قراءة الملف', errText(e));
    }
  }

  Future<void> initController(File f) async {
    try {
      final VideoPlayerController x = VideoPlayerController.file(
        f,
        videoPlayerOptions: VideoPlayerOptions(allowBackgroundPlayback: true),
      );
      c = x;
      await x.initialize().timeout(const Duration(seconds: 25));
      final AudioSession audioSession = await AudioSession.instance;
      await audioSession.configure(const AudioSessionConfiguration.music());
      await audioSession.setActive(true);
      if (!mounted) {
        unawaited(x.dispose());
        return;
      }
      x.addListener(tick);
      await x.setLooping(loop);
      await x.setPlaybackSpeed(speed);
      await x.play();
      _syncPlayerWakelock();
      unawaited(_syncPlaybackService(true, force: true));
      if (!mounted) return;
      setState(() {
        ready = true;
        fixing = false;
        failed = false;
      });
      schedule();
    } catch (e) {
      store.log('player: $e');
      final VideoPlayerController? old = c;
      c = null;
      unawaited(old?.dispose() ?? Future<void>.value());
      finishFail(
        'صيغة غير مدعومة في المشغّل الداخلي',
        '$diag\n\nافتحه بمشغل خارجي — يعمل عادةً.',
      );
    }
  }

  void finishFail(String msg, String d) {
    if (!mounted) return;
    if (_playbackServiceActive) unawaited(_stopPlaybackService());
    setState(() {
      fixing = false;
      failed = true;
      ready = false;
      failMsg = msg;
      diag = d;
    });
  }

  void tick() {
    if (!mounted) return;
    if (!loop && !_changingTrack && (c?.value.isCompleted ?? false)) {
      unawaited(_changeTrack(1));
      return;
    }
    _syncPlayerWakelock();
    unawaited(_syncPlaybackService(c?.value.isPlaying ?? false));
    setState(() {});
  }

  void _syncPlayerWakelock() {
    final bool shouldHold = _appResumed && (c?.value.isPlaying ?? false);
    if (_playerWakelock == shouldHold) return;
    _playerWakelock = shouldHold;
    unawaited(() async {
      try {
        if (shouldHold) {
          await WakelockPlus.enable();
        } else {
          await WakelockPlus.disable();
        }
      } catch (e) {
        store.log('player wakelock: $e');
      }
    }());
  }

  Future<void> _syncPlaybackService(bool playing, {bool force = false}) {
    if (!Platform.isAndroid && !Platform.isIOS) return Future<void>.value();
    final DateTime now = DateTime.now();
    if (!force &&
        _lastPlaybackPlaying == playing &&
        now.difference(_lastPlaybackUpdate) < const Duration(seconds: 1)) {
      return _playbackSync;
    }
    _lastPlaybackUpdate = now;
    _lastPlaybackPlaying = playing;
    final Map<String, Object> update = <String, Object>{
      'title': currentTask.title,
      'isPlaying': playing,
      'positionMs': c?.value.position.inMilliseconds ?? 0,
      'durationMs': c?.value.duration.inMilliseconds ?? 0,
    };
    _playbackSync = _playbackSync.then((_) async {
      try {
        if (!_playbackServiceActive) {
          await _playbackChannel.invokeMethod<void>(
            'playbackStart',
            <String, String>{'title': currentTask.title},
          );
          _playbackServiceActive = true;
        }
        await _playbackChannel.invokeMethod<void>('playbackUpdate', update);
      } catch (e) {
        _playbackServiceActive = false;
        store.log('background playback service: $e');
      }
    });
    return _playbackSync;
  }

  Future<void> _stopPlaybackService() {
    _lastPlaybackPlaying = null;
    _playbackServiceActive = false;
    _playbackSync = _playbackSync.then((_) async {
      try {
        await _playbackChannel.invokeMethod<void>('playbackStop');
      } catch (e) {
        store.log('stop background playback service: $e');
      }
    });
    return _playbackSync;
  }

  // الأغاني والفيديوهات في قائمة تشغيل واحدة
  List<Task> get _playableVideos => store.files;

  Future<void> _changeTrack(int direction) async {
    if (_changingTrack) return;
    final List<Task> videos = _playableVideos;
    if (videos.length < 2) return;
    final int index = videos.indexWhere(
      (Task task) => task.id == currentTask.id,
    );
    if (index < 0) return;
    final int nextIndex = (index + direction + videos.length) % videos.length;
    final Task next = videos[nextIndex];
    _changingTrack = true;
    try {
      final VideoPlayerController? old = c;
      c = null;
      old?.removeListener(tick);
      if (old != null) await old.dispose();
      if (!mounted) return;
      setState(() {
        currentTask = next;
        path = next.path;
        ready = false;
        failed = false;
        fixing = true;
        showUi = true;
        failMsg = '';
        diag = '';
      });
      await prepare();
    } finally {
      _changingTrack = false;
    }
  }

  Future<void> _exitPlayer() async {
    if (full) toggleFull();
    final VideoPlayerController? x = c;
    if (ready && x != null) {
      // نسلّم المشغّل للشريط المصغّر دون إيقافه
      x.removeListener(tick);
      c = null;
      _handedOff = true;
      miniPlayer.value = MiniPlay(x, currentTask);
      miniChannel.setMethodCallHandler((MethodCall call) async {
        await toggleMini();
      });
    }
    if (mounted) Navigator.of(context).pop();
  }

  bool _handedOff = false;
  Offset? _doubleTapAt;

  void _onDoubleTap() {
    final Offset? at = _doubleTapAt;
    if (at == null) return;
    seekBy(at.dx > MediaQuery.of(context).size.width / 2 ? 10 : -10);
  }

  void schedule() {
    hide?.cancel();
    if (currentTask.audio) return;
    hide = Timer(const Duration(seconds: 3), () {
      if (mounted && (c?.value.isPlaying ?? false))
        setState(() => showUi = false);
    });
  }

  Future<void> toggle() async {
    final VideoPlayerController? x = c;
    if (x == null) return;
    if (x.value.isPlaying) {
      await x.pause();
    } else {
      await x.play();
      schedule();
    }
    unawaited(_syncPlaybackService(x.value.isPlaying, force: true));
    if (mounted) setState(() {});
  }

  void seekBy(int sec) {
    final VideoPlayerController? x = c;
    if (x == null) return;
    unawaited(x.seekTo(x.value.position + Duration(seconds: sec)));
    schedule();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    hide?.cancel();
    if (_handedOff) {
      super.dispose();
      return;
    }
    _playbackChannel.setMethodCallHandler(null);
    if (_playbackServiceActive) unawaited(_stopPlaybackService());
    final VideoPlayerController? old = c;
    c = null;
    old?.removeListener(tick);
    unawaited(old?.dispose() ?? Future<void>.value());
    _playerWakelock = false;
    unawaited(WakelockPlus.disable());
    unawaited(() async {
      try {
        await (await AudioSession.instance).setActive(false);
      } catch (e) {
        store.log('audio session: $e');
      }
    }());
    super.dispose();
  }

  Widget loadingView() {
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          CircularProgressIndicator(color: C.cyan),
          const SizedBox(height: 16),
          Text(
            'جارٍ فحص الملف وتصحيح الصيغة…',
            style: TextStyle(color: C.dim, fontSize: 12.5),
          ),
        ],
      ),
    );
  }

  Widget failView() {
    final NavigatorState nav = Navigator.of(context);
    final List<Widget> kids = <Widget>[
      Container(
        width: 78,
        height: 78,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: op(C.amber, .14),
          border: Border.all(color: op(C.amber, .45)),
        ),
        child: const Icon(
          Icons.ondemand_video_rounded,
          color: C.amber,
          size: 38,
        ),
      ),
      const SizedBox(height: 16),
      Text(
        currentTask.title,
        textAlign: TextAlign.center,
        maxLines: 3,
        style: const TextStyle(
          fontWeight: FontWeight.w900,
          fontSize: 15,
          height: 1.5,
        ),
      ),
      const SizedBox(height: 10),
      Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        decoration: dec(color: op(C.red, .1), r: 11, bc: op(C.red, .4)),
        child: Text(
          failMsg,
          textAlign: TextAlign.center,
          style: const TextStyle(
            color: C.red,
            fontSize: 12,
            fontWeight: FontWeight.w800,
          ),
        ),
      ),
    ];
    if (diag.isNotEmpty) {
      kids.add(const SizedBox(height: 12));
      kids.add(
        Container(
          width: double.infinity,
          padding: const EdgeInsets.all(12),
          decoration: dec(color: C.card, r: 12),
          child: Directionality(
            textDirection: TextDirection.ltr,
            child: Text(
              diag,
              style: TextStyle(color: C.dim, fontSize: 10.5, height: 1.7),
            ),
          ),
        ),
      );
    }
    kids.add(const SizedBox(height: 18));
    kids.add(
      gBtn('فتح بمشغل خارجي', Icons.open_in_new_rounded, () => openExt(path)),
    );
    kids.add(const SizedBox(height: 8));
    kids.add(
      gBtn(
        'إعادة الفحص والمحاولة',
        Icons.refresh_rounded,
        () => unawaited(prepare()),
        cs: C.turbo,
      ),
    );
    kids.add(const SizedBox(height: 8));
    kids.add(
      Row(
        children: <Widget>[
          Expanded(
            child: TextButton(
              onPressed: () {
                unawaited(Clipboard.setData(ClipboardData(text: path)));
                snack('نُسخ المسار', ic: Icons.copy_rounded, col: C.cyan);
              },
              child: Text(
                'نسخ المسار',
                style: TextStyle(color: C.dim, fontSize: 12.5),
              ),
            ),
          ),
          Expanded(
            child: TextButton(
              onPressed: () {
                store.toTrash(currentTask);
                nav.pop();
              },
              child: const Text(
                'حذف الملف',
                style: TextStyle(color: C.red, fontSize: 12.5),
              ),
            ),
          ),
        ],
      ),
    );
    kids.add(
      TextButton(
        onPressed: () => nav.pop(),
        child: Text('رجوع', style: TextStyle(color: C.dim)),
      ),
    );
    return SafeArea(
      child: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: Column(mainAxisSize: MainAxisSize.min, children: kids),
        ),
      ),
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

  Widget topBar() {
    return Container(
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: <Color>[Colors.black87, Colors.transparent],
        ),
      ),
      child: SafeArea(
        bottom: false,
        child: Row(
          children: <Widget>[
            IconButton(
              onPressed: _exitPlayer,
              icon: const Icon(Icons.arrow_back_rounded, color: Colors.white),
            ),
            Expanded(
              child: Text(
                currentTask.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontWeight: FontWeight.w800,
                  fontSize: 14,
                ),
              ),
            ),
            IconButton(
              onPressed: () {
                setState(() => loop = !loop);
                c?.setLooping(loop);
              },
              icon: Icon(
                loop ? Icons.repeat_one_rounded : Icons.repeat_rounded,
                color: loop ? C.cyan : Colors.white,
              ),
            ),
            IconButton(
              onPressed: () => openExt(path),
              icon: const Icon(Icons.open_in_new_rounded, color: Colors.white),
            ),
          ],
        ),
      ),
    );
  }

  bool full = false;

  void toggleFull() {
    setState(() => full = !full);
    if (full) {
      SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
      SystemChrome.setPreferredOrientations(const <DeviceOrientation>[
        DeviceOrientation.landscapeLeft,
        DeviceOrientation.landscapeRight,
      ]);
    } else {
      SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
      SystemChrome.setPreferredOrientations(const <DeviceOrientation>[
        DeviceOrientation.portraitUp,
      ]);
    }
  }

  Widget centerControls() {
    final bool playing = c?.value.isPlaying ?? false;
    final bool canSwitchVideo = _playableVideos.length > 1;
    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: <Widget>[
        if (canSwitchVideo) ...<Widget>[
          seekBtn(Icons.skip_previous_rounded, () => _changeTrack(-1)),
          const SizedBox(width: 12),
        ],
        seekBtn(Icons.replay_10_rounded, () => seekBy(-10)),
        const SizedBox(width: 24),
        GestureDetector(
          onTap: toggle,
          child: Container(
            width: 66,
            height: 66,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              gradient: grad(C.wave),
              boxShadow: <BoxShadow>[
                BoxShadow(color: op(C.cyan, .5), blurRadius: 24),
              ],
            ),
            child: Icon(
              playing ? Icons.pause_rounded : Icons.play_arrow_rounded,
              color: Colors.black,
              size: 36,
            ),
          ),
        ),
        const SizedBox(width: 24),
        seekBtn(Icons.forward_10_rounded, () => seekBy(10)),
        if (canSwitchVideo) ...<Widget>[
          const SizedBox(width: 12),
          seekBtn(Icons.skip_next_rounded, () => _changeTrack(1)),
        ],
      ],
    );
  }

  Widget bottomBar(
    Duration pos,
    Duration dur,
    double posMs,
    double maxMs,
    bool audioOnly,
  ) {
    final SliderThemeData st = SliderTheme.of(context).copyWith(
      trackHeight: 4,
      activeTrackColor: C.cyan,
      inactiveTrackColor: Colors.white24,
      thumbColor: C.cyan,
      thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 7),
    );
    final List<Widget> rowKids = <Widget>[
      Text(
        '${fDur(pos)} / ${fDur(dur)}',
        style: const TextStyle(color: Colors.white70, fontSize: 11),
      ),
      const Spacer(),
    ];
    rowKids.add(
      PopupMenuButton<double>(
        initialValue: speed,
        color: C.card,
        onSelected: (double s) {
          if (!mounted) return;
          setState(() => speed = s);
          unawaited(c?.setPlaybackSpeed(s) ?? Future<void>.value());
        },
        itemBuilder: (_) {
          final List<PopupMenuEntry<double>> out = <PopupMenuEntry<double>>[];
          for (final double s in <double>[0.5, 1.0, 1.25, 1.5, 2.0]) {
            out.add(
              PopupMenuItem<double>(
                value: s,
                child: Text('${s}x', style: const TextStyle(fontSize: 13)),
              ),
            );
          }
          return out;
        },
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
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
    );
    return Container(
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.bottomCenter,
          end: Alignment.topCenter,
          colors: <Color>[Colors.black87, Colors.transparent],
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
              children: <Widget>[
                SliderTheme(
                  data: st,
                  child: Slider(
                    value: posMs,
                    max: maxMs,
                    onChanged: (double x) {
                      unawaited(
                        c?.seekTo(Duration(milliseconds: x.toInt())) ??
                            Future<void>.value(),
                      );
                      schedule();
                    },
                  ),
                ),
                Row(children: rowKids),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget audioStage() {
    return Container(
      decoration: const BoxDecoration(
        gradient: RadialGradient(
          radius: 1.1,
          colors: <Color>[Color(0xFF062A33), Colors.black],
        ),
      ),
      child: Align(
        alignment: const Alignment(0, -.4),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            const WaveLogo(size: 96),
            const SizedBox(height: 22),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 30),
              child: Text(
                currentTask.title,
                textAlign: TextAlign.center,
                maxLines: 2,
                style: const TextStyle(
                  fontWeight: FontWeight.w900,
                  fontSize: 15,
                  height: 1.6,
                ),
              ),
            ),
            const SizedBox(height: 6),
            Text(
              currentTask.quality,
              style: TextStyle(color: C.dim, fontSize: 11),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final VideoPlayerController? vc = c;
    final VideoPlayerValue? v = vc?.value;
    final Duration dur = v?.duration ?? Duration.zero;
    final Duration pos = v?.position ?? Duration.zero;
    final double maxMs = math.max(1, dur.inMilliseconds).toDouble();
    final double posMs = math.min(pos.inMilliseconds.toDouble(), maxMs);
    final bool audioOnly =
        currentTask.audio || (v != null && v.aspectRatio <= 0);
    final bool playing = v?.isPlaying ?? false;

    Widget body;
    if (fixing) {
      body = loadingView();
    } else if (failed) {
      body = failView();
    } else if (!ready || v == null) {
      body = Center(child: CircularProgressIndicator(color: C.cyan));
    } else {
      final List<Widget> overlay = <Widget>[topBar(), const Spacer()];
      // في الأغاني ننزل الأزرار حتى لا تغطي الشعار
      if (audioOnly) overlay.add(const Spacer(flex: 4));
      overlay.add(centerControls());
      overlay.add(const Spacer());
      overlay.add(bottomBar(pos, dur, posMs, maxMs, audioOnly));

      body = Stack(
        children: <Widget>[
          Center(
            child: audioOnly
                ? audioStage()
                : AspectRatio(
                    aspectRatio: v.aspectRatio,
                    child: VideoPlayer(vc!),
                  ),
          ),
          AnimatedOpacity(
            opacity: showUi ? 1 : 0,
            duration: const Duration(milliseconds: 250),
            child: IgnorePointer(
              ignoring: !showUi,
              child: Column(children: overlay),
            ),
          ),
        ],
      );
    }

    return Theme(
      data: ThemeData.dark(useMaterial3: true),
      child: PopScope<void>(
        canPop: !(Platform.isAndroid && playing),
        onPopInvokedWithResult: (bool didPop, Object? result) {
          if (!didPop && Platform.isAndroid && playing) {
            unawaited(_exitPlayer());
          }
        },
        child: Scaffold(
          backgroundColor: Colors.black,
          body: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onDoubleTapDown: (TapDownDetails d) =>
                _doubleTapAt = d.globalPosition,
            onDoubleTap: ready ? _onDoubleTap : null,
            onHorizontalDragEnd: ready
                ? (DragEndDetails d) {
                    final double speed = d.primaryVelocity ?? 0;
                    if (speed.abs() > 300) {
                      unawaited(_changeTrack(speed < 0 ? 1 : -1));
                    }
                  }
                : null,
            onTap: ready
                ? () {
                    setState(() => showUi = !showUi);
                    if (showUi) schedule();
                  }
                : null,
            child: body,
          ),
        ),
      ),
    );
  }
}
