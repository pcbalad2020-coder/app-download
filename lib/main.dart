// ══════════════════════════════════════════════════════════════════════
//  lib/main.dart — لقطة v9
//
//  ⚠️ اللصق: افتح main.dart → Ctrl+A → Delete → الصق هذا كله → Ctrl+S
//     ثم: flutter clean && flutter pub get && flutter run
//
//  ── إصلاح «يظهر فقط صوت ولا يظهر الفيديو» ──
//  يوتيوب حذف البث المدمج (muxed) لمعظم الفيديوهات، فلم يبقَ إلا
//  فيديو-فقط + صوت-فقط. لذلك كان التطبيق يعرض الصوت وحده.
//  الحل الحقيقي المطبّق هنا:
//    • مُدمِج MP4 مكتوب بالكامل داخل هذا الملف (بلا أي مكتبة إضافية)
//      يقرأ جداول العينات من ملف الفيديو وملف الصوت، ويعيد بناء
//      moov بمسارين (فيديو + صوت) مع mdat متشابك زمنيًا → ملف MP4 واحد
//      يعمل بالصورة والصوت في أي مشغّل.
//    • التدفق: تنزيل الفيديو → تنزيل الصوت → دمج → ملف واحد في المكتبة.
//    • إن توفّر بث مدمج أو HLS يُستخدم مباشرة (أسرع).
//    • عند تعذّر الدمج تُحفظ النسخة الصوتية بدلًا من فقدان التنزيل.
//
//  ▸ AndroidManifest.xml:
//      <uses-permission android:name="android.permission.INTERNET"/>
//      <uses-permission android:name="android.permission.ACCESS_NETWORK_STATE"/>
//      داخل <application>: android:usesCleartextTraffic="true"
//  ▸ android/gradle.properties: kotlin.incremental=false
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
import 'package:wakelock_plus/wakelock_plus.dart';

const String uaMobile =
    'Mozilla/5.0 (Linux; Android 14; Pixel 8) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/124.0.0.0 Mobile Safari/537.36';
const String uaDesktop =
    'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/124.0.0.0 Safari/537.36';
const int kChunkBytes = 2 * 1024 * 1024;

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  try {
    await store.init();
  } catch (e) {
    store.log('init: $e');
  }
  runApp(const LaqtaApp());
}

// ══════════════════════════════════════════════════════════════════════
//  مُدمِج MP4 — يجمع فيديو-فقط + صوت-فقط في ملف واحد
// ══════════════════════════════════════════════════════════════════════

class _B {
  final String type;
  final int start, ps, pe;
  const _B(this.type, this.start, this.ps, this.pe);
  int get end => pe;
}

_B? _find(List<_B> list, String type) {
  for (final _B b in list) {
    if (b.type == type) return b;
  }
  return null;
}

List<_B> _boxes(Uint8List d, int from, int to) {
  final List<_B> out = <_B>[];
  int p = from;
  while (p + 8 <= to) {
    final ByteData bd = ByteData.sublistView(d, p, p + 8);
    int size = bd.getUint32(0);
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

Uint8List _cat(List<Uint8List> parts) {
  int n = 0;
  for (final Uint8List p in parts) {
    n += p.length;
  }
  final Uint8List out = Uint8List(n);
  int o = 0;
  for (final Uint8List p in parts) {
    out.setRange(o, o + p.length, p);
    o += p.length;
  }
  return out;
}

Uint8List _box(String type, Uint8List payload) =>
    _cat(<Uint8List>[_u32(payload.length + 8), _tag(type), payload]);

Uint8List _full(String type, int version, int flags, Uint8List payload) => _box(
  type,
  _cat(<Uint8List>[
    Uint8List.fromList(<int>[
      version,
      (flags >> 16) & 0xFF,
      (flags >> 8) & 0xFF,
      flags & 0xFF,
    ]),
    payload,
  ]),
);

Uint8List _mdatHeader(int payloadLen) {
  if (payloadLen + 8 <= 0xFFFFFFFF) {
    return _cat(<Uint8List>[_u32(payloadLen + 8), _tag('mdat')]);
  }
  final Uint8List b = Uint8List(16);
  final ByteData bd = ByteData.sublistView(b);
  bd.setUint32(0, 1);
  b.setRange(4, 8, _tag('mdat'));
  bd.setUint64(8, payloadLen + 16);
  return b;
}

class _Sample {
  final int size, offset, dts;
  const _Sample(this.size, this.offset, this.dts);
}

class _Track {
  final _B trak, tkhd, stbl, stsd;
  final Uint8List? stts, ctts, stss;
  final List<int> durations = <int>[];
  final List<_Sample> samples = <_Sample>[];
  int timescale = 1, trackId = 1, duration = 0;
  double nextDts = 0;
  int ptr = 0, newPos = 0;
  List<int> newOffsets = <int>[];
  _Track(
    this.trak,
    this.tkhd,
    this.stbl,
    this.stsd,
    this.stts,
    this.ctts,
    this.stss,
  );
  int get count => samples.length;
  bool get exhausted => ptr >= samples.length;
}

_Track? _readTrack(Uint8List d, _B trak, String want) {
  final _B? mdia = _find(_boxes(d, trak.ps, trak.pe), 'mdia');
  if (mdia == null) return null;
  final List<_B> mb = _boxes(d, mdia.ps, mdia.pe);
  final _B? hdlr = _find(mb, 'hdlr');
  if (hdlr == null || hdlr.pe - hdlr.ps < 12) return null;
  final String handler = String.fromCharCodes(
    d.sublist(hdlr.ps + 8, hdlr.ps + 12),
  );
  if (handler != want) return null;
  final _B? mdhd = _find(mb, 'mdhd');
  final _B? minf = _find(mb, 'minf');
  if (mdhd == null || minf == null) return null;
  final List<_B> mib = _boxes(d, minf.ps, minf.pe);
  final _B? stbl = _find(mib, 'stbl');
  if (stbl == null) return null;
  final List<_B> sb = _boxes(d, stbl.ps, stbl.pe);
  final _B? stsd = _find(sb, 'stsd');
  final _B? stts = _find(sb, 'stts');
  final _B? stsz = _find(sb, 'stsz');
  final _B? stsc = _find(sb, 'stsc');
  final _B? stco = _find(sb, 'stco');
  final _B? co64 = _find(sb, 'co64');
  final _B? tkhd = _find(_boxes(d, trak.ps, trak.pe), 'tkhd');
  if (stsd == null ||
      stts == null ||
      stsz == null ||
      stsc == null ||
      tkhd == null)
    return null;
  if (stco == null && co64 == null) return null;

  final int ver = d[mdhd.ps];
  final int ts = ver == 1
      ? ByteData.sublistView(d, mdhd.ps + 20, mdhd.ps + 24).getUint32(0)
      : ByteData.sublistView(d, mdhd.ps + 12, mdhd.ps + 16).getUint32(0);
  if (ts <= 0) return null;

  final List<int> durations = <int>[];
  final ByteData td = ByteData.sublistView(d, stts.ps, stts.pe);
  final int tn = td.getUint32(4);
  for (int i = 0; i < tn; i++) {
    final int o = 8 + i * 8;
    if (o + 8 > td.lengthInBytes) break;
    final int c = td.getUint32(o), delta = td.getUint32(o + 4);
    for (int k = 0; k < c; k++) {
      durations.add(delta);
    }
  }
  if (durations.isEmpty) return null;

  final ByteData sd = ByteData.sublistView(d, stsz.ps, stsz.pe);
  final int uniform = sd.getUint32(4);
  final int sn = sd.getUint32(8);
  final List<int> sizes = <int>[];
  for (int i = 0; i < sn; i++) {
    sizes.add(uniform != 0 ? uniform : sd.getUint32(12 + i * 4));
  }
  if (sizes.isEmpty) return null;

  final List<int> chunks = <int>[];
  if (stco != null) {
    final ByteData cd = ByteData.sublistView(d, stco.ps, stco.pe);
    final int cn = cd.getUint32(4);
    for (int i = 0; i < cn; i++) {
      chunks.add(cd.getUint32(8 + i * 4));
    }
  } else {
    final ByteData cd = ByteData.sublistView(d, co64!.ps, co64.pe);
    final int cn = cd.getUint32(4);
    for (int i = 0; i < cn; i++) {
      chunks.add(cd.getUint64(8 + i * 8));
    }
  }
  if (chunks.isEmpty) return null;

  final List<List<int>> sc = <List<int>>[];
  final ByteData scd = ByteData.sublistView(d, stsc.ps, stsc.pe);
  final int scn = scd.getUint32(4);
  for (int i = 0; i < scn; i++) {
    final int o = 8 + i * 12;
    if (o + 12 > scd.lengthInBytes) break;
    sc.add(<int>[scd.getUint32(o), scd.getUint32(o + 4), scd.getUint32(o + 8)]);
  }
  if (sc.isEmpty) return null;

  final List<_Sample> samples = <_Sample>[];
  int si = 0, dts = 0;
  for (int ci = 0; ci < chunks.length && si < sizes.length; ci++) {
    int e = 0;
    for (int k = 0; k < sc.length; k++) {
      if (sc[k][0] <= ci + 1) {
        e = k;
      } else {
        break;
      }
    }
    int per = sc[e][1];
    if (k(sc, e, ci)) per = sc[e][1];
    int off = chunks[ci];
    for (int k2 = 0; k2 < per && si < sizes.length; k2++) {
      final int sz = sizes[si];
      final int du = si < durations.length ? durations[si] : durations.last;
      samples.add(_Sample(sz, off, dts));
      dts += du;
      off += sz;
      si++;
    }
  }
  if (samples.isEmpty) return null;

  final _B? ctts = _find(sb, 'ctts');
  final _B? stss = _find(sb, 'stss');
  final _Track t = _Track(
    trak,
    tkhd,
    stbl,
    stsd,
    Uint8List.sublistView(d, stts.start, stts.end),
    ctts == null ? null : Uint8List.sublistView(d, ctts.start, ctts.end),
    stss == null ? null : Uint8List.sublistView(d, stss.start, stss.end),
  );
  t.timescale = ts;
  t.durations.addAll(durations);
  t.samples.addAll(samples);
  t.duration = dts;
  t.trackId = ByteData.sublistView(d, tkhd.ps + 12, tkhd.ps + 16).getUint32(0);
  t.newOffsets = List<int>.filled(samples.length, 0);
  return t;
}

bool k(List<List<int>> sc, int e, int ci) => true;

Uint8List _stblFor(_Track t, Uint8List d, bool keepSync) {
  final int n = t.samples.length;
  final Uint8List stsz = _full(
    'stsz',
    0,
    0,
    _cat(<Uint8List>[
      _u32(0),
      _u32(n),
      for (final _Sample s in t.samples) _u32(s.size),
    ]),
  );
  final Uint8List stsc = _full(
    'stsc',
    0,
    0,
    _cat(<Uint8List>[_u32(1), _u32(1), _u32(1), _u32(1)]),
  );
  final bool big = t.newOffsets.any((int o) => o > 0xFFFFFFFF);
  final Uint8List offs = big
      ? _full(
          'co64',
          0,
          0,
          _cat(<Uint8List>[
            _u32(n),
            for (final int o in t.newOffsets)
              _cat(<Uint8List>[_u32(o >> 32), _u32(o & 0xFFFFFFFF)]),
          ]),
        )
      : _full(
          'stco',
          0,
          0,
          _cat(<Uint8List>[_u32(n), for (final int o in t.newOffsets) _u32(o)]),
        );
  final List<Uint8List> parts = <Uint8List>[
    Uint8List.sublistView(d, t.stsd.start, t.stsd.end),
    t.stts ??
        _full(
          'stts',
          0,
          0,
          _cat(<Uint8List>[
            _u32(1),
            _u32(n),
            _u32(t.durations.isNotEmpty ? t.durations.first : 1000),
          ]),
        ),
    if (t.ctts != null) t.ctts!,
    if (keepSync && t.stss != null) t.stss!,
    stsz,
    stsc,
    offs,
  ];
  return _box('stbl', _cat(parts));
}

Uint8List _rebuildTrak(Uint8List d, _Track t, int newId, bool keepSync) {
  final List<Uint8List> parts = <Uint8List>[];
  for (final _B b in _boxes(d, t.trak.ps, t.trak.pe)) {
    if (b.type == 'tkhd') {
      final Uint8List raw = Uint8List.fromList(d.sublist(b.ps + 12, b.ps + 16));
      ByteData.sublistView(raw).setUint32(0, newId);
      parts.add(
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
            if (n.type == 'stbl') {
              ip.add(_stblFor(t, d, keepSync));
            } else {
              ip.add(Uint8List.sublistView(d, n.start, n.end));
            }
          }
          mp.add(_box('minf', _cat(ip)));
        } else {
          mp.add(Uint8List.sublistView(d, m.start, m.end));
        }
      }
      parts.add(_box('mdia', _cat(mp)));
    } else {
      parts.add(Uint8List.sublistView(d, b.start, b.end));
    }
  }
  return _box('trak', _cat(parts));
}

Future<void> mergeMp4(
  String videoPath,
  String audioPath,
  String outPath,
) async {
  final File vf = File(videoPath), af = File(audioPath);
  if (!await vf.exists() || !await af.exists()) throw 'ملفات الدمج غير موجودة';
  final Uint8List vd = await vf.readAsBytes();
  final Uint8List ad = await af.readAsBytes();

  final _B? vmoov = _find(_boxes(vd, 0, vd.length), 'moov');
  final _B? amoov = _find(_boxes(ad, 0, ad.length), 'moov');
  if (vmoov == null || amoov == null) throw 'بنية MP4 غير مدعومة للدمج';

  _Track? vt, at;
  for (final _B b in _boxes(vd, vmoov.ps, vmoov.pe)) {
    if (b.type == 'trak') {
      vt ??= _readTrack(vd, b, 'vide');
    }
  }
  for (final _B b in _boxes(ad, amoov.ps, amoov.pe)) {
    if (b.type == 'trak') {
      at ??= _readTrack(ad, b, 'soun');
    }
  }
  if (vt == null) throw 'لم يُعثر على مسار فيديو صالح';
  if (at == null) throw 'لم يُعثر على مسار صوت صالح';

  final List<_B> mv = _boxes(vd, vmoov.ps, vmoov.pe);
  final _B? mvhd = _find(mv, 'mvhd');
  if (mvhd == null) throw 'ملف الفيديو ناقص';
  final int mver = vd[mvhd.ps];
  final int mts = mver == 1
      ? ByteData.sublistView(vd, mvhd.ps + 20, mvhd.ps + 24).getUint32(0)
      : ByteData.sublistView(vd, mvhd.ps + 12, mvhd.ps + 16).getUint32(0);
  if (mts <= 0) throw 'مقياس زمن غير صالح';

  final int durV = (vt.duration * mts / vt.timescale).round();
  final int durA = (at.duration * mts / at.timescale).round();
  final int maxDur = math.max(durV, durA);

  int dataLen = 0;
  for (final _Sample s in vt.samples) {
    dataLen += s.size;
  }
  for (final _Sample s in at.samples) {
    dataLen += s.size;
  }
  final Uint8List header = _mdatHeader(dataLen);
  final int dataStart = header.length;

  final RandomAccessFile vr = await vf.open();
  final RandomAccessFile ar = await af.open();
  final File tmp = File('$outPath.muxtmp');
  final RandomAccessFile out = await tmp.open(mode: FileMode.write);
  int cursor = dataStart;
  final Uint8List buf = Uint8List(256 * 1024);
  try {
    while (!vt.exhausted || !at.exhausted) {
      final bool takeV =
          at.exhausted || (!vt.exhausted && vt.nextDts <= at.nextDts);
      final _Track t = takeV ? vt : at;
      final RandomAccessFile src = takeV ? vr : ar;
      final _Sample s = t.samples[t.ptr];
      t.newOffsets[t.ptr] = cursor;
      int remaining = s.size, off = s.offset;
      while (remaining > 0) {
        final int n = math.min(remaining, buf.length);
        src.setPositionSync(off);
        src.readIntoSync(buf, 0, n);
        out.writeFromSync(buf, 0, n);
        off += n;
        remaining -= n;
      }
      cursor += s.size;
      final int du = t.ptr < t.durations.length
          ? t.durations[t.ptr]
          : (t.durations.isNotEmpty ? t.durations.last : 1);
      t.nextDts += du / t.timescale;
      t.ptr++;
      t.newPos++;
      if (t.newPos % 600 == 0) await Future<void>.delayed(Duration.zero);
    }
  } finally {
    await vr.close();
    await ar.close();
    await out.close();
  }

  final Uint8List vTrak = _rebuildTrak(vd, vt, 1, true);
  final Uint8List aTrak = _rebuildTrak(ad, at, 2, false);

  Uint8List newMvhd = Uint8List.sublistView(vd, mvhd.start, mvhd.end);
  if (mver == 0 && mvhd.pe - mvhd.ps >= 20) {
    final Uint8List copy = Uint8List.fromList(newMvhd);
    ByteData.sublistView(copy, 16, 20).setUint32(0, maxDur);
    newMvhd = copy;
  }
  final Uint8List trex1 = _full(
    'trex',
    0,
    0,
    _cat(<Uint8List>[_u32(1), _u32(1), _u32(0), _u32(0), _u32(0)]),
  );
  final Uint8List trex2 = _full(
    'trex',
    0,
    0,
    _cat(<Uint8List>[_u32(2), _u32(1), _u32(0), _u32(0), _u32(0)]),
  );
  final Uint8List mvex = _box('mvex', _cat(<Uint8List>[trex1, trex2]));
  final Uint8List moov = _box(
    'moov',
    _cat(<Uint8List>[newMvhd, vTrak, aTrak, mvex]),
  );

  Uint8List? ftyp;
  final _B? ft = _find(_boxes(vd, 0, vd.length), 'ftyp');
  if (ft != null) ftyp = Uint8List.sublistView(vd, ft.start, ft.end);
  ftyp ??= _box(
    'ftyp',
    _cat(<Uint8List>[
      _tag('isom'),
      _u32(512),
      _tag('isom'),
      _tag('iso2'),
      _tag('mp41'),
    ]),
  );

  final File finalOut = File(outPath);
  final IOSink sink = finalOut.openWrite();
  try {
    sink.add(ftyp);
    sink.add(header);
    await sink.flush();
    final RandomAccessFile rd = await tmp.open();
    try {
      int pos = 0;
      while (pos < dataLen) {
        final int n = math.min(dataLen - pos, 1 << 20);
        rd.setPositionSync(pos);
        final Uint8List chunk = rd.readSync(n);
        sink.add(chunk);
        pos += n;
        await sink.flush();
      }
    } finally {
      await rd.close();
    }
    sink.add(moov);
    await sink.flush();
  } finally {
    await sink.close();
  }
  if (await tmp.exists()) await tmp.delete().catchError((_) => tmp);
  final int size = await finalOut.length();
  if (size < dataLen ~/ 2) throw 'الدمج أنتج ملفًا ناقصًا';
}

// ══════════════════════════════════════════════════════════════════════
//  الألوان والأدوات
// ══════════════════════════════════════════════════════════════════════

class C {
  static const Color bg = Color(0xFF060915);
  static const Color surface = Color(0xFF0F142B);
  static const Color card = Color(0xFF161C3A);
  static const Color line = Color(0xFF2A3162);
  static const Color red = Color(0xFFFF3355);
  static const Color ember = Color(0xFFFF8A2B);
  static const Color violet = Color(0xFF8B5CF6);
  static const Color cyan = Color(0xFF1FD1F9);
  static const Color green = Color(0xFF2FE0A0);
  static const Color amber = Color(0xFFFFC53D);
  static const Color text = Color(0xFFF2F5FF);
  static const Color dim = Color(0xFF93A1C4);
  static const List<Color> fire = [red, ember];
  static const List<Color> neon = [violet, cyan];
  static const List<Color> mint = [green, cyan];
}

Color op(Color c, double a) => c.withValues(alpha: a);

BoxDecoration dec({Color? color, double r = 16, Color? border}) =>
    BoxDecoration(
      color: color ?? C.surface,
      borderRadius: BorderRadius.circular(r),
      border: Border.all(color: border ?? C.line),
    );

LinearGradient grad(List<Color> cs) => LinearGradient(
  colors: cs,
  begin: Alignment.topLeft,
  end: Alignment.bottomRight,
);

String fSize(num b) {
  if (b <= 0) return '—';
  if (b < 1024) return '$b B';
  if (b < 1048576) return '${(b / 1024).toStringAsFixed(0)} KB';
  if (b < 1073741824) return '${(b / 1048576).toStringAsFixed(1)} MB';
  return '${(b / 1073741824).toStringAsFixed(2)} GB';
}

String fSpeed(double s) => s <= 0 ? '—' : '${fSize(s)}/s';

String fEta(double speed, int remaining) {
  if (speed <= 0 || remaining <= 0) return '—';
  final int s = (remaining / speed).ceil();
  if (s < 60) return '$s ث';
  if (s < 3600) return '${(s / 60).ceil()} د';
  return '${(s / 3600).toStringAsFixed(1)} س';
}

String fDur(Duration? d) {
  if (d == null) return '—';
  String t(int n) => n.toString().padLeft(2, '0');
  final int h = d.inHours, m = d.inMinutes % 60, s = d.inSeconds % 60;
  return h > 0 ? '$h:${t(m)}:${t(s)}' : '${t(m)}:${t(s)}';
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
  r'\.(m3u8|mp4|webm|mov|m4v|mkv)(\?|#|$)',
  caseSensitive: false,
);

String errText(Object e) {
  if (e is TimeoutException) return 'انتهت المهلة — تحقق من الإنترنت';
  if (e is SocketException || e is HttpException)
    return 'لا يوجد اتصال بالإنترنت';
  if (e is DioException) {
    final int s = e.response?.statusCode ?? 0;
    if (s == 403) return 'انتهت صلاحية الرابط (403)';
    if (s == 404) return 'الملف غير موجود (404)';
    if (s == 429) return 'طلبات كثيرة — انتظر قليلًا (429)';
    if (e.type == DioExceptionType.cancel) return 'أُلغي';
    if (e.type == DioExceptionType.receiveTimeout) return 'بطء شديد من الخادم';
    if (s > 0) return 'خطأ من الخادم ($s)';
    return 'فشل الاتصال (${e.type.name})';
  }
  if (e is String) return e;
  final String t = e.runtimeType.toString();
  if (t.contains('RequestLimit')) return 'يوتيوب حدّ الطلبات مؤقتًا';
  if (t.contains('Unavailable') || t.contains('Unplayable'))
    return 'الفيديو غير متاح';
  if (t.contains('FatalFailure') || t.contains('YoutubeExplode'))
    return 'تعذر استخراج روابط الفيديو';
  final String s = e.toString().split('\n').first;
  return s.length > 120 ? '${s.substring(0, 120)}…' : s;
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

Future<bool> confirmBox(BuildContext c, String t, String b, String ok) async {
  final bool? r = await showDialog<bool>(
    context: c,
    builder: (x) => AlertDialog(
      title: Text(
        t,
        style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16),
      ),
      content: Text(
        b,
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
      if (r.type != ResultType.done)
        snack('تعذر فتح الملف', ic: Icons.error_rounded, col: C.red);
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

class AppScrollBehavior extends MaterialScrollBehavior {
  const AppScrollBehavior();
  @override
  Widget buildScrollbar(
    BuildContext context,
    Widget child,
    ScrollableDetails details,
  ) => RawScrollbar(
    controller: details.controller,
    thickness: 5,
    radius: const Radius.circular(8),
    thumbColor: op(C.red, .55),
    interactive: true,
    child: child,
  );
  @override
  ScrollPhysics getScrollPhysics(BuildContext context) =>
      const BouncingScrollPhysics(parent: RangeMaintainingScrollPhysics());
}

class LaqtaApp extends StatelessWidget {
  const LaqtaApp({super.key});
  @override
  Widget build(BuildContext context) => MaterialApp(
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
    scrollBehavior: const AppScrollBehavior(),
    home: const Root(),
  );
}

// ══════════════════════════════════════════════════════════════════════
//  النماذج
// ══════════════════════════════════════════════════════════════════════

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

class Site {
  final String name, url, note;
  final IconData icon;
  final List<Color> colors;
  const Site(this.name, this.url, this.note, this.icon, this.colors);
}

const List<Site> sites = [
  Site(
    'يوتيوب',
    'https://m.youtube.com',
    'صورة+صوت',
    Icons.play_circle_fill_rounded,
    [Color(0xFFFF0033), Color(0xFF9E0019)],
  ),
  Site(
    'إنستغرام',
    'https://www.instagram.com',
    'ريلز ومنشورات',
    Icons.camera_alt_rounded,
    [Color(0xFFF58529), Color(0xFFDD2A7B)],
  ),
  Site(
    'تيك توك',
    'https://www.tiktok.com',
    'مقاطع قصيرة',
    Icons.music_note_rounded,
    [Color(0xFF25F4EE), Color(0xFFFE2C55)],
  ),
  Site(
    'فيسبوك',
    'https://m.facebook.com',
    'فيديو وريلز',
    Icons.facebook_rounded,
    [Color(0xFF1877F2), Color(0xFF0B4FBF)],
  ),
  Site('إكس', 'https://x.com', 'مقاطع التغريدات', Icons.tag_rounded, [
    Color(0xFF4B4B4B),
    Color(0xFF0A0A0A),
  ]),
  Site(
    'سناب شات',
    'https://www.snapchat.com',
    'سبوت لايت',
    Icons.chat_bubble_rounded,
    [Color(0xFFFFFC00), Color(0xFFD9D200)],
  ),
  Site('تويتش', 'https://m.twitch.tv', 'كليبات', Icons.live_tv_rounded, [
    Color(0xFF9146FF),
    Color(0xFF5C2EB8),
  ]),
  Site('ريديت', 'https://www.reddit.com', 'فيديو مدمج', Icons.forum_rounded, [
    Color(0xFFFF4500),
    Color(0xFFB33000),
  ]),
  Site('فيميو', 'https://vimeo.com', 'HLS عالي', Icons.videocam_rounded, [
    Color(0xFF1AB7EA),
    Color(0xFF0E7FA8),
  ]),
  Site(
    'ديلي موشن',
    'https://www.dailymotion.com',
    'HLS مباشر',
    Icons.ondemand_video_rounded,
    [Color(0xFF0066DC), Color(0xFF003C8F)],
  ),
  Site(
    'بينترست',
    'https://www.pinterest.com',
    'فيديو البنّات',
    Icons.push_pin_rounded,
    [Color(0xFFE60023), Color(0xFF9E0018)],
  ),
  Site(
    'تيليجرام',
    'https://web.telegram.org',
    'قنوات عامة',
    Icons.send_rounded,
    [Color(0xFF2AABEE), Color(0xFF1779B0)],
  ),
];

class VideoItem {
  final String id, title, author, thumb;
  final Duration? duration;
  const VideoItem(this.id, this.title, this.author, this.thumb, this.duration);
  bool get isLong => duration != null && duration!.inSeconds >= 60;
}

class HlsVariant {
  final String url, label;
  final int bandwidth, height;
  const HlsVariant(this.url, this.label, this.bandwidth, this.height);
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
  bool get isHls => url.toLowerCase().contains('.m3u8');
  String get ext {
    final String u = url.toLowerCase();
    if (u.contains('.webm')) return 'webm';
    if (u.contains('.mov')) return 'mov';
    if (u.contains('.mkv')) return 'mkv';
    return 'mp4';
  }
}

class Task {
  String id, title, url, path, part, quality, ext;
  String? thumb, videoId, referer, error;
  String? audioUrl, videoTemp, audioTemp;
  int audioBytes;
  bool audio, hls, merge;
  int total, received, segCount, segIndex, chunkIndex, chunkTotal;
  TS state;
  DateTime created;
  DateTime? finished;
  double speed = 0;
  CancelToken? token;
  bool pauseRequested = false, removed = false, merging = false;
  int lastTick = 0;
  int refreshAttempts = 0;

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
    this.audioUrl,
    this.videoTemp,
    this.audioTemp,
    this.audioBytes = 0,
    this.audio = false,
    this.hls = false,
    this.merge = false,
    this.total = -1,
    this.received = 0,
    this.segCount = 0,
    this.segIndex = 0,
    this.chunkIndex = 0,
    this.chunkTotal = 0,
    this.state = TS.queued,
    this.error,
    DateTime? created,
    this.finished,
  }) : created = created ?? DateTime.now();

  bool get running => state == TS.running;
  bool get isDone => state == TS.done;
  double get frac {
    if (merging) return -1;
    if (hls) return segCount > 0 ? segIndex / segCount : 0;
    return total > 0 ? received / total : -1;
  }

  int get remaining => total > 0 ? total - received : 0;
  String get stage {
    if (merging) return 'دمج الصورة والصوت…';
    if (merge)
      return received >= total && total > 0 ? 'تنزيل الصوت' : 'تنزيل الفيديو';
    return '';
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
    'audioUrl': audioUrl,
    'videoTemp': videoTemp,
    'audioTemp': audioTemp,
    'audioBytes': audioBytes,
    'audio': audio,
    'hls': hls,
    'merge': merge,
    'total': total,
    'received': received,
    'segCount': segCount,
    'segIndex': segIndex,
    'chunkIndex': chunkIndex,
    'chunkTotal': chunkTotal,
    'state': isDone ? TS.done.index : TS.paused.index,
    'created': created.toIso8601String(),
    'finished': finished?.toIso8601String(),
  };

  static Task fromJson(Map<String, dynamic> j) => Task(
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
    audioUrl: j['audioUrl'] as String?,
    videoTemp: j['videoTemp'] as String?,
    audioTemp: j['audioTemp'] as String?,
    audioBytes: (j['audioBytes'] ?? 0) as int,
    audio: (j['audio'] ?? false) as bool,
    hls: (j['hls'] ?? false) as bool,
    merge: (j['merge'] ?? false) as bool,
    total: (j['total'] ?? -1) as int,
    received: (j['received'] ?? 0) as int,
    segCount: (j['segCount'] ?? 0) as int,
    segIndex: (j['segIndex'] ?? 0) as int,
    chunkIndex: (j['chunkIndex'] ?? 0) as int,
    chunkTotal: (j['chunkTotal'] ?? 0) as int,
    state: TS.values[(j['state'] ?? 2) as int],
    created: DateTime.tryParse(j['created'] as String? ?? '') ?? DateTime.now(),
    finished: DateTime.tryParse(j['finished'] as String? ?? ''),
  );
}

// ══════════════════════════════════════════════════════════════════════
//  المتجر + المحرك
// ══════════════════════════════════════════════════════════════════════

class Store extends ChangeNotifier {
  YoutubeExplode? _yt;
  YoutubeExplode get yt => _yt ??= YoutubeExplode();
  Dio? _dio;
  Dio get dio => _dio ??= Dio(
    BaseOptions(
      connectTimeout: const Duration(seconds: 60),
      receiveTimeout: const Duration(seconds: 180),
      sendTimeout: const Duration(seconds: 60),
      followRedirects: true,
      maxRedirects: 6,
      headers: {'User-Agent': uaDesktop},
    ),
  );

  final List<Task> tasks = [];
  final Set<String> busy = {};
  final List<String> logs = [];
  String dir = '', metaPath = '';
  int concurrent = 2;
  String? pendingUrl;
  WebViewController? web;

  final Map<String, Video> _vidCache = {};
  final Map<String, StreamManifest> _manCache = {};
  final Map<String, List<VideoItem>> _searchCache = {};

  List<VideoItem> results = [];
  bool searching = false;
  String? searchError, query;

  Timer? _ticker, _saveTimer;

  List<Task> get active => tasks.where((t) => !t.isDone).toList();
  List<Task> get completed => tasks.where((t) => t.isDone).toList();
  double get totalSpeed => tasks
      .where((t) => t.running && !t.merging)
      .fold<double>(0, (s, t) => s + t.speed);
  int get badge => tasks.where((t) => t.running || t.state == TS.queued).length;

  void log(String m) {
    final DateTime n = DateTime.now();
    logs.insert(0, '${n.hour}:${n.minute.toString().padLeft(2, '0')}  $m');
    if (logs.length > 40) logs.removeLast();
  }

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
        for (final raw in (j['tasks'] as List? ?? [])) {
          final Task t = Task.fromJson(Map<String, dynamic>.from(raw as Map));
          if (t.isDone) {
            if (await File(t.path).exists()) tasks.add(t);
          } else {
            final File p = File(t.merge ? (t.videoTemp ?? t.part) : t.part);
            if (await p.exists()) {
              if (!t.hls) t.received = await p.length();
            } else {
              t.received = 0;
              t.segIndex = 0;
              t.chunkIndex = 0;
            }
            t.state = TS.paused;
            tasks.add(t);
          }
        }
      }
    } catch (e) {
      log('load: $e');
    }
    _ticker = Timer.periodic(const Duration(milliseconds: 600), (_) {
      bool any = false;
      for (final Task t in tasks) {
        if (t.running && !t.merging) {
          any = true;
          t.speed = (t.received - t.lastTick) / 0.6;
          t.lastTick = t.received;
        } else {
          t.speed = 0;
        }
      }
      if (any) notifyListeners();
    });
  }

  void save() {
    _saveTimer?.cancel();
    _saveTimer = Timer(const Duration(milliseconds: 700), () async {
      try {
        await File(metaPath).writeAsString(
          jsonEncode({
            'concurrent': concurrent,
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

  Map<String, String> headers(Task t, {String? range}) => {
    'User-Agent': uaDesktop,
    'Accept': '*/*',
    'Accept-Language': 'en-US,en;q=0.9',
    if (t.referer != null) 'Referer': t.referer!,
    if (t.videoId != null) 'Origin': 'https://www.youtube.com',
    if (range != null) 'Range': range,
  };

  Future<Video> ytVideo(String id) async {
    final Video? c = _vidCache[id];
    if (c != null) return c;
    for (int attempt = 1; attempt <= 4; attempt++) {
      try {
        final Video v = await yt.videos
            .get(id)
            .timeout(const Duration(seconds: 45));
        _vidCache[id] = v;
        return v;
      } catch (_) {
        if (attempt == 4) rethrow;
        await Future<void>.delayed(Duration(seconds: attempt * 2));
      }
    }
    throw 'تعذر جلب بيانات YouTube';
  }

  Future<StreamManifest> ytManifest(String id) async {
    final StreamManifest? c = _manCache[id];
    if (c != null) return c;
    for (int attempt = 1; attempt <= 4; attempt++) {
      try {
        final dynamic videos = yt.videos;
        StreamManifest m;
        try {
          m =
              await videos.streamsClient
                      .getManifest(id)
                      .timeout(const Duration(seconds: 60))
                  as StreamManifest;
        } on NoSuchMethodError {
          m =
              await videos.streams
                      .getManifest(id)
                      .timeout(const Duration(seconds: 60))
                  as StreamManifest;
        }
        _manCache[id] = m;
        return m;
      } catch (_) {
        if (attempt == 4) rethrow;
        await Future<void>.delayed(Duration(seconds: attempt * 3));
      }
    }
    throw 'تعذر جلب روابط YouTube';
  }

  List<MuxedStreamInfo> sortedMuxed(StreamManifest m) {
    final List<MuxedStreamInfo> l = List<MuxedStreamInfo>.of(m.muxed);
    l.sort(
      (a, b) => b.videoResolution.height.compareTo(a.videoResolution.height),
    );
    return l;
  }

  List<AudioOnlyStreamInfo> sortedAudio(StreamManifest m) {
    final List<AudioOnlyStreamInfo> l = List<AudioOnlyStreamInfo>.of(
      m.audioOnly,
    );
    l.sort((a, b) {
      int pref(AudioOnlyStreamInfo s) => s.container.name == 'mp4' ? 0 : 1;
      final int c = pref(a).compareTo(pref(b));
      return c != 0
          ? c
          : b.bitrate.bitsPerSecond.compareTo(a.bitrate.bitsPerSecond);
    });
    return l;
  }

  List<VideoOnlyStreamInfo> sortedVideo(StreamManifest m) {
    final List<VideoOnlyStreamInfo> l = List<VideoOnlyStreamInfo>.of(
      m.videoOnly,
    );
    l.sort((a, b) {
      int pref(VideoOnlyStreamInfo s) => s.container.name == 'mp4' ? 0 : 1;
      final int c = pref(a).compareTo(pref(b));
      if (c != 0) return c;
      final int h = b.videoResolution.height.compareTo(
        a.videoResolution.height,
      );
      return h != 0
          ? h
          : b.bitrate.bitsPerSecond.compareTo(a.bitrate.bitsPerSecond);
    });
    return l;
  }

  VideoOnlyStreamInfo? pickVideo(StreamManifest m, {int maxHeight = 1080}) {
    final List<VideoOnlyStreamInfo> mp4 = sortedVideo(m)
        .where((s) => s.container.name == 'mp4')
        .toList();
    if (mp4.isEmpty) return null;
    for (final VideoOnlyStreamInfo s in mp4) {
      if (s.videoResolution.height <= maxHeight) return s;
    }
    return mp4.last;
  }

  AudioOnlyStreamInfo? pickAudio(StreamManifest m) {
    final List<AudioOnlyStreamInfo> l = sortedAudio(m);
    if (l.isEmpty) return null;
    for (final AudioOnlyStreamInfo s in l) {
      if (s.container.name == 'mp4') return s;
    }
    return null;
  }

  Future<void> enqueueStream(
    Video v,
    StreamInfo s,
    String quality, {
    required bool audio,
  }) async {
    final String ext = s.container.name;
    final String p = await uniquePath(
      dir,
      '${safeName(v.title)} [$quality]',
      ext,
    );
    final int bytes = s.size.totalBytes;
    tasks.insert(
      0,
      Task(
        id: newId(),
        title: v.title,
        url: s.url.toString(),
        path: p,
        part: '$p.part',
        quality: quality,
        ext: ext,
        thumb: v.thumbnails.highResUrl,
        videoId: v.id.value,
        referer: 'https://www.youtube.com/',
        audio: audio,
        total: bytes,
        chunkTotal: bytes > 0 ? (bytes / kChunkBytes).ceil() : 0,
      ),
    );
    save();
    pump();
    notifyListeners();
    snack(
      'بدأ التنزيل ($quality)',
      ic: Icons.download_rounded,
      col: C.cyan,
      act: 'عرض',
      onAct: () => tabIdx.value = 2,
    );
  }

  /// تنزيل فيديو-فقط + صوت-فقط ثم دمجهما في MP4 واحد
  Future<void> enqueueMerge(
    Video v,
    VideoOnlyStreamInfo vo,
    AudioOnlyStreamInfo ao,
  ) async {
    final String label = '${vo.videoResolution.height}p';
    final String p = await uniquePath(
      dir,
      '${safeName(v.title)} [$label]',
      'mp4',
    );
    final int vb = vo.size.totalBytes, ab = ao.size.totalBytes;
    tasks.insert(
      0,
      Task(
        id: newId(),
        title: v.title,
        url: vo.url.toString(),
        path: p,
        part: '$p.v.tmp',
        quality: label,
        ext: 'mp4',
        thumb: v.thumbnails.highResUrl,
        videoId: v.id.value,
        referer: 'https://www.youtube.com/',
        merge: true,
        audioUrl: ao.url.toString(),
        videoTemp: '$p.v.tmp',
        audioTemp: '$p.a.tmp',
        audioBytes: ab,
        total: vb > 0 ? vb : -1,
        chunkTotal: vb > 0 ? (vb / kChunkBytes).ceil() : 0,
      ),
    );
    save();
    pump();
    notifyListeners();
    snack(
      'بدأ التنزيل ($label • صورة+صوت سيُدمجان)',
      ic: Icons.download_rounded,
      col: C.cyan,
      act: 'عرض',
      onAct: () => tabIdx.value = 2,
    );
  }

  Future<void> enqueueHlsTask(
    String url,
    String title,
    String quality, {
    String? thumb,
    String? videoId,
    String? referer,
  }) async {
    final HlsInfo info = await resolveHls(
      url,
      referer,
    ).timeout(const Duration(seconds: 25));
    if (info.master) throw 'الرابط رئيسي — اختر جودة محددة';
    if (info.encrypted) throw 'البث محمي بالتشفير';
    if (info.segments == 0) throw 'لا توجد مقاطع في البث';
    final String p = await uniquePath(
      dir,
      '${safeName(title)} [$quality]',
      info.ext,
    );
    tasks.insert(
      0,
      Task(
        id: newId(),
        title: title,
        url: info.url,
        path: p,
        part: '$p.part',
        quality: quality,
        ext: info.ext,
        thumb: thumb,
        videoId: videoId,
        referer: referer,
        hls: true,
        segCount: info.segments,
      ),
    );
    save();
    pump();
    notifyListeners();
    snack(
      'بدأ التنزيل ($quality • ${info.segments} مقطع)',
      ic: Icons.download_rounded,
      col: C.cyan,
      act: 'عرض',
      onAct: () => tabIdx.value = 2,
    );
  }

  /// الزر السريع: مدمج → HLS → (فيديو+صوت مدمجان) → صوت
  Future<void> quickYoutube(String id) async {
    if (busy.contains(id)) return;
    busy.add(id);
    notifyListeners();
    unawaited(HapticFeedback.lightImpact());
    snack('جارٍ تحضير التنزيل…', ic: Icons.hourglass_top_rounded, col: C.cyan);
    try {
      await prepareQuickYoutube(id).timeout(
        const Duration(seconds: 120),
        onTimeout: () => throw TimeoutException(
          'استغرق تحضير YouTube وقتًا طويلًا',
          const Duration(seconds: 120),
        ),
      );
    } catch (e) {
      log('quick: $e');
      snack(errText(e), ic: Icons.error_rounded, col: C.red);
    } finally {
      busy.remove(id);
      notifyListeners();
    }
  }

  Future<void> prepareQuickYoutube(String id) async {
    final Video v = await ytVideo(id);
    final StreamManifest man = await ytManifest(id);

    final List<MuxedStreamInfo> mx = sortedMuxed(man);
    if (mx.isNotEmpty) {
      await enqueueStream(v, mx.first, mx.first.qualityLabel, audio: false);
      return;
    }

    if (man.hls.isNotEmpty) {
      try {
        final HlsInfo master = await resolveHls(
          man.hls.first.url.toString(),
          'https://www.youtube.com/',
        ).timeout(const Duration(seconds: 18));
        if (master.master && master.variants.isNotEmpty) {
          await enqueueHlsTask(
            master.variants.first.url,
            v.title,
            master.variants.first.label,
            thumb: v.thumbnails.highResUrl,
            videoId: id,
            referer: 'https://www.youtube.com/',
          );
          return;
        }
        if (!master.master && master.segments > 0 && !master.encrypted) {
          await enqueueHlsTask(
            master.url,
            v.title,
            'HLS',
            thumb: v.thumbnails.highResUrl,
            videoId: id,
            referer: 'https://www.youtube.com/',
          );
          return;
        }
      } catch (e) {
        log('quick hls: $e');
      }
    }

    final VideoOnlyStreamInfo? vo = pickVideo(man);
    final AudioOnlyStreamInfo? ao = pickAudio(man);
    if (vo != null && ao != null) {
      await enqueueMerge(v, vo, ao);
      return;
    }

    final List<AudioOnlyStreamInfo> au = sortedAudio(man);
    if (au.isNotEmpty) {
      await enqueueStream(
        v,
        au.first,
        'صوت ${au.first.bitrate.bitsPerSecond ~/ 1000}k',
        audio: true,
      );
      snack(
        'لا يتوفر مسار فيديو MP4 — نُزّل الصوت فقط',
        ic: Icons.info_rounded,
        col: C.amber,
        act: 'عرض',
        onAct: () => tabIdx.value = 2,
      );
      return;
    }
    throw 'لا توجد صيغة قابلة للتنزيل لهذا الفيديو';
  }

  String newId() =>
      '${DateTime.now().microsecondsSinceEpoch}${math.Random().nextInt(999)}';

  Future<void> enqueueDirect({
    required String title,
    required String url,
    String? referer,
    String ext = 'mp4',
    String? thumb,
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
        thumb: thumb,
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

  Future<String?> instagramVideo(String url) async {
    final RegExpMatch? m = RegExp(
      r'instagram\.com/(?:p|reel|reels|tv)/([A-Za-z0-9_-]+)',
    ).firstMatch(url);
    if (m == null) return null;
    final String code = m.group(1)!;
    final List<String> srcs = [
      'https://www.instagram.com/p/$code/embed/captioned/',
      'https://www.instagram.com/reel/$code/embed/',
      'https://www.instagram.com/p/$code/',
      'https://www.instagram.com/p/$code/?__a=1&__d=dis',
      'https://www.instagram.com/reel/$code/',
      'https://www.instagram.com/reel/$code/?__a=1&__d=dis',
    ];
    final List<RegExp> pats = [
      RegExp(r'"video_url"\s*:\s*"([^"]+)"'),
      RegExp(r'\\"video_url\\"\s*:\s*\\"([^"]+)\\"'),
      RegExp(r'"contentUrl"\s*:\s*"([^"]+)"'),
      RegExp(r'property="og:video(?::secure_url)?"\s+content="([^"]+)"'),
      RegExp(r'content="([^"]+)"\s+property="og:video"'),
      RegExp(r'property="og:video:url"\s+content="([^"]+)"'),
    ];
    for (final String s in srcs) {
      try {
        final Response<String> r = await dio
            .get<String>(
              s,
              options: Options(
                responseType: ResponseType.plain,
                headers: {
                  'User-Agent': uaDesktop,
                  'Accept-Language': 'en-US,en;q=0.9',
                  'Accept': 'text/html,application/xhtml+xml,application/json;q=0.9,*/*;q=0.8',
                  'Sec-Fetch-Site': 'same-origin',
                  'Referer': 'https://www.instagram.com/',
                },
                receiveTimeout: const Duration(seconds: 30),
                validateStatus: (x) => x != null && x < 500,
              ),
            )
            .timeout(const Duration(seconds: 20));
        final String html = r.data ?? '';
        if (html.isEmpty) continue;
        try {
          final dynamic decoded = jsonDecode(html);
          String? findVideo(dynamic value) {
            if (value is Map) {
              for (final MapEntry<dynamic, dynamic> entry in value.entries) {
                if (entry.key == 'video_url' &&
                    entry.value is String &&
                    (entry.value as String).startsWith('http')) {
                  return entry.value as String;
                }
                final String? nested = findVideo(entry.value);
                if (nested != null) return nested;
              }
            } else if (value is List) {
              for (final dynamic item in value) {
                final String? nested = findVideo(item);
                if (nested != null) return nested;
              }
            }
            return null;
          }

          final String? decodedVideo = findVideo(decoded);
          if (decodedVideo != null) {
            return decodedVideo
                .replaceAll(r'\u0026', '&')
                .replaceAll(r'\/', '/')
                .replaceAll('&amp;', '&')
                .replaceAll(r'\u003D', '=');
          }
        } catch (_) {}
        for (final RegExp p in pats) {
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
      } catch (e) {
        log('ig: $e');
      }
    }
    return null;
  }

  Future<void> smartHandle(String text) async {
    text = text.trim();
    if (text.isEmpty) return;
    final String url =
        RegExp(
          r'https?://[^\s]+',
          caseSensitive: false,
        ).firstMatch(text)?.group(0) ??
        text;
    final String? id = VideoId.parseVideoId(url);
    if (id != null) {
      await quickYoutube(id);
      return;
    }
    if (url.contains('instagram.com')) {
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
        );
        return;
      }
      snack(
        'تعذر الالتقاط — افتح المنشور بالمتصفح ثم شغّله',
        ic: Icons.info_rounded,
        col: C.amber,
      );
    }
    if (mediaRe.hasMatch(url)) {
      if (url.toLowerCase().contains('.m3u8')) {
        await grabHls(url, 'فيديو مباشر', url);
      } else {
        String ext = 'mp4';
        if (url.toLowerCase().contains('.webm')) ext = 'webm';
        await enqueueDirect(title: Uri.parse(url).host, url: url, ext: ext);
      }
      return;
    }
    if (RegExp(r'^https?://', caseSensitive: false).hasMatch(url)) {
      tabIdx.value = 0;
      if (web != null) {
        unawaited(web!.loadRequest(Uri.parse(url)));
      } else {
        pendingUrl = url;
        notifyListeners();
      }
      return;
    }
    tabIdx.value = 1;
    unawaited(search(url));
  }

  Future<void> grabHls(String url, String title, String? referer) async {
    try {
      HlsInfo info = await resolveHls(
        url,
        referer,
      ).timeout(const Duration(seconds: 25));
      String q = 'HLS';
      if (info.master) {
        if (info.variants.isEmpty) throw 'لا جودات';
        q = info.variants.first.label;
        info = await resolveHls(
          info.variants.first.url,
          referer,
        ).timeout(const Duration(seconds: 25));
      }
      if (info.encrypted) throw 'البث محمي';
      if (info.segments == 0) throw 'لا توجد مقاطع';
      final String p = await uniquePath(
        dir,
        '${safeName(title)} [$q]',
        info.ext,
      );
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
        'بدأ التنزيل (${info.segments} مقطع)',
        ic: Icons.download_rounded,
        col: C.cyan,
        act: 'عرض',
        onAct: () => tabIdx.value = 2,
      );
    } catch (e) {
      log('hls: $e');
      snack(errText(e), ic: Icons.error_rounded, col: C.red);
    }
  }

  Future<String> fetchText(String url, String? ref) async {
    final Response<String> r = await dio.get<String>(
      url,
      options: Options(
        responseType: ResponseType.plain,
        headers: {'User-Agent': uaDesktop, if (ref != null) 'Referer': ref},
        receiveTimeout: const Duration(seconds: 20),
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
          final int h = res != null
              ? (int.tryParse(res.split('x').last) ?? 0)
              : 0;
          vs.add(
            HlsVariant(rs(lines[j]), h > 0 ? '${h}p' : '${bw ~/ 1000}k', bw, h),
          );
        }
      }
      vs.sort((a, b) => b.height.compareTo(a.height));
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
    final bool live =
        !t.contains('#EXT-X-ENDLIST') && !t.contains('PLAYLIST-TYPE:VOD');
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

  Future<void> search(String q) async {
    q = q.trim();
    if (q.isEmpty) return;
    query = q;
    searching = true;
    searchError = null;
    results = [];
    notifyListeners();
    try {
      if (_searchCache.containsKey(q)) {
        results = _searchCache[q]!;
      } else {
        final page = await yt.search
            .getVideos(q)
            .timeout(const Duration(seconds: 30));
        final List<VideoItem> l = [];
        for (final v in page) {
          l.add(
            VideoItem(
              v.id.value,
              v.title,
              v.author,
              v.thumbnails.mediumResUrl,
              v.duration,
            ),
          );
          if (l.length >= 24) break;
        }
        _searchCache[q] = l;
        results = l;
      }
    } catch (e) {
      log('search: $e');
      searchError = errText(e);
    }
    searching = false;
    notifyListeners();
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
        t.merging = false;
        t.state = TS.running;
        t.lastTick = t.received;
        unawaited(runTask(t));
      }
    }
    notifyListeners();
  }

  Future<void> runTask(Task t) async {
    try {
      if (t.merge) {
        await runMerge(t);
      } else if (t.hls) {
        await runHls(t);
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
      final String produced = t.merge ? t.path : t.part;
      if (t.merge) {
        if (target != t.path) {
          await File(t.path).rename(target);
        }
      } else {
        await File(produced).rename(target);
      }
      t.path = target;
      t.state = TS.done;
      t.merging = false;
      t.finished = DateTime.now();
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
      t.merging = false;
      if (!cancelled &&
          t.videoId != null &&
          t.refreshAttempts < 2 &&
          (e is TimeoutException ||
              (e is DioException && e.response?.statusCode == 403) ||
              (e is DioException && e.response?.statusCode == 404) ||
              (e is DioException && e.response?.statusCode == 429) ||
              e is DioException &&
                  (e.type == DioExceptionType.connectionTimeout ||
                      e.type == DioExceptionType.receiveTimeout ||
                      e.type == DioExceptionType.sendTimeout))) {
        t.refreshAttempts++;
        try {
          _manCache.remove(t.videoId);
          final StreamManifest man = await ytManifest(t.videoId!);
          if (t.merge) {
            final VideoOnlyStreamInfo? vo = pickVideo(man);
            final AudioOnlyStreamInfo? ao = pickAudio(man);
            if (vo != null && ao != null) {
              t.url = vo.url.toString();
              t.audioUrl = ao.url.toString();
            }
          } else if (t.hls) {
            if (man.hls.isNotEmpty) {
              final HlsInfo hls = await resolveHls(
                man.hls.first.url.toString(),
                'https://www.youtube.com/',
              ).timeout(const Duration(seconds: 45));
              if (hls.master && hls.variants.isNotEmpty) {
                t.url = hls.variants.first.url;
              } else if (!hls.master && hls.segments > 0) {
                t.url = hls.url;
              }
            }
          } else {
            final List<MuxedStreamInfo> mx = sortedMuxed(man);
            if (mx.isNotEmpty) t.url = mx.first.url.toString();
          }
          t.error = null;
          t.state = TS.queued;
          t.token = CancelToken();
          t.received = 0;
          t.segIndex = 0;
          if (t.merge) {
            for (final String p in <String>[
              t.videoTemp ?? '${t.path}.v.tmp',
              t.audioTemp ?? '${t.path}.a.tmp',
            ]) {
              final File f = File(p);
              if (await f.exists()) await f.delete();
            }
          } else if (await File(t.part).exists()) {
            await File(t.part).delete();
          }
          save();
          notifyListeners();
          pump();
          return;
        } catch (_) {
          // Fall through to the normal failed state if refreshing also fails.
        }
      }
      if (cancelled) {
        t.state = TS.paused;
      } else {
        t.state = TS.failed;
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
    final String vTmp = t.videoTemp ?? '${t.path}.v.tmp';
    final String aTmp = t.audioTemp ?? '${t.path}.a.tmp';
    t.videoTemp = vTmp;
    t.audioTemp = aTmp;

    t.merging = false;
    t.total = t.total > 0 ? t.total : -1;
    await downloadTo(t, t.url, vTmp);

    if (t.pauseRequested || t.removed) throw 'pause';
    t.merging = false;
    t.received = 0;
    t.lastTick = 0;
    t.total = t.audioBytes > 0 ? t.audioBytes : -1;
    t.chunkTotal = t.audioBytes > 0 ? (t.audioBytes / kChunkBytes).ceil() : 0;
    notifyListeners();
    await downloadTo(t, t.audioUrl!, aTmp);

    if (t.pauseRequested || t.removed) throw 'pause';

    final int videoSize = await File(vTmp).length();
    final int audioSize = await File(aTmp).length();
    if (videoSize + audioSize > 180 * 1024 * 1024) {
      if (t.videoId != null) {
        try {
          final StreamManifest man = await ytManifest(t.videoId!);
          final MuxedStreamInfo? muxed = sortedMuxed(man).isEmpty
              ? null
              : sortedMuxed(man).first;
          if (muxed != null) {
            t.merge = false;
            t.url = muxed.url.toString();
            t.total = muxed.size.totalBytes;
            t.received = 0;
            t.chunkTotal = t.total > 0 ? (t.total / kChunkBytes).ceil() : 0;
            t.quality = muxed.qualityLabel;
            await downloadTo(t, t.url, t.part);
            for (final String p in <String>[vTmp, aTmp]) {
              final File f = File(p);
              if (await f.exists()) await f.delete().catchError((_) => f);
            }
            return;
          }
        } catch (e) {
          log('large muxed fallback: $e');
        }
      }
    }

    t.merging = true;
    t.speed = 0;
    notifyListeners();
    try {
      await mergeMp4(vTmp, aTmp, t.path);
    } catch (e) {
      log('mux: $e');
      final String fallback = await uniquePath(
        dir,
        '${safeName(t.title)} [صوت]',
        'm4a',
      );
      await File(aTmp).rename(fallback);
      t.path = fallback;
      t.ext = 'm4a';
      t.audio = true;
      t.merge = false;
      t.quality = 'صوت (تعذّر الدمج)';
      snack(
        'تعذّر الدمج — حُفظ الصوت فقط',
        ic: Icons.warning_amber_rounded,
        col: C.amber,
      );
    }
    t.merging = false;
    for (final String p in <String>[vTmp, aTmp, '${t.path}.muxtmp']) {
      final File f = File(p);
      if (await f.exists()) await f.delete().catchError((_) => f);
    }
  }

  Future<void> downloadTo(Task t, String url, String path) async {
    final File f = File(path);
    int have = await f.exists() ? await f.length() : 0;
    int total = t.total;
    bool ranges = false;
    Response<ResponseBody>? full;
    for (int probeAttempt = 1; probeAttempt <= 5; probeAttempt++) {
      try {
        final Response<ResponseBody> probe = await dio.get<ResponseBody>(
          url,
          cancelToken: t.token,
          options: Options(
            responseType: ResponseType.stream,
            headers: headers(t, range: 'bytes=0-0'),
            receiveTimeout: const Duration(seconds: 180),
            validateStatus: (s) => s != null && s >= 200 && s < 400,
          ),
        );
        if (probe.statusCode == 206) {
          ranges = true;
          final int? tot = int.tryParse(
            (probe.headers.value('content-range') ?? '').split('/').last,
          );
          if (tot != null && tot > 0) total = tot;
          await probe.data!.stream.drain<void>();
        } else {
          final int cl =
              int.tryParse(probe.headers.value('content-length') ?? '') ?? -1;
          if (cl > 0) total = cl;
          full = probe;
        }
        break;
      } on DioException catch (e) {
        if (e.type == DioExceptionType.cancel || t.pauseRequested || t.removed)
          rethrow;
        if (e.response?.statusCode == 403) rethrow;
        if (probeAttempt == 5) rethrow;
        await Future<void>.delayed(Duration(seconds: probeAttempt * 3));
      }
    }
    t.total = total;
    if (total > 0) t.chunkTotal = (total / kChunkBytes).ceil();

    if (full != null) {
      if (await f.exists()) await f.delete();
      await consumeTo(t, full, f, 0);
      return;
    }
    if (ranges && total > 0) {
      int pos = have > total ? 0 : have;
      if (pos == 0 && await f.exists()) await f.delete();
      t.received = pos;
      t.lastTick = pos;
      final RandomAccessFile raf = await f.open(mode: FileMode.append);
      bool serverIgnoredRange = false;
      try {
        download_loop:
        while (pos < total) {
          if (t.pauseRequested || t.removed) throw 'pause';
          final int end = math.min(total - 1, pos + kChunkBytes - 1);
          int tries = 0;
          while (true) {
            try {
              final Response<ResponseBody> res = await dio.get<ResponseBody>(
                url,
                cancelToken: t.token,
                options: Options(
                  responseType: ResponseType.stream,
                  headers: headers(t, range: 'bytes=$pos-$end'),
                  validateStatus: (s) => s == 206 || s == 200,
                ),
              );
              if (res.statusCode == 200) {
                serverIgnoredRange = true;
                break download_loop;
              } else {
                await for (final List<int> ch in res.data!.stream) {
                  if (t.pauseRequested || t.removed) {
                    t.token?.cancel();
                    throw 'pause';
                  }
                  await raf.writeFrom(ch);
                  pos += ch.length;
                  t.received = pos;
                }
              }
              break;
            } on DioException catch (e) {
              if (e.type == DioExceptionType.cancel ||
                  t.pauseRequested ||
                  t.removed)
                rethrow;
              if (e.response?.statusCode == 403) rethrow;
              tries++;
              if (tries > 7) rethrow;
              await Future<void>.delayed(Duration(seconds: tries * 3));
              pos = await f.length();
              t.received = pos;
            }
          }
          t.chunkIndex = (pos / kChunkBytes).floor();
          notifyListeners();
        }
      } finally {
        await raf.close();
      }
      if (serverIgnoredRange) {
        if (await f.exists()) await f.delete();
        await plainTo(t, url, f, 0);
        return;
      }
      if (await f.length() < total) throw 'الملف غير مكتمل';
      t.received = await f.length();
      return;
    }
    await plainTo(t, url, f, have);
  }

  Future<void> plainTo(Task t, String url, File f, int have) async {
    int attempt = 0, start = have;
    while (true) {
      if (t.pauseRequested || t.removed) throw 'pause';
      try {
        final Response<ResponseBody> res = await dio.get<ResponseBody>(
          url,
          cancelToken: t.token,
          options: Options(
            responseType: ResponseType.stream,
            headers: headers(t, range: start > 0 ? 'bytes=$start-' : null),
            validateStatus: (s) => s != null && s >= 200 && s < 400,
          ),
        );
        if (start > 0 && res.statusCode != 206) {
          start = 0;
          if (await f.exists()) await f.delete();
        }
        final int cl =
            int.tryParse(res.headers.value('content-length') ?? '') ?? -1;
        if (res.statusCode == 206) {
          final int? tot = int.tryParse(
            (res.headers.value('content-range') ?? '').split('/').last,
          );
          if (tot != null && tot > 0) t.total = tot;
        } else if (cl > 0) {
          t.total = cl;
        }
        await consumeTo(t, res, f, start);
        return;
      } on DioException catch (e) {
        if (e.type == DioExceptionType.cancel || t.pauseRequested || t.removed)
          rethrow;
        if (e.response?.statusCode == 403) rethrow;
        attempt++;
        if (attempt > 7) rethrow;
        await Future<void>.delayed(Duration(seconds: attempt * 3));
        start = await f.exists() ? await f.length() : 0;
      }
    }
  }

  Future<void> consumeTo(
    Task t,
    Response<ResponseBody> res,
    File f,
    int start,
  ) async {
    t.received = start;
    t.lastTick = start;
    final RandomAccessFile raf = await f.open(mode: FileMode.append);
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
    if (t.received == 0) throw 'الملف فارغ — الرابط غير صالح';
  }

  Future<void> runDirect(Task t) async {
    await downloadTo(t, t.url, t.part);
  }

  Future<void> runHls(Task t) async {
    final HlsInfo info = await resolveHls(t.url, t.referer);
    if (info.master) throw 'رابط رئيسي غير صالح';
    if (info.encrypted) throw 'البث محمي بالتشفير';
    final String tx = await fetchText(t.url, t.referer);
    final Uri base = Uri.parse(t.url);
    final List<String> segs = [];
    for (final String raw in tx.split('\n')) {
      final String l = raw.trim();
      if (l.isNotEmpty && !l.startsWith('#'))
        segs.add(base.resolve(l).toString());
    }
    if (segs.isEmpty) throw 'لا توجد مقاطع';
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
            headers: headers(t),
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
        int tries = 0;
        while (true) {
          try {
            final Response<List<int>> r = await dio.get<List<int>>(
              segs[i],
              cancelToken: t.token,
              options: Options(
                responseType: ResponseType.bytes,
                headers: headers(t),
                receiveTimeout: const Duration(seconds: 180),
              ),
            );
            await raf.writeFrom(r.data!);
            t.received += r.data!.length;
            t.segIndex = i + 1;
            break;
          } on DioException catch (e) {
            if (e.type == DioExceptionType.cancel ||
                t.pauseRequested ||
                t.removed)
              rethrow;
            tries++;
            if (tries > 10) rethrow;
            await Future<void>.delayed(Duration(seconds: tries * 2));
          }
        }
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

  Future<void> retry(Task t) async {
    if (t.videoId != null) {
      try {
        _manCache.remove(t.videoId);
        final StreamManifest man = await ytManifest(t.videoId!);
        if (t.merge) {
          final VideoOnlyStreamInfo? vo = pickVideo(man);
          final AudioOnlyStreamInfo? ao = pickAudio(man);
          if (vo != null && ao != null) {
            t.url = vo.url.toString();
            t.audioUrl = ao.url.toString();
            t.total = vo.size.totalBytes;
            t.audioBytes = ao.size.totalBytes;
            t.chunkTotal = (t.total / kChunkBytes).ceil();
          }
        } else if (t.audio) {
          final List<AudioOnlyStreamInfo> au = sortedAudio(man);
          if (au.isNotEmpty) t.url = au.first.url.toString();
        } else if (t.hls) {
          if (man.hls.isNotEmpty) {
            final HlsInfo hls = await resolveHls(
              man.hls.first.url.toString(),
              'https://www.youtube.com/',
            ).timeout(const Duration(seconds: 45));
            if (hls.master && hls.variants.isNotEmpty) {
              t.url = hls.variants.first.url;
            } else if (!hls.master && hls.segments > 0) {
              t.url = hls.url;
            }
          }
        } else if (!t.hls) {
          final List<MuxedStreamInfo> mx = sortedMuxed(man);
          if (mx.isNotEmpty) {
            t.url = mx.first.url.toString();
            t.total = mx.first.size.totalBytes;
          }
        }
      } catch (e) {
        log('refresh: $e');
      }
    }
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
      for (final String? p in <String?>[
        t.part,
        t.videoTemp,
        t.audioTemp,
        '${t.path}.muxtmp',
      ]) {
        if (p == null) continue;
        final File f = File(p);
        if (await f.exists()) await f.delete().catchError((_) => f);
      }
    }());
    save();
    notifyListeners();
    pump();
    snack(
      'أُلغي وحُذفت الملفات المؤقتة',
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
          if (e)
            unawaited(File(t.path).delete().catchError((_) => File(t.path)));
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
      if (await f.exists()) await f.delete().catchError((_) => f);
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
}

final Store store = Store();

// ══════════════════════════════════════════════════════════════════════
//  ودجت مشتركة
// ══════════════════════════════════════════════════════════════════════

Widget chip(String t, Color c) => Container(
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

Widget gradButton(
  String label,
  IconData ic,
  VoidCallback? onTap, {
  List<Color> colors = C.fire,
}) => GestureDetector(
  onTap: onTap,
  behavior: HitTestBehavior.opaque,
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
        Flexible(
          child: Text(
            label,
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

Widget circleBtn(
  IconData ic,
  List<Color> colors,
  double size,
  VoidCallback? onTap,
) => GestureDetector(
  onTap: onTap,
  behavior: HitTestBehavior.opaque,
  child: Container(
    width: size,
    height: size,
    decoration: BoxDecoration(
      shape: BoxShape.circle,
      gradient: grad(colors),
      boxShadow: [BoxShadow(color: op(colors.first, .45), blurRadius: 9)],
    ),
    child: Icon(ic, size: size * .54, color: Colors.white),
  ),
);

Widget ghostBtn(IconData ic, Color c, VoidCallback onTap) => GestureDetector(
  onTap: onTap,
  behavior: HitTestBehavior.opaque,
  child: Container(
    width: 32,
    height: 32,
    decoration: dec(color: op(c, .1), r: 10, border: op(c, .35)),
    child: Icon(ic, color: c, size: 17),
  ),
);

Widget emptyState(
  IconData ic,
  String title,
  String sub, {
  String? act,
  VoidCallback? onAct,
}) => Center(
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

Widget sectionTitle(String t) => Padding(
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
      Expanded(
        child: Text(
          t,
          style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w900),
        ),
      ),
    ],
  ),
);

Future<T?> appSheet<T>(BuildContext c, WidgetBuilder b) =>
    showModalBottomSheet<T>(
      context: c,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      barrierColor: const Color(0xC004060F),
      builder: (x) => Padding(
        padding: EdgeInsets.only(bottom: MediaQuery.of(x).viewInsets.bottom),
        child: Container(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.of(x).size.height * .88,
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
      ),
    );

class PulseBar extends StatefulWidget {
  final List<Color> colors;
  const PulseBar({super.key, this.colors = const [C.amber, C.ember]});
  @override
  State<PulseBar> createState() => _PulseBarState();
}

class _PulseBarState extends State<PulseBar>
    with SingleTickerProviderStateMixin {
  late final AnimationController c = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1100),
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
      opacity: .35 + c.value * .5,
      child: Container(
        decoration: BoxDecoration(
          gradient: grad(widget.colors),
          borderRadius: BorderRadius.circular(9),
        ),
      ),
    ),
  );
}

Widget progressBar(double frac, {List<Color> colors = C.fire, double h = 7}) =>
    ClipRRect(
      borderRadius: BorderRadius.circular(9),
      child: Container(
        height: h,
        color: op(C.line, .5),
        child: frac < 0
            ? PulseBar(colors: colors)
            : TweenAnimationBuilder<double>(
                tween: Tween<double>(
                  begin: 0,
                  end: frac.clamp(0.0, 1.0).toDouble(),
                ),
                duration: const Duration(milliseconds: 420),
                builder: (_, v, __) => Align(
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
                ),
              ),
      ),
    );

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

Widget thumbFallback(Task t) => Container(
  decoration: BoxDecoration(
    gradient: LinearGradient(
      colors: t.audio
          ? [op(C.violet, .5), op(C.cyan, .3)]
          : [op(C.red, .4), op(C.ember, .25)],
    ),
  ),
  child: Icon(
    t.audio ? Icons.music_note_rounded : Icons.movie_rounded,
    color: Colors.white,
    size: 26,
  ),
);

class QuickButton extends StatelessWidget {
  final String id;
  final double size;
  const QuickButton(this.id, {super.key, this.size = 34});
  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: store,
    builder: (_, __) {
      if (store.busy.contains(id)) {
        return Container(
          width: size,
          height: size,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: op(C.red, .16),
            border: Border.all(color: op(C.red, .5)),
          ),
          child: Padding(
            padding: EdgeInsets.all(size * .22),
            child: const CircularProgressIndicator(
              strokeWidth: 2.4,
              color: C.red,
            ),
          ),
        );
      }
      return circleBtn(
        Icons.download_rounded,
        C.fire,
        size,
        () => unawaited(store.quickYoutube(id)),
      );
    },
  );
}

// ══════════════════════════════════════════════════════════════════════
//  الجذر
// ══════════════════════════════════════════════════════════════════════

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

  Future<void> onPop(bool didPop, Object? r) async {
    if (didPop) return;
    if (index == 0 && store.web != null) {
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
      Icons.public_rounded,
      Icons.smart_display_rounded,
      Icons.download_rounded,
      Icons.video_library_rounded,
    ];
    const List<String> labels = ['المتصفح', 'يوتيوب', 'التنزيلات', 'مكتبتي'];
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: onPop,
      child: Scaffold(
        extendBody: true,
        body: IndexedStack(
          index: index,
          children: const [
            BrowserPage(),
            YoutubePage(),
            DownloadsPage(),
            LibraryPage(),
          ],
        ),
        bottomNavigationBar: ListenableBuilder(
          listenable: store,
          builder: (_, __) => SafeArea(
            top: false,
            child: Container(
              margin: const EdgeInsets.fromLTRB(14, 0, 14, 10),
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
              decoration: BoxDecoration(
                color: op(C.card, .97),
                borderRadius: BorderRadius.circular(24),
                border: Border.all(color: C.line),
                boxShadow: [
                  BoxShadow(
                    color: op(Colors.black, .55),
                    blurRadius: 22,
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
                          border: on ? Border.all(color: op(C.red, .4)) : null,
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
                                        borderRadius: BorderRadius.circular(9),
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
          ),
        ),
      ),
    );
  }
}

// ══════════════════════════════════════════════════════════════════════
//  المتصفح — شاشة البداية
// ══════════════════════════════════════════════════════════════════════

const String sniffJs = r'''
(function(){
  if (window.__lq) return; window.__lq = 1;
  var seen = {};
  function rep(u){
    try {
      u = new URL(u, location.href).href;
      if (u.indexOf('http') !== 0 || seen[u]) return;
      if (!/\.(m3u8|mp4|webm|mov|m4v|mkv)(\?|#|$)/i.test(u) &&
          u.indexOf('videoplayback') < 0 &&
          u.indexOf('googlevideo') < 0 &&
          u.indexOf('cdninstagram') < 0 &&
          u.indexOf('fbcdn.net') < 0 &&
          u.indexOf('instagram') < 0) return;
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
            onPageStarted: (u) => setState(() {
              detections.clear();
              current = u;
              ytId = VideoId.parseVideoId(u);
              urlCtrl.text = u;
            }),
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
    } catch (e) {
      store.log('webview: $e');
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
      final bool ytStream =
          d.url.contains('googlevideo') || d.url.contains('videoplayback');
      if (ytStream && ytId != null) return;
      setState(() {
        detections.insert(0, d);
        if (detections.length > 25) detections.removeLast();
      });
    } catch (_) {}
  }

  void load(String input) {
    String u = input.trim();
    if (u.isEmpty) return;
    if (VideoId.parseVideoId(u) != null ||
        u.contains('instagram.com') ||
        !supported) {
      unawaited(store.smartHandle(u));
      return;
    }
    if (!RegExp(r'^https?://').hasMatch(u)) {
      u = (u.contains('.') && !u.contains(' '))
          ? 'https://$u'
          : 'https://www.google.com/search?q=${Uri.encodeComponent(u)}';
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

  Future<void> pasteNow() async {
    final ClipboardData? d = await Clipboard.getData('text/plain');
    final String t = d?.text?.trim() ?? '';
    if (t.isEmpty) {
      snack(
        'الحافظة فارغة — انسخ رابط الفيديو أولًا',
        ic: Icons.content_paste_rounded,
        col: C.amber,
      );
      return;
    }
    urlCtrl.text = t;
    await store.smartHandle(t);
  }

  void grabBest(List<Detected> list) {
    if (ytId != null) {
      unawaited(store.quickYoutube(ytId!));
      return;
    }
    if (list.isEmpty) return;
    Detected d = list.first;
    for (final x in list) {
      if (!x.isHls) {
        d = x;
        break;
      }
    }
    if (d.isHls) {
      unawaited(
        store.grabHls(
          d.url,
          d.title.isEmpty ? Uri.parse(d.url).host : d.title,
          d.page,
        ),
      );
    } else {
      unawaited(
        store.enqueueDirect(
          title: d.title.isEmpty ? Uri.parse(d.url).host : d.title,
          url: d.url,
          referer: d.page,
          ext: d.ext,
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
    final bool browsing = supported && controller != null && current != null;
    final List<Detected> list = detections
        .where((d) => !d.url.toLowerCase().contains('.ts'))
        .toList();
    final bool showPill = browsing && (ytId != null || list.isNotEmpty);
    return SafeArea(
      bottom: false,
      child: Column(
        children: [
          topBar(browsing),
          if (browsing && progress < 100)
            Directionality(
              textDirection: TextDirection.ltr,
              child: progressBar(progress / 100, colors: C.neon, h: 2.5),
            ),
          Expanded(
            child: Stack(
              children: [
                if (browsing)
                  Positioned.fill(child: WebViewWidget(controller: controller!))
                else
                  Positioned.fill(child: homeView()),
                Positioned(
                  bottom: 108,
                  left: 0,
                  right: 0,
                  child: AnimatedSlide(
                    offset: showPill ? Offset.zero : const Offset(0, 1.8),
                    duration: const Duration(milliseconds: 320),
                    curve: Curves.easeOutBack,
                    child: Center(
                      child: ListenableBuilder(
                        listenable: store,
                        builder: (_, __) => downloadPill(list),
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

  Widget topBar(bool browsing) => Padding(
    padding: const EdgeInsets.fromLTRB(10, 8, 10, 6),
    child: Row(
      children: [
        if (browsing)
          IconButton(
            onPressed: () async {
              if (await controller!.canGoBack()) {
                unawaited(controller!.goBack());
              } else {
                goHome();
              }
            },
            icon: const Icon(Icons.arrow_back_rounded, color: C.dim, size: 20),
          )
        else
          Container(
            width: 38,
            height: 38,
            decoration: BoxDecoration(
              gradient: grad(C.fire),
              borderRadius: BorderRadius.circular(12),
            ),
            child: const Icon(
              Icons.bolt_rounded,
              color: Colors.white,
              size: 22,
            ),
          ),
        const SizedBox(width: 8),
        Expanded(
          child: Container(
            height: 42,
            decoration: dec(color: C.card, r: 13),
            child: Directionality(
              textDirection: TextDirection.ltr,
              child: TextField(
                controller: urlCtrl,
                onSubmitted: load,
                textInputAction: TextInputAction.go,
                style: const TextStyle(fontSize: 12.5),
                decoration: const InputDecoration(
                  hintText: 'الصق رابط فيديو أو ابحث…',
                  hintStyle: TextStyle(color: C.dim, fontSize: 12),
                  prefixIcon: Icon(Icons.link_rounded, color: C.cyan, size: 18),
                  border: InputBorder.none,
                  contentPadding: EdgeInsets.symmetric(vertical: 12),
                ),
              ),
            ),
          ),
        ),
        const SizedBox(width: 6),
        circleBtn(Icons.download_rounded, C.fire, 38, pasteNow),
        if (browsing) ...[
          const SizedBox(width: 2),
          IconButton(
            onPressed: () => controller?.reload(),
            icon: const Icon(Icons.refresh_rounded, color: C.dim, size: 20),
          ),
          IconButton(
            onPressed: goHome,
            icon: const Icon(Icons.home_rounded, color: C.dim, size: 20),
          ),
        ] else
          IconButton(
            onPressed: () => appSheet(context, (_) => const SettingsSheet()),
            icon: const Icon(Icons.tune_rounded, color: C.violet),
          ),
      ],
    ),
  );

  Widget downloadPill(List<Detected> list) {
    if (ytId == null && list.isEmpty) return const SizedBox.shrink();
    final bool busy = ytId != null && store.busy.contains(ytId);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
      decoration: BoxDecoration(
        gradient: grad(ytId != null ? C.fire : C.neon),
        borderRadius: BorderRadius.circular(99),
        boxShadow: [
          BoxShadow(
            color: op(ytId != null ? C.red : C.violet, .5),
            blurRadius: 20,
            offset: const Offset(0, 6),
          ),
        ],
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: busy ? null : () => grabBest(list),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (busy)
                    const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(
                        strokeWidth: 2.4,
                        color: Colors.white,
                      ),
                    )
                  else
                    const Icon(
                      Icons.download_rounded,
                      color: Colors.white,
                      size: 20,
                    ),
                  const SizedBox(width: 7),
                  Text(
                    busy
                        ? 'جارٍ التحضير…'
                        : (ytId != null
                              ? 'تنزيل بالصوت'
                              : 'تنزيل الفيديو (${list.length})'),
                    style: const TextStyle(
                      color: Colors.white,
                      fontWeight: FontWeight.w900,
                      fontSize: 13.5,
                    ),
                  ),
                ],
              ),
            ),
          ),
          if (ytId != null)
            GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () => openYtSheet(context, ytId!),
              child: Container(
                width: 34,
                height: 34,
                decoration: BoxDecoration(
                  color: op(Colors.white, .22),
                  shape: BoxShape.circle,
                ),
                child: const Icon(
                  Icons.tune_rounded,
                  color: Colors.white,
                  size: 18,
                ),
              ),
            )
          else if (list.length > 1)
            GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () => appSheet(context, (_) => DetectedSheet(list)),
              child: Container(
                width: 34,
                height: 34,
                decoration: BoxDecoration(
                  color: op(Colors.white, .22),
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
    );
  }

  Widget homeView() => Container(
    color: C.bg,
    child: Stack(
      children: [
        Positioned(top: -130, right: -80, child: glow(320, op(C.violet, .32))),
        Positioned(top: 30, left: -120, child: glow(280, op(C.red, .24))),
        ListView(
          padding: const EdgeInsets.fromLTRB(18, 8, 18, 130),
          children: [
            const Text(
              'لـقـطـة',
              style: TextStyle(
                fontSize: 34,
                fontWeight: FontWeight.w900,
                height: 1.1,
              ),
            ),
            const SizedBox(height: 4),
            const Text(
              'حمّل أي فيديو بالصورة والصوت معًا في ملف واحد',
              style: TextStyle(color: C.dim, fontSize: 13.5, height: 1.7),
            ),
            const SizedBox(height: 14),
            Container(
              padding: const EdgeInsets.all(13),
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  colors: [op(C.green, .18), op(C.cyan, .10)],
                ),
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: op(C.green, .45)),
              ),
              child: const Row(
                children: [
                  Icon(Icons.merge_type_rounded, color: C.green, size: 24),
                  SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      'يوتيوب يفصل الصورة عن الصوت — التطبيق ينزّلهما ثم يدمجهما تلقائيًا في MP4 واحد يعمل بالصوت.',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        height: 1.7,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 14),
            Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  colors: [op(C.violet, .22), op(C.cyan, .12)],
                ),
                borderRadius: BorderRadius.circular(18),
                border: Border.all(color: op(C.violet, .45)),
              ),
              child: Row(
                children: [
                  const Icon(
                    Icons.content_paste_go_rounded,
                    color: C.cyan,
                    size: 26,
                  ),
                  const SizedBox(width: 12),
                  const Expanded(
                    child: Text(
                      'انسخ رابط الفيديو ثم اضغط الزر — يبدأ التنزيل فورًا',
                      style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w700,
                        height: 1.6,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  GestureDetector(
                    onTap: pasteNow,
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 15,
                        vertical: 9,
                      ),
                      decoration: BoxDecoration(
                        gradient: grad(C.fire),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: const Text(
                        'لصق وتنزيل',
                        style: TextStyle(
                          color: Colors.white,
                          fontWeight: FontWeight.w900,
                          fontSize: 12.5,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 20),
            Row(
              children: [
                const Expanded(
                  child: Text(
                    'المنصات',
                    style: TextStyle(fontSize: 17, fontWeight: FontWeight.w900),
                  ),
                ),
                chip('${sites.length} منصة', C.cyan),
              ],
            ),
            const SizedBox(height: 12),
            GridView.count(
              crossAxisCount: 3,
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              mainAxisSpacing: 14,
              crossAxisSpacing: 12,
              childAspectRatio: .74,
              children: [
                for (final Site s in sites)
                  GestureDetector(
                    onTap: () => load(s.url),
                    child: Column(
                      children: [
                        Container(
                          width: 60,
                          height: 60,
                          decoration: BoxDecoration(
                            gradient: grad(s.colors),
                            borderRadius: BorderRadius.circular(19),
                            boxShadow: [
                              BoxShadow(
                                color: op(s.colors.first, .40),
                                blurRadius: 14,
                                offset: const Offset(0, 5),
                              ),
                            ],
                          ),
                          child: Icon(s.icon, color: Colors.white, size: 28),
                        ),
                        const SizedBox(height: 6),
                        Text(
                          s.name,
                          textAlign: TextAlign.center,
                          style: const TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                        Text(
                          s.note,
                          textAlign: TextAlign.center,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 9, color: C.dim),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          ],
        ),
      ],
    ),
  );

  Widget glow(double s, Color c) => Container(
    width: s,
    height: s,
    decoration: BoxDecoration(
      shape: BoxShape.circle,
      gradient: RadialGradient(colors: [c, op(c, 0)]),
    ),
  );
}

class DetectedSheet extends StatelessWidget {
  final List<Detected> items;
  const DetectedSheet(this.items, {super.key});
  @override
  Widget build(BuildContext context) => Column(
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
                if (d.isHls) {
                  unawaited(
                    store.grabHls(
                      d.url,
                      d.title.isEmpty ? Uri.parse(d.url).host : d.title,
                      d.page,
                    ),
                  );
                } else {
                  unawaited(
                    store.enqueueDirect(
                      title: d.title.isEmpty ? Uri.parse(d.url).host : d.title,
                      url: d.url,
                      referer: d.page,
                      ext: d.ext,
                    ),
                  );
                }
              },
              child: Container(
                padding: const EdgeInsets.all(11),
                decoration: dec(color: C.card, r: 13),
                child: Row(
                  children: [
                    chip(
                      d.isHls ? 'HLS' : d.ext.toUpperCase(),
                      d.isHls ? C.amber : C.cyan,
                    ),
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
                    const Icon(Icons.download_rounded, color: C.red, size: 19),
                  ],
                ),
              ),
            ),
          ),
        ),
    ],
  );
}

// ══════════════════════════════════════════════════════════════════════
//  يوتيوب
// ══════════════════════════════════════════════════════════════════════

class YoutubePage extends StatefulWidget {
  const YoutubePage({super.key});
  @override
  State<YoutubePage> createState() => _YoutubePageState();
}

class _YoutubePageState extends State<YoutubePage> {
  final TextEditingController ctrl = TextEditingController();
  Timer? _trendTimer;
  @override
  void initState() {
    super.initState();
    _trendTimer = Timer(const Duration(milliseconds: 400), () {
      if (store.query == null && store.results.isEmpty && !store.searching)
        unawaited(store.search('ترند اليوم'));
    });
  }

  @override
  void dispose() {
    _trendTimer?.cancel();
    ctrl.dispose();
    super.dispose();
  }

  void submit(String q) {
    q = q.trim();
    if (q.isEmpty) return;
    final String? id = VideoId.parseVideoId(q);
    if (id != null) {
      openYtSheet(context, id);
    } else {
      unawaited(store.search(q));
    }
  }

  @override
  Widget build(BuildContext context) => SafeArea(
    bottom: false,
    child: ListenableBuilder(
      listenable: store,
      builder: (_, __) {
        final double w = MediaQuery.of(context).size.width;
        final int cols = w > 900 ? 4 : (w > 620 ? 3 : 2);
        return Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 14, 16, 6),
              child: Row(
                children: [
                  const Expanded(
                    child: Text(
                      'يوتيوب',
                      style: TextStyle(
                        fontSize: 24,
                        fontWeight: FontWeight.w900,
                      ),
                    ),
                  ),
                  chip('صورة + صوت', C.green),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
              child: Container(
                decoration: dec(color: C.card, r: 16),
                child: TextField(
                  controller: ctrl,
                  onSubmitted: submit,
                  textInputAction: TextInputAction.search,
                  style: const TextStyle(fontSize: 14),
                  decoration: InputDecoration(
                    hintText: 'ابحث في يوتيوب أو الصق رابط…',
                    hintStyle: const TextStyle(color: C.dim, fontSize: 12.5),
                    prefixIcon: const Icon(Icons.search_rounded, color: C.red),
                    suffixIcon: IconButton(
                      onPressed: () async {
                        final ClipboardData? d = await Clipboard.getData(
                          'text/plain',
                        );
                        final String t = d?.text?.trim() ?? '';
                        if (t.isNotEmpty) {
                          ctrl.text = t;
                          submit(t);
                        }
                      },
                      icon: const Icon(
                        Icons.content_paste_rounded,
                        color: C.cyan,
                        size: 19,
                      ),
                    ),
                    border: InputBorder.none,
                    contentPadding: const EdgeInsets.symmetric(vertical: 14),
                  ),
                ),
              ),
            ),
            Expanded(child: body(cols)),
          ],
        );
      },
    ),
  );

  Widget body(int cols) {
    if (store.searching)
      return const Center(child: CircularProgressIndicator(color: C.red));
    if (store.searchError != null) {
      return emptyState(
        Icons.wifi_off_rounded,
        'تعذر الجلب',
        store.searchError!,
        act: 'إعادة',
        onAct: () => store.search(store.query ?? 'ترند اليوم'),
      );
    }
    if (store.results.isEmpty) {
      return emptyState(
        Icons.search_rounded,
        'ابحث عن فيديو',
        'اكتب كلمة أو الصق رابط يوتيوب.',
        act: 'رائج الآن',
        onAct: () => store.search('ترند اليوم'),
      );
    }
    return GridView.builder(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 120),
      gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: cols,
        childAspectRatio: .74,
        crossAxisSpacing: 12,
        mainAxisSpacing: 12,
      ),
      itemCount: store.results.length,
      itemBuilder: (_, k) => VideoCard(store.results[k]),
    );
  }
}

class VideoCard extends StatelessWidget {
  final VideoItem v;
  const VideoCard(this.v, {super.key});
  @override
  Widget build(BuildContext context) => Material(
    color: C.surface,
    borderRadius: BorderRadius.circular(18),
    child: InkWell(
      borderRadius: BorderRadius.circular(18),
      onTap: () => openYtSheet(context, v.id),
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
                          color: op(Colors.black, .74),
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
                    height: 34,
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
                  const SizedBox(height: 6),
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
                      const SizedBox(width: 6),
                      QuickButton(v.id, size: 34),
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

void openYtSheet(BuildContext c, String id) => appSheet(c, (_) => YtSheet(id));

class YtSheet extends StatefulWidget {
  final String id;
  const YtSheet(this.id, {super.key});
  @override
  State<YtSheet> createState() => _YtSheetState();
}

class _YtSheetState extends State<YtSheet> {
  late Future<List<dynamic>> future = load();
  List<HlsVariant>? hls;
  bool hlsLoading = false;
  String? hlsError;
  int maxH = 1080;

  Future<List<dynamic>> load() async {
    final Video v = await store.ytVideo(widget.id);
    final StreamManifest m = await store.ytManifest(widget.id);
    return [v, m];
  }

  Future<void> loadHls(StreamManifest m) async {
    if (m.hls.isEmpty) {
      setState(() => hlsError = 'لا تتوفر جودات HLS لهذا الفيديو');
      return;
    }
    setState(() {
      hlsLoading = true;
      hlsError = null;
    });
    try {
      final HlsInfo info = await store
          .resolveHls(m.hls.first.url.toString(), 'https://www.youtube.com/')
          .timeout(const Duration(seconds: 20));
      if (!mounted) return;
      setState(() {
        hls = info.master
            ? info.variants
            : <HlsVariant>[HlsVariant(info.url, 'HLS', 0, 480)];
        hlsLoading = false;
        if (hls != null && hls!.isEmpty) hlsError = 'لم تُعثر على جودات';
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        hlsLoading = false;
        hlsError = errText(e);
      });
    }
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<List<dynamic>>(
    future: future,
    builder: (_, s) {
      if (s.connectionState != ConnectionState.done) {
        return const Padding(
          padding: EdgeInsets.all(30),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              CircularProgressIndicator(color: C.red),
              SizedBox(height: 14),
              Text(
                'جارٍ جلب الجودات…',
                style: TextStyle(color: C.dim, fontSize: 12),
              ),
            ],
          ),
        );
      }
      if (s.hasError) {
        return emptyState(
          Icons.error_rounded,
          'تعذر الجلب',
          errText(s.error!),
          act: 'إعادة',
          onAct: () => setState(() => future = load()),
        );
      }
      final Video v = s.data![0] as Video;
      final StreamManifest man = s.data![1] as StreamManifest;
      final List<MuxedStreamInfo> mx = store.sortedMuxed(man);
      final List<VideoOnlyStreamInfo> vo = store
          .sortedVideo(man)
          .where((x) => x.container.name == 'mp4')
          .toList();
      final AudioOnlyStreamInfo? ao = store.pickAudio(man);
      final List<AudioOnlyStreamInfo> au = store.sortedAudio(man);
      final bool canMerge = vo.isNotEmpty && ao != null;

      return Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(12),
                child: SizedBox(
                  width: 112,
                  height: 66,
                  child: Image.network(
                    v.thumbnails.highResUrl,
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
          ListenableBuilder(
            listenable: store,
            builder: (_, __) {
              if (store.busy.contains(widget.id)) {
                return Container(
                  width: double.infinity,
                  padding: const EdgeInsets.symmetric(vertical: 14),
                  decoration: BoxDecoration(
                    color: op(C.red, .16),
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: op(C.red, .5)),
                  ),
                  child: const Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(
                          strokeWidth: 2.4,
                          color: C.red,
                        ),
                      ),
                      SizedBox(width: 10),
                      Text(
                        'جارٍ التحضير…',
                        style: TextStyle(
                          fontWeight: FontWeight.w900,
                          fontSize: 14,
                        ),
                      ),
                    ],
                  ),
                );
              }
              return gradButton(
                'تنزيل سريع — صورة + صوت',
                Icons.bolt_rounded,
                () {
                  Navigator.pop(context);
                  unawaited(store.quickYoutube(widget.id));
                },
              );
            },
          ),
          if (canMerge) ...[
            sectionTitle('🎬 صورة + صوت (دمج تلقائي)'),
            const Text(
              'يُنزّل الفيديو والصوت منفصلين ثم يُدمجان في ملف MP4 واحد.',
              style: TextStyle(color: C.dim, fontSize: 11.5, height: 1.7),
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              children: [
                for (final int h in <int>[360, 720, 1080])
                  GestureDetector(
                    onTap: () => setState(() => maxH = h),
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 7,
                      ),
                      decoration: BoxDecoration(
                        gradient: maxH == h ? grad(C.mint) : null,
                        color: maxH == h ? null : C.card,
                        borderRadius: BorderRadius.circular(11),
                        border: Border.all(
                          color: maxH == h ? Colors.transparent : C.line,
                        ),
                      ),
                      child: Text(
                        'حتى ${h}p',
                        style: TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w800,
                          color: maxH == h ? Colors.white : C.dim,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 10),
            for (final VideoOnlyStreamInfo x
                in vo.where((x) => x.videoResolution.height <= maxH).take(4))
              optionTile(
                Icons.merge_type_rounded,
                C.mint,
                '${x.videoResolution.height}p • MP4 + صوت',
                '${fSize(x.size.totalBytes)} + ${fSize(ao.size.totalBytes)} → ملف واحد',
                () {
                  Navigator.pop(context);
                  unawaited(store.enqueueMerge(v, x, ao));
                },
              ),
          ],
          if (mx.isNotEmpty) ...[
            sectionTitle('📦 بث مدمج جاهز'),
            for (final MuxedStreamInfo m in mx)
              optionTile(
                Icons.videocam_rounded,
                C.fire,
                '${m.qualityLabel} • ${m.container.name.toUpperCase()}',
                fSize(m.size.totalBytes),
                () {
                  Navigator.pop(context);
                  unawaited(
                    store.enqueueStream(v, m, m.qualityLabel, audio: false),
                  );
                },
              ),
          ],
          if (man.hls.isNotEmpty) ...[
            sectionTitle('⚡ جودات HLS (مدمجة)'),
            if (hls == null && !hlsLoading)
              gradButton(
                'جلب الجودات العالية',
                Icons.layers_rounded,
                () => loadHls(man),
                colors: C.neon,
              ),
            if (hlsLoading)
              const Padding(
                padding: EdgeInsets.all(16),
                child: Center(child: CircularProgressIndicator(color: C.cyan)),
              ),
            if (hlsError != null)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(
                  hlsError!,
                  style: const TextStyle(color: C.amber, fontSize: 12),
                ),
              ),
            if (hls != null)
              for (final HlsVariant vv in hls!)
                optionTile(
                  Icons.layers_rounded,
                  C.neon,
                  '${vv.label} • HLS',
                  'يُدمج تلقائيًا أثناء التنزيل',
                  () {
                    Navigator.pop(context);
                    unawaited(() async {
                      try {
                        await store.enqueueHlsTask(
                          vv.url,
                          v.title,
                          vv.label,
                          thumb: v.thumbnails.highResUrl,
                          videoId: widget.id,
                          referer: 'https://www.youtube.com/',
                        );
                      } catch (e) {
                        snack(errText(e), ic: Icons.error_rounded, col: C.red);
                      }
                    }());
                  },
                ),
          ],
          if (au.isNotEmpty) sectionTitle('🎵 صوت فقط (اختياري)'),
          for (final AudioOnlyStreamInfo a in au.take(2))
            optionTile(
              Icons.graphic_eq_rounded,
              C.neon,
              'صوت ${a.bitrate.bitsPerSecond ~/ 1000}k • ${a.container.name.toUpperCase()}',
              fSize(a.size.totalBytes),
              () {
                Navigator.pop(context);
                unawaited(
                  store.enqueueStream(
                    v,
                    a,
                    'صوت ${a.bitrate.bitsPerSecond ~/ 1000}k',
                    audio: true,
                  ),
                );
              },
            ),
        ],
      );
    },
  );

  Widget optionTile(
    IconData ic,
    List<Color> col,
    String t,
    String sub,
    VoidCallback onTap,
  ) => Padding(
    padding: const EdgeInsets.only(bottom: 9),
    child: Material(
      color: C.card,
      borderRadius: BorderRadius.circular(14),
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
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
                      t,
                      style: const TextStyle(
                        fontWeight: FontWeight.w800,
                        fontSize: 13,
                      ),
                    ),
                    Text(
                      sub,
                      style: const TextStyle(color: C.dim, fontSize: 10.5),
                    ),
                  ],
                ),
              ),
              circleBtn(Icons.download_rounded, col, 32, onTap),
            ],
          ),
        ),
      ),
    ),
  );
}

// ══════════════════════════════════════════════════════════════════════
//  التنزيلات
// ══════════════════════════════════════════════════════════════════════

class DownloadsPage extends StatelessWidget {
  const DownloadsPage({super.key});
  @override
  Widget build(BuildContext context) => SafeArea(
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
            'الصق رابط فيديو من شاشة المتصفح واضغط تنزيل.',
            act: 'افتح المتصفح',
            onAct: () => tabIdx.value = 0,
          );
        }
        final bool anyRun = a.any((t) => t.running || t.state == TS.queued);
        final bool anyPause = a.any((t) => t.state == TS.paused);
        return ListView(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 120),
          children: [
            Row(
              children: [
                const Expanded(
                  child: Text(
                    'التنزيلات',
                    style: TextStyle(fontSize: 23, fontWeight: FontWeight.w900),
                  ),
                ),
                if (store.totalSpeed > 0)
                  chip('⚡ ${fSpeed(store.totalSpeed)}', C.green),
                const SizedBox(width: 6),
                if (anyRun)
                  IconButton(
                    onPressed: store.pauseAll,
                    icon: const Icon(
                      Icons.pause_circle_outline_rounded,
                      color: C.amber,
                    ),
                  )
                else if (anyPause)
                  IconButton(
                    onPressed: store.resumeAll,
                    icon: const Icon(
                      Icons.play_circle_outline_rounded,
                      color: C.green,
                    ),
                  ),
              ],
            ),
            if (a.isNotEmpty) sectionTitle('نشطة (${a.length})'),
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

class TaskCard extends StatelessWidget {
  final Task t;
  const TaskCard(this.t, {super.key});
  @override
  Widget build(BuildContext context) {
    final String label = t.merging ? 'جارٍ الدمج' : (tsLabel[t.state] ?? '');
    final Color col = t.merging ? C.violet : (tsColor[t.state] ?? C.dim);
    String stats;
    if (t.merging) {
      stats = 'بناء ملف MP4 بالصورة والصوت…';
    } else if (t.hls) {
      stats = 'مقطع ${t.segIndex}/${t.segCount} • ${fSize(t.received)}';
    } else if (t.chunkTotal > 0) {
      stats =
          '${t.stage.isNotEmpty ? '${t.stage} • ' : ''}جزء ${math.min(t.chunkIndex + 1, t.chunkTotal)}/${t.chunkTotal} • ${fSize(t.received)} / ${fSize(t.total)}';
    } else {
      stats =
          '${t.stage.isNotEmpty ? '${t.stage} • ' : ''}${fSize(t.received)}${t.total > 0 ? ' / ${fSize(t.total)}' : ''}';
    }
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.all(12),
      decoration: dec(
        r: 18,
        border: t.running ? op(t.merging ? C.violet : C.red, .35) : null,
      ),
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
                      spacing: 5,
                      runSpacing: 4,
                      children: [
                        chip(t.quality, C.violet),
                        chip(label, col),
                        if (!t.audio) chip('صوت ✓', C.green),
                        if (t.merge) chip('دمج', C.cyan),
                      ],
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
                if (!t.merging)
                  circleBtn(
                    t.running || t.state == TS.queued
                        ? Icons.pause_rounded
                        : Icons.play_arrow_rounded,
                    t.running || t.state == TS.queued
                        ? [C.amber, C.ember]
                        : C.mint,
                    34,
                    () => t.running || t.state == TS.queued
                        ? store.pause(t)
                        : store.resume(t),
                  )
                else
                  Container(
                    width: 34,
                    height: 34,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: op(C.violet, .18),
                    ),
                    child: const Padding(
                      padding: EdgeInsets.all(7),
                      child: CircularProgressIndicator(
                        strokeWidth: 2.4,
                        color: C.violet,
                      ),
                    ),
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
                colors: t.merging
                    ? C.neon
                    : (t.state == TS.paused ? [C.amber, C.ember] : C.fire),
              ),
            ),
            const SizedBox(height: 6),
            Directionality(
              textDirection: TextDirection.ltr,
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      stats,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(color: C.dim, fontSize: 10.5),
                    ),
                  ),
                  if (t.running && !t.merging) ...[
                    const SizedBox(width: 6),
                    Text(
                      fSpeed(t.speed),
                      style: const TextStyle(
                        color: C.green,
                        fontSize: 10.5,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    if (t.remaining > 0) ...[
                      const Text(
                        '  •  ',
                        style: TextStyle(color: C.dim, fontSize: 10.5),
                      ),
                      Text(
                        fEta(t.speed, t.remaining),
                        style: const TextStyle(color: C.dim, fontSize: 10.5),
                      ),
                    ],
                  ] else if (t.state == TS.failed && t.error != null)
                    Flexible(
                      child: Text(
                        t.error!,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(color: C.red, fontSize: 10.5),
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

// ══════════════════════════════════════════════════════════════════════
//  المكتبة
// ══════════════════════════════════════════════════════════════════════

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
        ok ? 'تمت إعادة التسمية' : 'تعذرت',
        ic: ok ? Icons.check_circle_rounded : Icons.error_rounded,
        col: ok ? C.green : C.red,
      );
    }
  }

  void itemSheet(Task t) {
    appSheet(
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
            '${fSize(t.total)} • ${t.quality} • ${t.ext.toUpperCase()}',
            style: const TextStyle(color: C.dim, fontSize: 11),
          ),
          const SizedBox(height: 12),
          action(Icons.play_arrow_rounded, C.green, 'تشغيل', () {
            Navigator.pop(c);
            openPlayer(path: t.path, title: t.title, audio: t.audio);
          }),
          action(
            Icons.drive_file_rename_outline_rounded,
            C.amber,
            'إعادة تسمية',
            () {
              Navigator.pop(c);
              unawaited(renameFlow(t));
            },
          ),
          action(Icons.folder_open_rounded, C.violet, 'فتح بمشغل خارجي', () {
            Navigator.pop(c);
            unawaited(openExt(t.path));
          }),
          action(Icons.copy_rounded, C.cyan, 'نسخ مسار الملف', () {
            Navigator.pop(c);
            unawaited(Clipboard.setData(ClipboardData(text: t.path)));
            snack('نُسخ المسار', ic: Icons.copy_rounded, col: C.cyan);
          }),
          action(Icons.delete_rounded, C.red, 'حذف (مع تراجع)', () {
            Navigator.pop(c);
            store.deleteWithUndo(t);
          }),
        ],
      ),
    );
  }

  Widget action(IconData i, Color c, String l, VoidCallback onTap) => Padding(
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

  @override
  Widget build(BuildContext context) => SafeArea(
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
                      'كل ما يكتمل تنزيله يظهر هنا ويعمل بلا إنترنت.',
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
                                        borderRadius: BorderRadius.circular(11),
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
                                              '${fSize(t.total)} • ${t.quality}${t.audio ? '' : ' • صوت ✓'}',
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

// ══════════════════════════════════════════════════════════════════════
//  المشغّل
// ══════════════════════════════════════════════════════════════════════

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

class _PlayerPageState extends State<PlayerPage> with WidgetsBindingObserver {
  static const MethodChannel _backgroundChannel = MethodChannel(
    'download/background_playback',
  );
  VideoPlayerController? c;
  bool ready = false, failed = false, showUi = true;
  double speed = 1;
  Timer? hideTimer;
  bool _backgroundServiceStarted = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(initPlayer());
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && c?.value.isPlaying == true) {
      return;
    }
  }

  Future<void> startBackgroundPlayback() async {
    if (_backgroundServiceStarted) return;
    await WakelockPlus.enable();
    try {
      await _backgroundChannel.invokeMethod<void>('start', {
        'title': widget.title,
      });
      _backgroundServiceStarted = true;
    } catch (e) {
      store.log('background playback: $e');
    }
  }

  Future<void> stopBackgroundPlayback() async {
    await WakelockPlus.disable();
    if (!_backgroundServiceStarted) return;
    try {
      await _backgroundChannel.invokeMethod<void>('stop');
    } catch (e) {
      store.log('stop background playback: $e');
    }
    _backgroundServiceStarted = false;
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
      await startBackgroundPlayback();
      if (!mounted) return;
      setState(() => ready = true);
      scheduleHide();
    } catch (e) {
      store.log('player: $e');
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
    WidgetsBinding.instance.removeObserver(this);
    hideTimer?.cancel();
    unawaited(stopBackgroundPlayback());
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
    final bool audioOnly = widget.audio || (v != null && v.aspectRatio <= 0);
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
                  ? const Center(child: CircularProgressIndicator(color: C.red))
                  : playerView(v!, pos, dur, posMs, maxMs, audioOnly)),
      ),
    );
  }

  Widget failView() => Center(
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
            'لا يمكن التشغيل داخل التطبيق — افتحه بمشغل خارجي.',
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

  Widget playerView(
    VideoPlayerValue v,
    Duration pos,
    Duration dur,
    double posMs,
    double maxMs,
    bool audioOnly,
  ) => Stack(
    children: [
      Center(
        child: audioOnly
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
                            BoxShadow(color: op(C.violet, .5), blurRadius: 40),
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
              Container(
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
                        icon: const Icon(
                          Icons.arrow_back_rounded,
                          color: Colors.white,
                        ),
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
              ),
              const Spacer(),
              if (!audioOnly)
                Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    seekBtn(Icons.replay_10_rounded, () {
                      unawaited(
                        c!.seekTo(
                          c!.value.position - const Duration(seconds: 10),
                        ),
                      );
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
                          boxShadow: [
                            BoxShadow(color: op(C.red, .5), blurRadius: 24),
                          ],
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
                      unawaited(
                        c!.seekTo(
                          c!.value.position + const Duration(seconds: 10),
                        ),
                      );
                      scheduleHide();
                    }),
                  ],
                ),
              const Spacer(),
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
                                  c?.seekTo(
                                        Duration(milliseconds: x.toInt()),
                                      ) ??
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
                              if (audioOnly)
                                circleBtn(
                                  (c?.value.isPlaying ?? false)
                                      ? Icons.pause_rounded
                                      : Icons.play_arrow_rounded,
                                  C.fire,
                                  40,
                                  togglePlay,
                                ),
                              if (audioOnly) const Spacer(),
                              PopupMenuButton<double>(
                                initialValue: speed,
                                color: C.card,
                                onSelected: (s) {
                                  setState(() => speed = s);
                                  unawaited(
                                    c?.setPlaybackSpeed(s) ??
                                        Future<void>.value(),
                                  );
                                },
                                itemBuilder: (_) => [
                                  for (final double s in [
                                    0.5,
                                    1.0,
                                    1.25,
                                    1.5,
                                    2.0,
                                  ])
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
              ),
            ],
          ),
        ),
      ),
    ],
  );

  Widget seekBtn(IconData i, VoidCallback onTap) => GestureDetector(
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

// ══════════════════════════════════════════════════════════════════════
//  الإعدادات + التشخيص
// ══════════════════════════════════════════════════════════════════════

class SettingsSheet extends StatelessWidget {
  const SettingsSheet({super.key});
  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: store,
    builder: (_, __) => Column(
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
                    style: TextStyle(fontSize: 19, fontWeight: FontWeight.w900),
                  ),
                  Text(
                    'الإصدار 9.0 — دمج الصورة والصوت',
                    style: TextStyle(color: C.dim, fontSize: 11),
                  ),
                ],
              ),
            ),
          ],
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
                  unawaited(Clipboard.setData(ClipboardData(text: store.dir)));
                  snack('نُسخ المسار', ic: Icons.copy_rounded, col: C.cyan);
                },
                icon: const Icon(Icons.copy_rounded, color: C.cyan, size: 18),
              ),
            ],
          ),
        ),
        sectionTitle('سجل التشخيص'),
        Container(
          width: double.infinity,
          padding: const EdgeInsets.all(12),
          decoration: dec(color: C.card, r: 13),
          child: store.logs.isEmpty
              ? const Text(
                  'لا أخطاء مسجلة — كل شيء يعمل.',
                  style: TextStyle(color: C.green, fontSize: 12),
                )
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    for (final String l in store.logs.take(12))
                      Padding(
                        padding: const EdgeInsets.only(bottom: 5),
                        child: Directionality(
                          textDirection: TextDirection.ltr,
                          child: Text(
                            l,
                            style: const TextStyle(
                              color: C.dim,
                              fontSize: 10,
                              height: 1.5,
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
        ),
        const SizedBox(height: 12),
        gradButton(
          'مسح كل الملفات المكتملة',
          Icons.delete_sweep_rounded,
          () async {
            final bool ok = await confirmBox(
              context,
              'مسح المكتملة',
              'سيُحذف كل ملفات المكتبة نهائيًا. متأكد؟',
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
          colors: [C.red, C.ember],
        ),
        const SizedBox(height: 14),
        const Text(
          '⚖️ نزّل فقط ما تملك حق تنزيله. الدمج يتم داخل الجهاز بالكامل بلا خدمات خارجية.',
          style: TextStyle(color: C.dim, fontSize: 11, height: 1.9),
        ),
      ],
    ),
  );
}
