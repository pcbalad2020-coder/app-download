// ══════════════════════════════════════════════════════════════════════
//  lib/main.dart — طرب v14  (مشغّل مصغّر + كل الجودات + دمج محسّن)
//
//  ⚠️ Ctrl+A → Delete → الصق هذا الملف كله → Ctrl+S
//     flutter clean && flutter pub get && flutter run
//
//  ▸ AndroidManifest.xml:
//    <uses-permission android:name="android.permission.INTERNET"/>
//    <uses-permission android:name="android.permission.ACCESS_NETWORK_STATE"/>
//    <uses-permission android:name="android.permission.WAKE_LOCK"/>
//    داخل <application>: android:usesCleartextTraffic="true"
//  ▸ android/gradle.properties: kotlin.incremental=false
// ══════════════════════════════════════════════════════════════════════

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:dio/dio.dart';
import 'package:path_provider/path_provider.dart';
import 'package:webview_flutter/webview_flutter.dart';
import 'package:video_player/video_player.dart';
import 'package:open_filex/open_filex.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

import 'download_api.dart';

const String uaMobile =
    'Mozilla/5.0 (Linux; Android 14; Pixel 8) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/124.0.0.0 Mobile Safari/537.36';
const int kChunk = 4 * 1024 * 1024;

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  try {
    await store.init();
  } catch (e) {
    store.log('init: $e');
  }
  runApp(const TarabApp());
}

// ══════════════════ مُدمِج MP4 (صورة + صوت → ملف واحد) ══════════════════
//  يدعم ملفات يوتيوب المجزّأة (DASH / fragmented MP4) والعادية معًا.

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
  ByteData.sublistView(b).setUint32(0, v & 0xFFFFFFFF);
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
  if (len + 8 <= 0xFFFFFFFF) {
    return _cat(<Uint8List>[_u32(len + 8), _tag('mdat')]);
  }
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

class _Moof {
  final int start;
  final Uint8List bytes;
  const _Moof(this.start, this.bytes);
}

class _Src {
  Uint8List? moov;
  final List<_Moof> moofs = <_Moof>[];
}

/// يقرأ صناديق المستوى الأعلى فقط (moov و moof) بدون تحميل الملف كله بالذاكرة
Future<_Src> _scan(String path) async {
  final _Src s = _Src();
  final RandomAccessFile r = await File(path).open();
  try {
    final int len = await r.length();
    int p = 0;
    while (p + 8 <= len) {
      await r.setPosition(p);
      final Uint8List h = await r.read(16);
      if (h.length < 8) break;
      final ByteData bd = ByteData.sublistView(h);
      int size = bd.getUint32(0);
      final String type = String.fromCharCodes(h.sublist(4, 8));
      if (size == 1) {
        if (h.length < 16) break;
        size = bd.getUint64(8);
      } else if (size == 0) {
        size = len - p;
      }
      if (size < 8 || p + size > len) break;
      if (type == 'moov' || type == 'moof') {
        await r.setPosition(p);
        final Uint8List body = await r.read(size);
        if (type == 'moov') {
          s.moov ??= body;
        } else {
          s.moofs.add(_Moof(p, body));
        }
      }
      p += size;
    }
  } finally {
    await r.close();
  }
  return s;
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

List<int> _trexOf(Uint8List d, _B moov, int tid) {
  final _B? mvex = _find(_boxes(d, moov.ps, moov.pe), 'mvex');
  if (mvex != null) {
    for (final _B b in _boxes(d, mvex.ps, mvex.pe)) {
      if (b.type != 'trex') continue;
      final ByteData x = ByteData.sublistView(d, b.ps, b.pe);
      if (x.getUint32(4) == tid) {
        return <int>[x.getUint32(12), x.getUint32(16), x.getUint32(20)];
      }
    }
  }
  return <int>[0, 0, 0];
}

/// ملف مجزّأ: نقرأ العينات من moof/trun ونبني جداول stbl عادية
_T? _readFrag(
  Uint8List d,
  _B trak,
  _B stsd,
  int ts,
  List<_Moof> moofs,
  List<int> dflt,
  int tid,
) {
  final List<int> durs = <int>[], ctos = <int>[];
  final List<bool> sync = <bool>[];
  final List<_S> ss = <_S>[];
  bool anyCto = false, anyNeg = false, anyNonSync = false;
  for (final _Moof mf in moofs) {
    final Uint8List b = mf.bytes;
    for (final _B traf in _boxes(b, 8, b.length)) {
      if (traf.type != 'traf') continue;
      final List<_B> tb = _boxes(b, traf.ps, traf.pe);
      final _B? tfhd = _find(tb, 'tfhd');
      if (tfhd == null) continue;
      final ByteData th = ByteData.sublistView(b, tfhd.ps, tfhd.pe);
      final int tf = th.getUint32(0) & 0xFFFFFF;
      if (th.getUint32(4) != tid) continue;
      int o = 8;
      int base = mf.start;
      if ((tf & 0x1) != 0) {
        base = th.getUint64(o);
        o += 8;
      }
      if ((tf & 0x2) != 0) o += 4;
      int dDur = dflt[0], dSize = dflt[1], dFlags = dflt[2];
      if ((tf & 0x8) != 0) {
        dDur = th.getUint32(o);
        o += 4;
      }
      if ((tf & 0x10) != 0) {
        dSize = th.getUint32(o);
        o += 4;
      }
      if ((tf & 0x20) != 0) {
        dFlags = th.getUint32(o);
        o += 4;
      }
      int cursor = base;
      for (final _B tr in tb) {
        if (tr.type != 'trun') continue;
        final ByteData td = ByteData.sublistView(b, tr.ps, tr.pe);
        final int head = td.getUint32(0);
        final int ver = head >> 24;
        final int fl = head & 0xFFFFFF;
        final int n = td.getUint32(4);
        int q = 8;
        if ((fl & 0x1) != 0) {
          cursor = base + td.getInt32(q);
          q += 4;
        }
        int? first;
        if ((fl & 0x4) != 0) {
          first = td.getUint32(q);
          q += 4;
        }
        for (int i = 0; i < n; i++) {
          int du = dDur, sz = dSize, sf = dFlags, co = 0;
          if ((fl & 0x100) != 0) {
            du = td.getUint32(q);
            q += 4;
          }
          if ((fl & 0x200) != 0) {
            sz = td.getUint32(q);
            q += 4;
          }
          if ((fl & 0x400) != 0) {
            sf = td.getUint32(q);
            q += 4;
          } else if (i == 0 && first != null) {
            sf = first;
          }
          if ((fl & 0x800) != 0) {
            co = ver == 1 ? td.getInt32(q) : td.getUint32(q);
            q += 4;
          }
          ss.add(_S(sz, cursor));
          cursor += sz;
          durs.add(du);
          ctos.add(co);
          final bool ns = (sf & 0x10000) != 0;
          sync.add(!ns);
          if (ns) anyNonSync = true;
          if (co != 0) {
            anyCto = true;
            if (co < 0) anyNeg = true;
          }
        }
      }
    }
  }
  if (ss.isEmpty) return null;

  Uint8List runs(List<int> v) {
    final List<Uint8List> e = <Uint8List>[];
    int cnt = 0, last = 0, entries = 0;
    for (final int x in v) {
      if (cnt > 0 && x == last) {
        cnt++;
      } else {
        if (cnt > 0) {
          e.add(_u32(cnt));
          e.add(_u32(last));
          entries++;
        }
        last = x;
        cnt = 1;
      }
    }
    if (cnt > 0) {
      e.add(_u32(cnt));
      e.add(_u32(last));
      entries++;
    }
    return _cat(<Uint8List>[_u32(entries), ...e]);
  }

  final Uint8List stts = _full('stts', runs(durs));
  Uint8List? ctts;
  if (anyCto) {
    ctts = _box(
      'ctts',
      _cat(<Uint8List>[
        Uint8List.fromList(<int>[anyNeg ? 1 : 0, 0, 0, 0]),
        runs(ctos),
      ]),
    );
  }
  Uint8List? stss;
  if (anyNonSync) {
    final List<Uint8List> e = <Uint8List>[];
    for (int i = 0; i < sync.length; i++) {
      if (sync[i]) e.add(_u32(i + 1));
    }
    stss = _full('stss', _cat(<Uint8List>[_u32(e.length), ...e]));
  }
  final _T t = _T(trak, stsd, stts, ctts, stss);
  t.ts = ts;
  t.dur.addAll(durs);
  t.samples.addAll(ss);
  int acc = 0;
  for (final int x in durs) {
    acc += x;
  }
  t.total = acc;
  t.offs = List<int>.filled(ss.length, 0);
  return t;
}

_T? _readTrack(Uint8List d, _B trak, String want, _B moov, List<_Moof> moofs) {
  final _B? mdia = _find(_boxes(d, trak.ps, trak.pe), 'mdia');
  if (mdia == null) return null;
  final List<_B> mb = _boxes(d, mdia.ps, mdia.pe);
  final _B? hdlr = _find(mb, 'hdlr');
  if (hdlr == null || hdlr.pe - hdlr.ps < 12) return null;
  if (String.fromCharCodes(d.sublist(hdlr.ps + 8, hdlr.ps + 12)) != want) {
    return null;
  }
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
  if (stsd == null || tkhd == null) return null;
  final int v = d[mdhd.ps];
  final int ts = v == 1
      ? ByteData.sublistView(d, mdhd.ps + 20, mdhd.ps + 24).getUint32(0)
      : ByteData.sublistView(d, mdhd.ps + 12, mdhd.ps + 16).getUint32(0);
  if (ts <= 0) return null;
  final int tid = ByteData.sublistView(
    d,
    tkhd.ps + 12,
    tkhd.ps + 16,
  ).getUint32(0);

  bool table = false;
  if (stts != null && stsz != null && stsc != null && off != null) {
    table = ByteData.sublistView(d, stsz.ps, stsz.pe).getUint32(8) > 0;
  }
  if (!table) {
    return _readFrag(d, trak, stsd, ts, moofs, _trexOf(d, moov, tid), tid);
  }

  final List<int> durs = <int>[];
  final ByteData td = ByteData.sublistView(d, stts!.ps, stts.pe);
  for (int i = 0; i < td.getUint32(4); i++) {
    final int o = 8 + i * 8;
    if (o + 8 > td.lengthInBytes) break;
    final int c = td.getUint32(o), dl = td.getUint32(o + 4);
    for (int k = 0; k < c; k++) {
      durs.add(dl);
    }
  }
  if (durs.isEmpty) return null;

  final ByteData sd = ByteData.sublistView(d, stsz!.ps, stsz.pe);
  final int uni = sd.getUint32(4), sn = sd.getUint32(8);
  final List<int> sizes = <int>[];
  for (int i = 0; i < sn; i++) {
    sizes.add(uni != 0 ? uni : sd.getUint32(12 + i * 4));
  }
  if (sizes.isEmpty) return null;

  final ByteData od = ByteData.sublistView(d, off!.ps, off.pe);
  final List<int> chunks = <int>[];
  for (int i = 0; i < od.getUint32(4); i++) {
    chunks.add(
      off.type == 'stco' ? od.getUint32(8 + i * 4) : od.getUint64(8 + i * 8),
    );
  }
  if (chunks.isEmpty) return null;

  final ByteData cd = ByteData.sublistView(d, stsc!.ps, stsc.pe);
  final List<List<int>> sc = <List<int>>[];
  for (int i = 0; i < cd.getUint32(4); i++) {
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
    for (int k = 0; k < sc[e][1] && si < sizes.length; k++) {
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
  return _box(
    'stbl',
    _cat(<Uint8List>[
      Uint8List.sublistView(d, t.stsd.start, t.stsd.end),
      t.stts,
      if (t.ctts != null) t.ctts!,
      if (sync && t.stss != null) t.stss!,
      _full(
        'stsz',
        _cat(<Uint8List>[
          _u32(0),
          _u32(n),
          for (final _S s in t.samples) _u32(s.size),
        ]),
      ),
      _full('stsc', _cat(<Uint8List>[_u32(1), _u32(1), _u32(1), _u32(1)])),
      if (big)
        _full(
          'co64',
          _cat(<Uint8List>[
            _u32(n),
            for (final int o in t.offs)
              _cat(<Uint8List>[_u32(o >> 32), _u32(o & 0xFFFFFFFF)]),
          ]),
        )
      else
        _full(
          'stco',
          _cat(<Uint8List>[_u32(n), for (final int o in t.offs) _u32(o)]),
        ),
    ]),
  );
}

Uint8List _trak(Uint8List d, _T t, int id, bool sync, int mts) {
  final List<Uint8List> out = <Uint8List>[];
  final int movDur = (t.total * mts / t.ts).round();
  for (final _B b in _boxes(d, t.trak.ps, t.trak.pe)) {
    if (b.type == 'tkhd') {
      final Uint8List cp = Uint8List.fromList(d.sublist(b.start, b.end));
      final ByteData bd = ByteData.sublistView(cp);
      if (d[b.ps] == 0 && cp.length >= 8 + 24) {
        bd.setUint32(8 + 12, id);
        bd.setUint32(8 + 20, movDur & 0xFFFFFFFF);
      } else if (d[b.ps] == 1 && cp.length >= 8 + 36) {
        bd.setUint32(8 + 20, id);
        bd.setUint64(8 + 28, movDur);
      }
      out.add(cp);
    } else if (b.type == 'edts') {
      continue;
    } else if (b.type == 'mdia') {
      final List<Uint8List> mp = <Uint8List>[];
      for (final _B m in _boxes(d, b.ps, b.pe)) {
        if (m.type == 'mdhd') {
          final Uint8List cp = Uint8List.fromList(d.sublist(m.start, m.end));
          final ByteData bd = ByteData.sublistView(cp);
          if (d[m.ps] == 0 && cp.length >= 8 + 20) {
            bd.setUint32(8 + 16, t.total & 0xFFFFFFFF);
          } else if (d[m.ps] == 1 && cp.length >= 8 + 32) {
            bd.setUint64(8 + 24, t.total);
          }
          mp.add(cp);
        } else if (m.type == 'minf') {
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
  final File vf = File(vPath), af = File(aPath);
  if (!await vf.exists() || !await af.exists()) throw 'ملفات الدمج مفقودة';
  final _Src vs = await _scan(vPath);
  final _Src asrc = await _scan(aPath);
  final Uint8List? vd = vs.moov, ad = asrc.moov;
  if (vd == null || ad == null) throw 'بنية MP4 غير مدعومة';
  final _B? vm = _find(_boxes(vd, 0, vd.length), 'moov');
  final _B? am = _find(_boxes(ad, 0, ad.length), 'moov');
  if (vm == null || am == null) throw 'بنية MP4 غير مدعومة';
  _T? vt, at;
  for (final _B b in _boxes(vd, vm.ps, vm.pe)) {
    if (b.type == 'trak') vt ??= _readTrack(vd, b, 'vide', vm, vs.moofs);
  }
  for (final _B b in _boxes(ad, am.ps, am.pe)) {
    if (b.type == 'trak') at ??= _readTrack(ad, b, 'soun', am, asrc.moofs);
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
  final Uint8List ftyp = _box(
    'ftyp',
    _cat(<Uint8List>[
      _tag('isom'),
      _u32(512),
      _tag('isom'),
      _tag('iso2'),
      _tag('avc1'),
      _tag('mp41'),
    ]),
  );
  final Uint8List head = _mdatHead(dataLen);
  int cur = ftyp.length + head.length;

  final RandomAccessFile vr = await vf.open(), ar = await af.open();
  final File tmp = File('$outPath.tmp');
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
      int rem = s.size, off = s.offset;
      while (rem > 0) {
        final int n = math.min(rem, buf.length);
        src.setPositionSync(off);
        src.readIntoSync(buf, 0, n);
        out.writeFromSync(buf, 0, n);
        off += n;
        rem -= n;
      }
      cur += s.size;
      t.next += (t.ptr < t.dur.length ? t.dur[t.ptr] : t.dur.last) / t.ts;
      t.ptr++;
      if (++tick % 800 == 0) await Future<void>.delayed(Duration.zero);
    }
  } finally {
    await vr.close();
    await ar.close();
    await out.close();
  }

  final Uint8List mv = Uint8List.fromList(vd.sublist(mvhd.start, mvhd.end));
  if (mver == 0 && mv.length >= 8 + 100) {
    final ByteData m = ByteData.sublistView(mv);
    m.setUint32(8 + 16, maxDur & 0xFFFFFFFF);
    m.setUint32(8 + 96, 3);
  }
  final Uint8List moov = _box(
    'moov',
    _cat(<Uint8List>[
      mv,
      _trak(vd, vt, 1, true, mts),
      _trak(ad, at, 2, false, mts),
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
}

// ══════════════════ الهوية والأدوات ══════════════════

class C {
  static const Color bg = Color(0xFF000000);
  static const Color surface = Color(0xFF0E0F12);
  static const Color card = Color(0xFF16181D);
  static const Color line = Color(0xFF24262C);
  static const Color cyan = Color(0xFF22D3EE);
  static const Color teal = Color(0xFF0E9FB4);
  static const Color blue = Color(0xFF2E7BFF);
  static const Color red = Color(0xFFE23A4E);
  static const Color amber = Color(0xFFF5A524);
  static const Color green = Color(0xFF22C55E);
  static const Color violet = Color(0xFF8B5CF6);
  static const Color text = Color(0xFFF5F7FA);
  static const Color dim = Color(0xFF8B9099);
  static const List<Color> wave = [teal, cyan];
  static const List<Color> ocean = [blue, cyan];
}

Color op(Color c, double a) => c.withValues(alpha: a);
LinearGradient grad(List<Color> c) => LinearGradient(
  colors: c,
  begin: Alignment.topLeft,
  end: Alignment.bottomRight,
);
BoxDecoration dec({Color? color, double r = 14, Color? bc}) => BoxDecoration(
  color: color ?? C.surface,
  borderRadius: BorderRadius.circular(r),
  border: Border.all(color: bc ?? C.line),
);

String fSize(num b) {
  if (b <= 0) return '—';
  if (b < 1024) return '$b B';
  if (b < 1048576) return '${(b / 1024).toStringAsFixed(0)}KB';
  if (b < 1073741824) return '${(b / 1048576).toStringAsFixed(2)}MB';
  return '${(b / 1073741824).toStringAsFixed(2)}GB';
}

String fSpeed(double s) => s <= 0 ? '—' : '${fSize(s)}/s';

String fDur(Duration? d) {
  if (d == null) return '—';
  String t(int n) => n.toString().padLeft(2, '0');
  return d.inHours > 0
      ? '${d.inHours}:${t(d.inMinutes % 60)}:${t(d.inSeconds % 60)}'
      : '${d.inMinutes}:${t(d.inSeconds % 60)}';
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

String unesc(String s) => s
    .replaceAll(r'\u0026', '&')
    .replaceAll(r'\u003d', '=')
    .replaceAll(r'\u003D', '=')
    .replaceAll(r'\/', '/')
    .replaceAll('&amp;', '&');

String errText(Object e) {
  if (e is TimeoutException) return 'انتهت المهلة';
  if (e is SocketException) return 'لا يوجد إنترنت';
  if (e is DioException) {
    final dynamic body = e.response?.data;
    if (body is Map && body['detail'] is String) {
      return body['detail'] as String;
    }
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

Future<void> openExt(String p) async {
  try {
    if (Platform.isWindows) {
      await Process.run('cmd', ['/c', 'start', '', p]);
    } else if (Platform.isAndroid || Platform.isIOS) {
      final OpenResult r = await OpenFilex.open(p);
      if (r.type != ResultType.done) {
        snack('تعذر الفتح', ic: Icons.error_rounded, col: C.red);
      }
    } else if (Platform.isMacOS) {
      await Process.run('open', [p]);
    } else {
      await Process.run('xdg-open', [p]);
    }
  } catch (_) {
    snack('تعذر الفتح', ic: Icons.error_rounded, col: C.red);
  }
}

/// يفتح المشغّل. إن مُرّرت قائمة تُشغَّل كلها بالتتابع.
void openPlayer(Task t, {List<Task>? queue}) {
  final List<Task> q = (queue == null || !queue.contains(t))
      ? <Task>[t]
      : queue;
  if (!jb.isCurrent(t.path)) {
    unawaited(jb.playQueue(q.map(Track.fromTask).toList(), q.indexOf(t)));
  }
  openPlayerPage();
}

void openPlayerPage() => navKey.currentState?.push(
  MaterialPageRoute(builder: (_) => const PlayerPage()),
);

ThemeData buildTheme() {
  final ThemeData b = ThemeData.dark(useMaterial3: true);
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
      backgroundColor: C.card,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
    ),
    progressIndicatorTheme: const ProgressIndicatorThemeData(color: C.cyan),
  );
}

class TarabApp extends StatelessWidget {
  const TarabApp({super.key});
  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'طرب',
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
    home: const Splash(),
  );
}

// ══════════════════ الشعار ══════════════════

class WaveLogo extends StatefulWidget {
  final double size;
  const WaveLogo({super.key, this.size = 92});
  @override
  State<WaveLogo> createState() => _WaveLogoState();
}

class _WaveLogoState extends State<WaveLogo>
    with SingleTickerProviderStateMixin {
  late final AnimationController c = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1400),
  )..repeat();
  @override
  void dispose() {
    c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: c,
    builder: (_, __) => CustomPaint(
      size: Size(widget.size * 2.6, widget.size),
      painter: _LogoPainter(c.value, widget.size),
    ),
  );
}

class _LogoPainter extends CustomPainter {
  final double t, s;
  _LogoPainter(this.t, this.s);
  @override
  void paint(Canvas canvas, Size size) {
    final Offset mid = Offset(size.width / 2, size.height / 2);
    final double r = s / 2;
    final Paint w = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.2
      ..strokeCap = StrokeCap.round
      ..shader = const LinearGradient(colors: C.wave)
          .createShader(Rect.fromLTWH(0, 0, size.width, size.height));
    for (int side = -1; side <= 1; side += 2) {
      final Path p = Path();
      double x = mid.dx + side * (r + 6);
      p.moveTo(x, mid.dy);
      for (int i = 0; i < 26; i++) {
        final double ph = t * 2 * math.pi + i * 0.7;
        final double amp =
            (i % 5 == 0 ? 0.42 : 0.18) *
            s *
            (0.45 + 0.55 * (0.5 + 0.5 * math.sin(ph)));
        x += side * (s * 0.045);
        p.lineTo(x, mid.dy + (i.isEven ? -amp : amp) * 0.5);
        p.lineTo(x, mid.dy);
      }
      canvas.drawPath(p, w);
    }
    canvas.drawCircle(mid, r, Paint()..color = Colors.white);
    canvas.drawCircle(
      mid,
      r,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.4
        ..color = op(C.cyan, .5),
    );
    final Paint dark = Paint()..color = const Color(0xFF0B3B45);
    final Paint teal = Paint()..color = C.teal;
    canvas.drawArc(
      Rect.fromCircle(center: mid, radius: r * 0.62),
      math.pi * 1.08,
      math.pi * 0.84,
      false,
      Paint()
        ..color = C.teal
        ..style = PaintingStyle.stroke
        ..strokeWidth = r * 0.14
        ..strokeCap = StrokeCap.round,
    );
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromCenter(
          center: mid.translate(-r * 0.6, r * 0.06),
          width: r * 0.24,
          height: r * 0.42,
        ),
        Radius.circular(r * 0.1),
      ),
      teal,
    );
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromCenter(
          center: mid.translate(r * 0.6, r * 0.06),
          width: r * 0.24,
          height: r * 0.42,
        ),
        Radius.circular(r * 0.1),
      ),
      teal,
    );
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromCenter(
          center: mid.translate(0, -r * 0.05),
          width: r * 1.02,
          height: r * 0.3,
        ),
        Radius.circular(r * 0.12),
      ),
      dark,
    );
    canvas.drawCircle(
      mid.translate(-r * 0.24, -r * 0.05),
      r * 0.1,
      Paint()..color = C.cyan,
    );
    canvas.drawCircle(
      mid.translate(r * 0.24, -r * 0.05),
      r * 0.1,
      Paint()..color = C.cyan,
    );
    final Path mous = Path()
      ..moveTo(mid.dx - r * 0.3, mid.dy + r * 0.34)
      ..quadraticBezierTo(
        mid.dx,
        mid.dy + r * 0.56,
        mid.dx + r * 0.3,
        mid.dy + r * 0.34,
      );
    canvas.drawPath(
      mous,
      Paint()
        ..color = dark.color
        ..style = PaintingStyle.stroke
        ..strokeWidth = r * 0.13
        ..strokeCap = StrokeCap.round,
    );
    for (int i = 0; i < 5; i++) {
      canvas.drawCircle(
        mid.translate(-r * 0.28 + i * r * 0.14, -r * 0.42),
        r * 0.045,
        Paint()..color = op(C.teal, .8),
      );
    }
  }

  @override
  bool shouldRepaint(covariant _LogoPainter old) => old.t != t || old.s != s;
}

class Splash extends StatefulWidget {
  const Splash({super.key});
  @override
  State<Splash> createState() => _SplashState();
}

class _SplashState extends State<Splash> {
  double o = 0;
  @override
  void initState() {
    super.initState();
    Future<void>.delayed(const Duration(milliseconds: 120), () {
      if (mounted) setState(() => o = 1);
    });
    Future<void>.delayed(const Duration(milliseconds: 1800), () {
      if (!mounted) return;
      Navigator.of(context)
          .pushReplacement(MaterialPageRoute(builder: (_) => const Root()));
    });
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: Colors.black,
    body: Center(
      child: AnimatedOpacity(
        opacity: o,
        duration: const Duration(milliseconds: 700),
        child: const WaveLogo(),
      ),
    ),
  );
}

// ══════════════════ النماذج ══════════════════

enum TS { queued, run, pause, done, fail }

String codecName(String c) {
  if (c.startsWith('avc1')) return 'H.264';
  if (c.startsWith('av01')) return 'AV1';
  if (c.startsWith('vp09') || c.startsWith('vp9')) return 'VP9';
  if (c.startsWith('hev') || c.startsWith('hvc')) return 'HEVC';
  return '';
}

class StreamOpt {
  final String url, label, kind, mime, codec;
  final int bytes, height, itag, fps;
  final String formatId;
  const StreamOpt({
    required this.url,
    required this.label,
    required this.kind,
    required this.mime,
    this.codec = '',
    this.bytes = 0,
    this.height = 0,
    this.itag = 0,
    this.fps = 0,
    this.formatId = '',
  });
  bool get isVideo => kind == 'video';
  bool get isAudio => kind == 'audio';
  bool get isReady => kind == 'ready';
  bool get isMp4 => mime.contains('mp4');
}

class Capture {
  final String title, page, thumb;
  final Duration? duration;
  final List<StreamOpt> opts;
  final bool serverBacked;
  const Capture(
    this.title,
    this.page,
    this.thumb,
    this.duration,
    this.opts, {
    this.serverBacked = false,
  });

  static int _rank(StreamOpt o) =>
      o.codec.startsWith('avc1') ? 0 : (o.codec.startsWith('vp') ? 1 : 2);

  /// فيديو جاهز بصوت — من الأقل للأعلى
  List<StreamOpt> get ready =>
      opts.where((o) => o.isReady).toList()
        ..sort((a, b) => a.height.compareTo(b.height));

  /// كل مسارات الفيديو MP4 (للدمج مع صوت M4A) — من الأعلى للأقل
  List<StreamOpt> get videos =>
      opts.where((o) => o.isVideo && o.isMp4).toList()..sort((a, b) {
        final int h = b.height.compareTo(a.height);
        if (h != 0) return h;
        final int f = b.fps.compareTo(a.fps);
        return f != 0 ? f : _rank(a).compareTo(_rank(b));
      });

  /// مسارات WEBM (VP9) — فيديو فقط بدون صوت
  List<StreamOpt> get webmVideos =>
      opts.where((o) => o.isVideo && !o.isMp4).toList()..sort((a, b) {
        final int h = b.height.compareTo(a.height);
        return h != 0 ? h : b.fps.compareTo(a.fps);
      });

  List<StreamOpt> get audios {
    final List<StreamOpt> a = opts.where((o) => o.isAudio).toList();
    a.sort((x, y) {
      int p(StreamOpt o) => o.isMp4 ? 0 : 1;
      final int c = p(x).compareTo(p(y));
      return c != 0 ? c : y.bytes.compareTo(x.bytes);
    });
    return a;
  }

  StreamOpt? get bestAudio => audios.isEmpty ? null : audios.first;

  /// صوت M4A فقط — هو الوحيد الذي يمكن دمجه مع فيديو MP4
  StreamOpt? get mp4Audio {
    for (final StreamOpt o in audios) {
      if (o.isMp4) return o;
    }
    return null;
  }

  StreamOpt? get smallAudio {
    final List<StreamOpt> a = audios;
    if (a.isEmpty) return null;
    final List<StreamOpt> s = List<StreamOpt>.of(a)
      ..sort(
        (x, y) => (x.bytes <= 0 ? 1 << 60 : x.bytes).compareTo(
          y.bytes <= 0 ? 1 << 60 : y.bytes,
        ),
      );
    return s.first;
  }
}

class Track {
  final String title, quality;
  final String? path, url, referer, thumb;
  final bool audio;
  final int durSec;
  const Track({
    required this.title,
    this.quality = '',
    this.path,
    this.url,
    this.referer,
    this.thumb,
    this.audio = false,
    this.durSec = 0,
  });
  factory Track.fromTask(Task t) => Track(
    title: t.title,
    quality: t.quality,
    path: t.path,
    thumb: t.thumb,
    audio: t.audio,
    durSec: t.durSec,
  );
}

class Task {
  String id, title, url, path, tmpV, quality, ext, folder;
  String? audioUrl, tmpA, thumb, referer, error, remoteJobId, remoteFormatId;
  int audioBytes, phase, durSec;
  bool merge, audio, remote, remoteAudioOnly, remoteMergeAudio;
  int total, got, chunk, chunks;
  TS state;
  DateTime created;
  DateTime? finished;
  double speed = 0;
  CancelToken? token;
  bool stopReq = false, removed = false, merging = false;
  int lastTick = 0;

  Task({
    required this.id,
    required this.title,
    required this.url,
    required this.path,
    required this.tmpV,
    required this.quality,
    required this.ext,
    this.folder = '',
    this.audioUrl,
    this.tmpA,
    this.thumb,
    this.referer,
    this.audioBytes = 0,
    this.phase = 0,
    this.durSec = 0,
    this.merge = false,
    this.audio = false,
    this.remote = false,
    this.remoteJobId,
    this.remoteFormatId,
    this.remoteAudioOnly = false,
    this.remoteMergeAudio = false,
    this.total = -1,
    this.got = 0,
    this.chunk = 0,
    this.chunks = 0,
    this.state = TS.queued,
    this.error,
    DateTime? created,
    this.finished,
  }) : created = created ?? DateTime.now();

  bool get running => state == TS.run;
  bool get isDone => state == TS.done;
  double get frac => merging ? -1 : (total > 0 ? got / total : -1);
  int get pct => merging
      ? 99
      : (total > 0 ? ((got / total) * 100).clamp(0, 100).round() : 0);
  int get left => total > 0 ? total - got : 0;
  String get stage =>
      !merge ? '' : (phase == 2 ? 'دمج' : (phase == 1 ? 'صوت' : 'فيديو'));

  Map<String, dynamic> toJson() => {
    'id': id,
    'title': title,
    'url': url,
    'path': path,
    'tmpV': tmpV,
    'quality': quality,
    'ext': ext,
    'folder': folder,
    'audioUrl': audioUrl,
    'tmpA': tmpA,
    'thumb': thumb,
    'referer': referer,
    'audioBytes': audioBytes,
    'phase': phase,
    'durSec': durSec,
    'merge': merge,
    'audio': audio,
    'remote': remote,
    'remoteJobId': remoteJobId,
    'remoteFormatId': remoteFormatId,
    'remoteAudioOnly': remoteAudioOnly,
    'remoteMergeAudio': remoteMergeAudio,
    'total': total,
    'got': got,
    'chunk': chunk,
    'chunks': chunks,
    'state': state.index,
    'created': created.toIso8601String(),
    'finished': finished?.toIso8601String(),
  };

  static Task fromJson(Map<String, dynamic> j) => Task(
    id: j['id'] as String,
    title: j['title'] as String,
    url: j['url'] as String,
    path: j['path'] as String,
    tmpV: j['tmpV'] as String,
    quality: j['quality'] as String,
    ext: j['ext'] as String,
    folder: (j['folder'] ?? '') as String,
    audioUrl: j['audioUrl'] as String?,
    tmpA: j['tmpA'] as String?,
    thumb: j['thumb'] as String?,
    referer: j['referer'] as String?,
    audioBytes: (j['audioBytes'] ?? 0) as int,
    phase: (j['phase'] ?? 0) as int,
    durSec: (j['durSec'] ?? 0) as int,
    merge: (j['merge'] ?? false) as bool,
    audio: (j['audio'] ?? false) as bool,
    remote: (j['remote'] ?? false) as bool,
    remoteJobId: j['remoteJobId'] as String?,
    remoteFormatId: j['remoteFormatId'] as String?,
    remoteAudioOnly: (j['remoteAudioOnly'] ?? false) as bool,
    remoteMergeAudio: (j['remoteMergeAudio'] ?? false) as bool,
    total: (j['total'] ?? -1) as int,
    got: (j['got'] ?? 0) as int,
    chunk: (j['chunk'] ?? 0) as int,
    chunks: (j['chunks'] ?? 0) as int,
    state: TS.values[(j['state'] ?? 3) as int],
    created: DateTime.tryParse(j['created'] as String? ?? '') ?? DateTime.now(),
    finished: DateTime.tryParse(j['finished'] as String? ?? ''),
  );
}

class Playlist {
  String id, name;
  final List<String> ids = <String>[];
  Playlist(this.id, this.name);
  Map<String, dynamic> toJson() => {'id': id, 'name': name, 'ids': ids};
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

const List<Source> kSources = [
  Source(
    'جوجل',
    'https://www.google.com',
    'بحث عام',
    Icons.g_mobiledata_rounded,
    [Color(0xFF4285F4), Color(0xFF34A853)],
  ),
  Source(
    'انستجرام',
    'https://www.instagram.com',
    'ريلز ومنشورات',
    Icons.camera_alt_rounded,
    [Color(0xFFF58529), Color(0xFFDD2A7B)],
  ),
  Source('X', 'https://x.com', 'مقاطع التغريدات', Icons.close_rounded, [
    Color(0xFF3A3A3A),
    Color(0xFF000000),
  ]),
  Source(
    'فيسبوك',
    'https://m.facebook.com',
    'فيديو وريلز',
    Icons.facebook_rounded,
    [Color(0xFF1877F2), Color(0xFF0B4FBF)],
  ),
  Source(
    'تيك توك',
    'https://www.tiktok.com',
    'مقاطع قصيرة',
    Icons.music_note_rounded,
    [Color(0xFF25F4EE), Color(0xFFFE2C55)],
  ),
  Source(
    'ساوند كلاود',
    'https://soundcloud.com',
    'صوتيات',
    Icons.cloud_rounded,
    [Color(0xFFFF7700), Color(0xFFFF3300)],
  ),
  Source(
    'ديلي موشن',
    'https://www.dailymotion.com',
    'فيديو',
    Icons.ondemand_video_rounded,
    [Color(0xFF0066DC), Color(0xFF003C8F)],
  ),
  Source('فيميو', 'https://vimeo.com', 'فيديو عالي', Icons.videocam_rounded, [
    Color(0xFF1AB7EA),
    Color(0xFF0E7FA8),
  ]),
  Source(
    'ريديت',
    'https://www.reddit.com',
    'مقاطع مدمجة',
    Icons.forum_rounded,
    [Color(0xFFFF4500), Color(0xFFB33000)],
  ),
];

const List<List<String>> kPromos = [
  ['جوالك على راسك', 'لعبة جماعية ممتعة لكل الأوقات', 'تحميل'],
  ['طرب بلس', 'تنزيل بلا حدود وتشغيل في الخلفية', 'اعرف أكثر'],
  ['قوائمك معك', 'رتّب ملفاتك في قوائم وشغّلها دفعة واحدة', 'جرّبها'],
];

// ══════════════════ المتجر ══════════════════

class Store extends ChangeNotifier {
  Dio? _d;
  Dio get dio => _d ??= Dio(
    BaseOptions(
      connectTimeout: const Duration(seconds: 30),
      receiveTimeout: const Duration(seconds: 120),
      followRedirects: true,
      maxRedirects: 8,
      headers: {'User-Agent': uaMobile},
    ),
  );

  final List<Task> tasks = [];
  final List<Playlist> lists = [];
  final List<String> folders = <String>[];
  final Map<String, int> playbackPositions = <String, int>{};
  final List<String> logs = [];
  final Set<String> selected = <String>{};
  String dir = '', meta = '';
  int concurrent = 2;
  bool selectMode = false;
  WebViewController? web;
  Capture? cap;
  Timer? _tick, _saveT;
  bool _wl = false;

  List<Task> get active =>
      tasks.where((t) => !t.isDone && t.folder != '__trash').toList();
  List<Task> get files =>
      tasks.where((t) => t.isDone && t.folder != '__trash').toList();
  List<Task> get trash => tasks.where((t) => t.folder == '__trash').toList();
  double get speedSum => tasks
      .where((t) => t.running && !t.merging)
      .fold<double>(0, (s, t) => s + t.speed);
  int get badge => tasks.where((t) => t.running || t.state == TS.queued).length;
  int get pctAll {
    final List<Task> a = active.where((t) => t.total > 0).toList();
    if (a.isEmpty) return 0;
    int g = 0, tt = 0;
    for (final Task t in a) {
      g += t.got;
      tt += t.total;
    }
    return tt > 0 ? ((g / tt) * 100).clamp(0, 100).round() : 0;
  }

  void log(String m) {
    logs.insert(0, '${fClock(DateTime.now())} $m');
    if (logs.length > 60) logs.removeLast();
  }

  @override
  void dispose() {
    _tick?.cancel();
    _saveT?.cancel();
    _d?.close();
    super.dispose();
  }

  Future<void> init() async {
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
        concurrent = math.min(3, math.max(1, (j['concurrent'] ?? 2) as int));
        for (final dynamic e in (j['folders'] as List? ?? <dynamic>[])) {
          folders.add(e as String);
        }
        final dynamic savedPositions = j['playbackPositions'];
        if (savedPositions is Map) {
          for (final MapEntry<dynamic, dynamic> entry
              in savedPositions.entries) {
            if (entry.key is String && entry.value is num) {
              playbackPositions[entry.key as String] = (entry.value as num)
                  .toInt();
            }
          }
        }
        for (final dynamic e in (j['lists'] as List? ?? <dynamic>[])) {
          lists.add(Playlist.fromJson(Map<String, dynamic>.from(e as Map)));
        }
        for (final dynamic raw in (j['tasks'] as List? ?? <dynamic>[])) {
          final Task t = Task.fromJson(Map<String, dynamic>.from(raw as Map));
          if (t.isDone || t.folder == '__trash') {
            if (await File(t.path).exists()) tasks.add(t);
          } else {
            final File p = File(t.phase == 1 ? (t.tmpA ?? t.tmpV) : t.tmpV);
            t.got = await p.exists() ? await p.length() : 0;
            t.state = TS.pause;
            tasks.add(t);
          }
        }
      }
    } catch (e) {
      log('load: $e');
    }
    _tick = Timer.periodic(const Duration(milliseconds: 600), (_) {
      bool any = false;
      for (final Task t in tasks) {
        if (t.running && !t.merging) {
          any = true;
          t.speed = (t.got - t.lastTick) / 0.6;
          t.lastTick = t.got;
        } else {
          t.speed = 0;
        }
      }
      if (any) notifyListeners();
    });
  }

  void save() {
    _saveT?.cancel();
    _saveT = Timer(const Duration(milliseconds: 700), () async {
      try {
        await File(meta).writeAsString(
          jsonEncode({
            'concurrent': concurrent,
            'folders': folders,
            'playbackPositions': playbackPositions,
            'lists': lists.map((p) => p.toJson()).toList(),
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

  void setCap(Capture? c) {
    cap = c;
    notifyListeners();
  }

  void setPlaybackPosition(String path, Duration position) {
    final int milliseconds = math.max(0, position.inMilliseconds);
    if (milliseconds == 0) {
      playbackPositions.remove(path);
    } else {
      playbackPositions[path] = milliseconds;
    }
    save();
  }

  void addFolder(String name) {
    final String n = safeName(name);
    if (n.isEmpty || folders.contains(n)) return;
    folders.add(n);
    save();
    notifyListeners();
  }

  void move(Task t, String folder) {
    t.folder = folder;
    save();
    notifyListeners();
  }

  void toTrash(Task t) {
    t.folder = '__trash';
    save();
    notifyListeners();
    snack(
      'نُقل إلى الملفات المحذوفة',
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
    playbackPositions.remove(t.path);
    final File f = File(t.path);
    if (await f.exists()) await f.delete().catchError((_) => f);
    save();
    notifyListeners();
  }

  Future<bool> rename(Task t, String name) async {
    final String n = safeName(name);
    if (n.isEmpty) return false;
    final String oldPath = t.path;
    final String np = await uniq(dir, n, t.ext);
    final File o = File(t.path);
    if (await o.exists()) await o.rename(np);
    t.path = np;
    final int? savedPosition = playbackPositions.remove(oldPath);
    if (savedPosition != null) playbackPositions[np] = savedPosition;
    t.tmpV = '$np.part';
    t.title = n;
    save();
    notifyListeners();
    return true;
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
    for (final Task t in files.where((t) => selected.contains(t.id)).toList()) {
      t.folder = '__trash';
    }
    selected.clear();
    selectMode = false;
    save();
    notifyListeners();
    snack(
      'نُقلت الملفات إلى المحذوفة',
      ic: Icons.delete_outline_rounded,
      col: C.amber,
    );
  }

  Map<String, String> hdr(Task t, {String? range}) {
    final Map<String, String> h = <String, String>{
      'User-Agent': uaMobile,
      'Accept': '*/*',
      'Accept-Language': 'en-US,en;q=0.9',
    };
    final String? r = t.referer;
    if (r != null && r.isNotEmpty) {
      h['Referer'] = r;
      final Uri? u = Uri.tryParse(r);
      if (u != null && u.hasScheme) h['Origin'] = u.origin;
    }
    if (range != null) h['Range'] = range;
    return h;
  }

  String stripRange(String u) {
    final Uri? uri = Uri.tryParse(u);
    if (uri == null) return u;
    final Map<String, String> q = Map<String, String>.from(uri.queryParameters);
    q.remove('range');
    q.remove('rbuf');
    q.remove('alr');
    return uri.replace(queryParameters: q).toString();
  }

  Capture parseCapture(Map<String, dynamic> j, String page) {
    final String t = ((j['title'] as String?) ?? '').trim();
    final String title = t.isEmpty ? 'وسائط' : t;
    final String thumb = (j['thumb'] as String?) ?? '';
    final int ds = (j['dur'] as num?)?.toInt() ?? 0;
    final Map<String, StreamOpt> map = <String, StreamOpt>{};

    void add(
      String raw, {
      String mime = '',
      int len = 0,
      int h = 0,
      int itag = 0,
      int fps = 0,
      int br = 0,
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
      if (mm.isEmpty && qp['mime'] != null) {
        mm = Uri.decodeComponent(qp['mime']!);
      }
      if (mm.isEmpty) {
        if (clean.contains('.m4a')) {
          mm = 'audio/mp4';
        } else if (clean.contains('.webm')) {
          mm = 'video/webm';
        } else if (clean.contains('.mp4')) {
          mm = 'video/mp4';
        }
      }
      final String codec =
          RegExp(r'codecs="?([^";]+)"?').firstMatch(mm)?.group(1) ?? '';
      final bool hasAud =
          codec.contains('mp4a') ||
          codec.contains('opus') ||
          codec.contains('vorbis');
      final bool hasVid =
          codec.contains('avc1') ||
          codec.contains('av01') ||
          codec.contains('vp9') ||
          codec.contains('vp09') ||
          codec.contains('hev') ||
          codec.contains('hvc');
      final bool aud =
          mm.startsWith('audio') ||
          it == 140 ||
          it == 139 ||
          it == 251 ||
          it == 250 ||
          it == 249;
      final bool vid = mm.startsWith('video');
      String kind = 'ready';
      if (aud && !vid) {
        kind = 'audio';
      } else if (vid) {
        final bool muxed =
            (it == 18 || it == 22 || it == 37 || it == 59) ||
            (hasAud && hasVid);
        kind = muxed ? 'ready' : 'video';
      }
      int hh = h;
      if (hh == 0) {
        final String ql = q.isNotEmpty ? q : (qp['quality'] ?? '');
        final RegExpMatch? m = RegExp(r'(\d{3,4})').firstMatch(ql);
        if (m != null) hh = int.tryParse(m.group(1)!) ?? 0;
        if (hh == 0) {
          hh = switch (it) {
            18 => 360,
            22 => 720,
            37 => 1080,
            59 => 480,
            137 => 1080,
            248 => 1080,
            136 => 720,
            247 => 720,
            135 => 480,
            244 => 480,
            134 => 360,
            243 => 360,
            133 => 240,
            242 => 240,
            160 => 144,
            278 => 144,
            264 => 1440,
            266 => 2160,
            138 => 4320,
            299 => 1080,
            298 => 720,
            271 => 1440,
            313 => 2160,
            302 => 720,
            303 => 1080,
            308 => 1440,
            315 => 2160,
            394 => 144,
            395 => 240,
            396 => 360,
            397 => 480,
            398 => 720,
            399 => 1080,
            400 => 1440,
            401 => 2160,
            402 => 4320,
            _ => 0,
          };
        }
      }
      int ff = fps;
      if (ff == 0 && (it == 298 || it == 299 || it == 302 || it == 303)) {
        ff = 60;
      }
      String label;
      if (kind == 'audio') {
        final String kb = br > 0 ? ' ${br ~/ 1000}k' : '';
        label =
            'صوت ${mm.contains('webm') ? 'WEBM' : 'M4A'}$kb${it == 139 ? ' (صغير)' : ''}';
      } else if (hh > 0) {
        final String fp = ff > 30 ? '$ff' : '';
        final String cn = kind == 'video' ? codecName(codec) : '';
        label = '${hh}p$fp${cn.isEmpty ? '' : ' • $cn'}';
      } else {
        label = 'فيديو';
      }
      final String key = '$kind-$it-$hh-$codec';
      final StreamOpt o = StreamOpt(
        url: clean,
        label: label,
        kind: kind,
        mime: mm,
        codec: codec,
        bytes: cl,
        height: hh,
        itag: it,
        fps: ff,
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
            fps: (r['fps'] as num?)?.toInt() ?? 0,
            br: (r['br'] as num?)?.toInt() ?? 0,
            q: (r['q'] as String?) ?? '',
          );
        }
      }
    }
    for (final dynamic r in (j['page'] as List? ?? <dynamic>[])) {
      if (r is String) add(r);
    }

    final List<StreamOpt> list = map.values.toList();
    list.sort((a, b) {
      int rank(StreamOpt o) => o.isReady ? 0 : (o.isVideo ? 1 : 2);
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

  Capture parseApiCapture(Map<String, dynamic> j, String page) {
    final dynamic rawFormats = j['formats'];
    final List<StreamOpt> formats = <StreamOpt>[];
    if (rawFormats is List) {
      for (final dynamic raw in rawFormats) {
        if (raw is! Map) continue;
        final Map<String, dynamic> f = Map<String, dynamic>.from(raw);
        final String id = f['format_id'] as String? ?? '';
        final bool video = f['has_video'] as bool? ?? false;
        final bool audio = f['has_audio'] as bool? ?? false;
        if (id.isEmpty || (!video && !audio)) continue;
        final String ext = (f['ext'] as String? ?? '').toLowerCase();
        final String vcodec = f['vcodec'] as String? ?? '';
        final String acodec = f['acodec'] as String? ?? '';
        final String mime = audio && !video
            ? (ext == 'webm' ? 'audio/webm' : 'audio/mp4')
            : (ext == 'webm' ? 'video/webm' : 'video/mp4');
        final String kind = video ? (audio ? 'ready' : 'video') : 'audio';
        final int height = (f['height'] as num?)?.toInt() ?? 0;
        final int fps = (f['fps'] as num?)?.toInt() ?? 0;
        final int bytes = (f['filesize'] as num?)?.toInt() ?? 0;
        final String note = f['format_note'] as String? ?? '';
        final String codec = video ? vcodec : acodec;
        final String label = video && height > 0
            ? '${height}p${fps > 30 ? fps : ''}${codecName(codec).isEmpty ? '' : ' • ${codecName(codec)}'}'
            : (video
                  ? (note.isEmpty ? 'فيديو' : note)
                  : 'صوت ${ext.toUpperCase()}');
        formats.add(
          StreamOpt(
            url: page,
            label: label,
            kind: kind,
            mime: mime,
            codec: codec,
            bytes: bytes,
            height: height,
            fps: fps,
            formatId: id,
          ),
        );
      }
    }

    final num? duration = j['duration'] as num?;
    return Capture(
      (j['title'] as String? ?? '').trim().isEmpty
          ? 'وسائط'
          : (j['title'] as String).trim(),
      page,
      j['thumbnail'] as String? ?? '',
      duration == null || duration <= 0
          ? null
          : Duration(seconds: duration.round()),
      formats,
      serverBacked: true,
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
    if (c.serverBacked) {
      await startRemote(o, c, fileName, audio: audio);
      return;
    }
    final String base = safeName(fileName.isEmpty ? c.title : fileName);
    final int ds = c.duration?.inSeconds ?? 0;
    if (o.isAudio) {
      final String ext = o.mime.contains('webm') ? 'webm' : 'm4a';
      final String p = await uniq(dir, base, ext);
      tasks.insert(
        0,
        Task(
          id: nid(),
          title: base,
          url: o.url,
          path: p,
          tmpV: '$p.part',
          quality: o.label,
          ext: ext,
          audio: true,
          total: o.bytes,
          chunks: o.bytes > 0 ? (o.bytes / kChunk).ceil() : 0,
          referer: c.page,
          thumb: c.thumb.isEmpty ? null : c.thumb,
          durSec: ds,
        ),
      );
    } else if (o.isVideo && audio != null) {
      final String p = await uniq(dir, base, 'mp4');
      tasks.insert(
        0,
        Task(
          id: nid(),
          title: base,
          url: o.url,
          path: p,
          tmpV: '$p.v.tmp',
          quality: o.label,
          ext: 'mp4',
          merge: true,
          audioUrl: audio.url,
          tmpA: '$p.a.tmp',
          audioBytes: audio.bytes,
          total: o.bytes,
          chunks: o.bytes > 0 ? (o.bytes / kChunk).ceil() : 0,
          referer: c.page,
          thumb: c.thumb.isEmpty ? null : c.thumb,
          durSec: ds,
        ),
      );
    } else {
      String ext = 'mp4';
      if (o.mime.contains('webm') || o.url.contains('.webm')) ext = 'webm';
      final String p = await uniq(dir, base, ext);
      tasks.insert(
        0,
        Task(
          id: nid(),
          title: base,
          url: o.url,
          path: p,
          tmpV: '$p.part',
          quality: o.label,
          ext: ext,
          total: o.bytes,
          chunks: o.bytes > 0 ? (o.bytes / kChunk).ceil() : 0,
          referer: c.page,
          thumb: c.thumb.isEmpty ? null : c.thumb,
          durSec: ds,
        ),
      );
    }
    save();
    pump();
    notifyListeners();
    snack(
      'بدأ التحميل: $base',
      ic: Icons.download_rounded,
      col: C.cyan,
      act: 'الملفات',
      onAct: () => tabIdx.value = 1,
    );
  }

  Future<void> startRemote(
    StreamOpt o,
    Capture c,
    String fileName, {
    StreamOpt? audio,
  }) async {
    if (o.formatId.isEmpty) {
      snack(
        'معرّف الجودة غير صالح — أعد فحص الرابط',
        ic: Icons.error_outline_rounded,
        col: C.red,
      );
      return;
    }
    final String base = safeName(fileName.isEmpty ? c.title : fileName);
    final String ext = o.isAudio
        ? 'm4a'
        : (o.mime.contains('webm') ? 'webm' : 'mp4');
    final String path = await uniq(dir, base, ext);
    tasks.insert(
      0,
      Task(
        id: nid(),
        title: base,
        url: c.page,
        path: path,
        tmpV: '$path.part',
        quality: o.label,
        ext: ext,
        audio: o.isAudio,
        total: -1,
        remote: true,
        remoteFormatId: o.formatId,
        remoteAudioOnly: o.isAudio,
        remoteMergeAudio: o.isVideo && audio != null,
        thumb: c.thumb.isEmpty ? null : c.thumb,
        referer: c.page,
        durSec: c.duration?.inSeconds ?? 0,
      ),
    );
    save();
    pump();
    notifyListeners();
    snack(
      'أُرسل إلى خادم التحميل: $base',
      ic: Icons.cloud_download_rounded,
      col: C.cyan,
      act: 'الملفات',
      onAct: () => tabIdx.value = 1,
    );
  }

  Future<void> direct(String url, String title) async {
    String ext = 'mp4';
    if (url.toLowerCase().contains('.webm')) ext = 'webm';
    if (url.toLowerCase().contains('.m4a')) ext = 'm4a';
    final String base = safeName(title);
    final String p = await uniq(dir, base, ext);
    tasks.insert(
      0,
      Task(
        id: nid(),
        title: base,
        url: url,
        path: p,
        tmpV: '$p.part',
        quality: ext.toUpperCase(),
        ext: ext,
        audio: ext == 'm4a',
      ),
    );
    save();
    pump();
    notifyListeners();
    snack(
      'بدأ التحميل: $base',
      ic: Icons.download_rounded,
      col: C.cyan,
      act: 'الملفات',
      onAct: () => tabIdx.value = 1,
    );
  }

  void pump() {
    int slots = concurrent - tasks.where((t) => t.running).length;
    for (final Task t in tasks) {
      if (slots <= 0) break;
      if (t.state == TS.queued) {
        slots--;
        t.token = CancelToken();
        t.stopReq = false;
        t.error = null;
        t.merging = false;
        t.state = TS.run;
        t.lastTick = t.got;
        unawaited(run(t));
      }
    }
    unawaited(_wake(tasks.any((t) => t.running)));
    notifyListeners();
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

  Future<void> run(Task t) async {
    try {
      if (t.remote) {
        await runRemote(t);
      } else if (t.merge) {
        final String? a = t.audioUrl;
        if (a == null) throw 'رابط الصوت مفقود';
        final String va = t.tmpA ?? '${t.path}.a.tmp';
        t.tmpA = va;
        if (t.phase == 0) {
          await fetch(t, t.url, t.tmpV);
          if (t.stopReq || t.removed) throw 'stop';
          t.phase = 1;
          t.got = 0;
          t.lastTick = 0;
          t.total = t.audioBytes > 0 ? t.audioBytes : -1;
          t.chunks = t.audioBytes > 0 ? (t.audioBytes / kChunk).ceil() : 0;
          notifyListeners();
        }
        if (t.phase == 1) {
          await fetch(t, a, va);
          if (t.stopReq || t.removed) throw 'stop';
          t.phase = 2;
        }
        t.merging = true;
        t.speed = 0;
        notifyListeners();
        try {
          await muxMp4(t.tmpV, va, t.path);
        } catch (e) {
          log('mux: $e');
          final String f = await uniq(dir, '${safeName(t.title)} [صوت]', 'm4a');
          await File(va).rename(f);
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
        for (final String p in <String>[t.tmpV, va, '${t.path}.tmp']) {
          final File f = File(p);
          if (await f.exists()) await f.delete().catchError((_) => f);
        }
      } else {
        await fetch(t, t.url, t.tmpV);
      }
      String target = t.path;
      if (!t.merge) {
        if (await File(target).exists()) {
          final int dot = t.path.lastIndexOf('.');
          target = await uniq(
            dir,
            t.path.substring(dir.length + 1, dot),
            t.ext,
          );
        }
        await File(t.tmpV).rename(target);
      } else if (target != t.path && await File(t.path).exists()) {
        await File(t.path).rename(target);
      }
      t.path = target;
      if (t.remote && t.remoteJobId != null) {
        try {
          await downloadApi.deleteFile(t.remoteJobId!);
        } catch (e) {
          log('server cleanup ${t.remoteJobId}: $e');
        }
      }
      t.state = TS.done;
      t.merging = false;
      t.finished = DateTime.now();
      t.total = await File(target).length();
      t.got = t.total;
      unawaited(HapticFeedback.mediumImpact());
      snack(
        'تم تحميل "${t.title}" بنجاح',
        act: 'تشغيل',
        onAct: () => openPlayer(t),
      );
    } catch (e) {
      if (t.removed) return;
      t.merging = false;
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

  Future<void> runRemote(Task t) async {
    String? jobId = t.remoteJobId;
    if (jobId == null) {
      final String? formatId = t.remoteFormatId;
      if (formatId == null || formatId.isEmpty) {
        throw const DownloadApiException('معرّف صيغة التنزيل غير محفوظ.');
      }
      jobId = await downloadApi.createJob(
        url: t.url,
        formatId: formatId,
        audioOnly: t.remoteAudioOnly,
        mergeAudio: t.remoteMergeAudio,
        filename: t.title,
      );
      t.remoteJobId = jobId;
      save();
    }

    while (true) {
      if (t.stopReq || t.removed) throw 'stop';
      final Map<String, dynamic> status = await downloadApi.getJob(jobId);
      final String state = status['state'] as String? ?? '';
      if (state == 'completed') break;
      if (state == 'failed') {
        throw DownloadApiException(
          status['error'] as String? ?? 'فشل خادم التحميل.',
        );
      }
      if (state == 'cancelled' || state == 'deleted') {
        throw const DownloadApiException('أُلغي التنزيل على الخادم.');
      }
      if (state != 'queued' &&
          state != 'downloading' &&
          state != 'processing') {
        throw DownloadApiException('حالة مهمة غير معروفة: $state');
      }
      t.got = (status['downloaded_bytes'] as num?)?.toInt() ?? t.got;
      t.total = (status['total_bytes'] as num?)?.toInt() ?? -1;
      t.merging = state == 'processing';
      notifyListeners();
      await Future<void>.delayed(const Duration(seconds: 1));
    }

    if (t.stopReq || t.removed) throw 'stop';
    t.merging = true;
    notifyListeners();
    await downloadApi.downloadJob(
      id: jobId,
      savePath: t.tmpV,
      cancelToken: t.token!,
      onProgress: (received, total) {
        t.got = received;
        if (total > 0) t.total = total;
        t.merging = false;
        notifyListeners();
      },
    );
    if (t.stopReq || t.removed) throw 'stop';
    final File downloaded = File(t.tmpV);
    if (!await downloaded.exists() || await downloaded.length() == 0) {
      throw const DownloadApiException('استلم التطبيق ملفاً فارغاً.');
    }
  }

  Future<void> fetch(Task t, String url, String path) async {
    final File f = File(path);
    final int have = await f.exists() ? await f.length() : 0;
    int total = t.total;
    bool ranges = false;
    Response<ResponseBody>? full;

    final Response<ResponseBody> probe = await dio.get<ResponseBody>(
      url,
      cancelToken: t.token,
      options: Options(
        responseType: ResponseType.stream,
        headers: hdr(t, range: 'bytes=0-0'),
        validateStatus: (s) => s != null && s < 500,
      ),
    );
    if (probe.statusCode == 206) {
      ranges = true;
      final int? tot = int.tryParse(
        (probe.headers.value('content-range') ?? '').split('/').last,
      );
      if (tot != null && tot > 0) total = tot;
      await probe.data!.stream.drain<void>();
    } else if (probe.statusCode == 200) {
      final int cl =
          int.tryParse(probe.headers.value('content-length') ?? '') ?? -1;
      if (cl > 0) total = cl;
      full = probe;
    } else {
      await probe.data?.stream.drain<void>();
      throw DioException(
        requestOptions: RequestOptions(path: url),
        response: Response<dynamic>(
          requestOptions: RequestOptions(path: url),
          statusCode: probe.statusCode,
        ),
      );
    }
    t.total = total;
    if (total > 0) t.chunks = (total / kChunk).ceil();

    if (full != null) {
      if (await f.exists()) await f.delete();
      await pour(t, full, f, 0);
      return;
    }

    if (ranges && total > 0) {
      int pos = have > total ? 0 : have;
      if (pos == 0 && await f.exists()) await f.delete();
      t.got = pos;
      t.lastTick = pos;
      final RandomAccessFile raf = await f.open(mode: FileMode.append);
      bool ignored = false;
      try {
        while (pos < total && !ignored) {
          if (t.stopReq || t.removed) throw 'stop';
          final int end = math.min(total - 1, pos + kChunk - 1);
          int tries = 0;
          bool ok = false;
          while (!ok) {
            try {
              final Response<ResponseBody> r = await dio.get<ResponseBody>(
                url,
                cancelToken: t.token,
                options: Options(
                  responseType: ResponseType.stream,
                  headers: hdr(t, range: 'bytes=$pos-$end'),
                  validateStatus: (s) => s == 206 || s == 200,
                ),
              );
              if (r.statusCode == 200) {
                ignored = true;
                await r.data!.stream.drain<void>();
                ok = true;
              } else {
                await for (final List<int> ch in r.data!.stream) {
                  if (t.stopReq || t.removed) {
                    t.token?.cancel();
                    throw 'stop';
                  }
                  await raf.writeFrom(ch);
                  pos += ch.length;
                  t.got = pos;
                }
                ok = true;
              }
            } on DioException catch (e) {
              if (e.type == DioExceptionType.cancel || t.stopReq || t.removed) {
                rethrow;
              }
              if (e.response?.statusCode == 403) rethrow;
              tries++;
              if (tries > 5) rethrow;
              await Future<void>.delayed(Duration(seconds: tries * 2));
              pos = await f.length();
              t.got = pos;
            }
          }
          t.chunk = (pos / kChunk).floor();
          notifyListeners();
        }
      } finally {
        await raf.close();
      }
      if (ignored) {
        if (await f.exists()) await f.delete();
        await plain(t, url, f, 0);
        return;
      }
      if (await f.length() < total) throw 'الملف غير مكتمل';
      t.got = await f.length();
      return;
    }
    await plain(t, url, f, have);
  }

  Future<void> plain(Task t, String url, File f, int have) async {
    int attempt = 0, start = have;
    while (true) {
      if (t.stopReq || t.removed) throw 'stop';
      try {
        final Response<ResponseBody> r = await dio.get<ResponseBody>(
          url,
          cancelToken: t.token,
          options: Options(
            responseType: ResponseType.stream,
            headers: hdr(t, range: start > 0 ? 'bytes=$start-' : null),
            validateStatus: (s) => s != null && s < 400,
          ),
        );
        if (start > 0 && r.statusCode != 206) {
          start = 0;
          if (await f.exists()) await f.delete();
        }
        final int cl =
            int.tryParse(r.headers.value('content-length') ?? '') ?? -1;
        if (r.statusCode == 206) {
          final int? tot = int.tryParse(
            (r.headers.value('content-range') ?? '').split('/').last,
          );
          if (tot != null && tot > 0) t.total = tot;
        } else if (cl > 0) {
          t.total = cl;
        }
        await pour(t, r, f, start);
        return;
      } on DioException catch (e) {
        if (e.type == DioExceptionType.cancel || t.stopReq || t.removed) {
          rethrow;
        }
        attempt++;
        if (attempt > 4) rethrow;
        await Future<void>.delayed(Duration(seconds: attempt * 2));
        start = await f.exists() ? await f.length() : 0;
      }
    }
  }

  Future<void> pour(Task t, Response<ResponseBody> r, File f, int start) async {
    t.got = start;
    t.lastTick = start;
    final RandomAccessFile raf = await f.open(mode: FileMode.append);
    try {
      await for (final List<int> ch in r.data!.stream) {
        if (t.stopReq || t.removed) {
          t.token?.cancel();
          throw 'stop';
        }
        await raf.writeFrom(ch);
        t.got += ch.length;
      }
    } finally {
      await raf.close();
    }
    if (t.got == 0) throw 'ملف فارغ';
  }

  void pause(Task t) {
    if (t.state == TS.queued) {
      t.state = TS.pause;
    } else if (t.running) {
      t.stopReq = true;
      t.state = TS.pause;
      t.token?.cancel();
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

  void cancel(Task t) {
    t.removed = true;
    t.stopReq = true;
    t.token?.cancel();
    final String? jobId = t.remoteJobId;
    if (t.remote && jobId != null) {
      unawaited(
        downloadApi.deleteJob(jobId).catchError((Object error) {
          log('server cancel $jobId: $error');
        }),
      );
    }
    tasks.remove(t);
    unawaited(() async {
      for (final String? p in <String?>[t.tmpV, t.tmpA, '${t.path}.tmp']) {
        if (p == null) continue;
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
      playbackPositions.remove(t.path);
      final File f = File(t.path);
      if (await f.exists()) await f.delete().catchError((_) => f);
    }
    save();
    notifyListeners();
  }
}

final Store store = Store();

// ══════════════════ ودجت ══════════════════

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

Widget gBtn(
  String l,
  IconData i,
  VoidCallback? onTap, {
  List<Color> cs = C.ocean,
}) => GestureDetector(
  onTap: onTap,
  behavior: HitTestBehavior.opaque,
  child: Container(
    width: double.infinity,
    padding: const EdgeInsets.symmetric(vertical: 13),
    decoration: BoxDecoration(
      gradient: grad(cs),
      borderRadius: BorderRadius.circular(14),
      boxShadow: [BoxShadow(color: op(cs.first, .35), blurRadius: 14)],
    ),
    child: Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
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

Widget cBtn(IconData i, List<Color> cs, double s, VoidCallback? onTap) =>
    GestureDetector(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: Container(
        width: s,
        height: s,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          gradient: grad(cs),
          boxShadow: [BoxShadow(color: op(cs.first, .45), blurRadius: 9)],
        ),
        child: Icon(i, size: s * .54, color: Colors.white),
      ),
    );

Widget empty(
  IconData i,
  String t,
  String s, {
  String? act,
  VoidCallback? onAct,
}) => Center(
  child: Padding(
    padding: const EdgeInsets.all(30),
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 86,
          height: 86,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            gradient: LinearGradient(colors: [op(C.teal, .25), op(C.blue, .2)]),
            border: Border.all(color: C.line),
          ),
          child: Icon(i, size: 38, color: C.cyan),
        ),
        const SizedBox(height: 16),
        Text(
          t,
          style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w900),
        ),
        const SizedBox(height: 6),
        Text(
          s,
          textAlign: TextAlign.center,
          style: const TextStyle(color: C.dim, fontSize: 13, height: 1.8),
        ),
        if (act != null) ...[
          const SizedBox(height: 16),
          SizedBox(width: 220, child: gBtn(act, Icons.public_rounded, onAct)),
        ],
      ],
    ),
  ),
);

Widget sec(String t) => Container(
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

Future<T?> sheet<T>(BuildContext c, WidgetBuilder b) => showModalBottomSheet<T>(
  context: c,
  isScrollControlled: true,
  useSafeArea: true,
  backgroundColor: Colors.transparent,
  barrierColor: const Color(0xB3000000),
  builder: (x) => Padding(
    padding: EdgeInsets.only(bottom: MediaQuery.of(x).viewInsets.bottom),
    child: Container(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.of(x).size.height * .88,
      ),
      decoration: const BoxDecoration(
        color: C.card,
        borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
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
              padding: const EdgeInsets.fromLTRB(18, 12, 18, 22),
              child: b(x),
            ),
          ),
        ],
      ),
    ),
  ),
);

Widget bar(double f, {List<Color> cs = C.ocean, double h = 6}) => ClipRRect(
  borderRadius: BorderRadius.circular(9),
  child: Container(
    height: h,
    color: op(C.line, .6),
    child: f < 0
        ? Container(color: op(C.cyan, .5))
        : TweenAnimationBuilder<double>(
            tween: Tween<double>(begin: 0, end: f.clamp(0.0, 1.0).toDouble()),
            duration: const Duration(milliseconds: 400),
            builder: (_, v, __) => Align(
              alignment: Alignment.centerLeft,
              child: FractionallySizedBox(
                widthFactor: v.clamp(0.004, 1.0).toDouble(),
                child: Container(decoration: BoxDecoration(gradient: grad(cs))),
              ),
            ),
          ),
  ),
);

Widget thumbOf(Task t, {double w = 46, double h = 46, double r = 23}) {
  final String? th = t.thumb;
  return ClipRRect(
    borderRadius: BorderRadius.circular(r),
    child: SizedBox(
      width: w,
      height: h,
      child: th != null && th.isNotEmpty
          ? Image.network(
              th,
              fit: BoxFit.cover,
              cacheWidth: 200,
              errorBuilder: (_, __, ___) => thumbFall(t),
            )
          : thumbFall(t),
    ),
  );
}

Widget thumbFall(Task t) => Container(
  decoration: BoxDecoration(
    gradient: LinearGradient(
      colors: t.audio
          ? [op(C.violet, .55), op(C.blue, .3)]
          : [op(C.teal, .5), op(C.blue, .3)],
    ),
  ),
  child: Icon(
    t.audio ? Icons.music_note_rounded : Icons.play_arrow_rounded,
    color: Colors.white,
    size: 22,
  ),
);

// ══════════════════ المشغّل العام (Jukebox) ══════════════════
//  مشغّل واحد للتطبيق كله: قائمة تشغيل + تتابع تلقائي + شريط مصغّر.

class Jukebox extends ChangeNotifier {
  List<Track> queue = <Track>[];
  int index = -1;
  VideoPlayerController? c;
  bool loading = false, failed = false;
  int loopMode = 0; // 0 بدون · 1 كل القائمة · 2 المقطع الحالي
  double speed = 1, volume = 1;
  int _gen = 0;
  bool _ended = false;
  Timer? _positionTimer;

  Track? get cur => (index >= 0 && index < queue.length) ? queue[index] : null;
  bool get playing => c?.value.isPlaying ?? false;
  bool get hasNext => index + 1 < queue.length;
  bool get hasPrev => index > 0;
  bool isCurrent(String? path) => path != null && cur?.path == path;

  Future<void> playQueue(List<Track> q, int i) async {
    if (q.isEmpty) return;
    _persistPosition();
    queue = List<Track>.of(q);
    index = i.clamp(0, q.length - 1);
    await _open();
  }

  VideoPlayerController _make(Track t) {
    final String? p = t.path;
    if (p != null) return VideoPlayerController.file(File(p));
    final Map<String, String> h = <String, String>{'User-Agent': uaMobile};
    final String? r = t.referer;
    if (r != null && r.isNotEmpty) {
      h['Referer'] = r;
      final Uri? u = Uri.tryParse(r);
      if (u != null && u.hasScheme) h['Origin'] = u.origin;
    }
    return VideoPlayerController.networkUrl(Uri.parse(t.url!), httpHeaders: h);
  }

  Future<void> _open() async {
    final Track? t = cur;
    if (t == null) return;
    final int gen = ++_gen;
    final VideoPlayerController? old = c;
    old?.removeListener(_on);
    c = null;
    loading = true;
    failed = false;
    _ended = false;
    notifyListeners();
    unawaited(old?.dispose() ?? Future<void>.value());
    VideoPlayerController? made;
    try {
      final VideoPlayerController x = _make(t);
      made = x;
      await x.initialize();
      if (gen != _gen) {
        unawaited(x.dispose());
        return;
      }
      final String? path = t.path;
      final int savedMs = path == null ? 0 : store.playbackPositions[path] ?? 0;
      if (path != null && savedMs > 0) {
        final Duration saved = Duration(milliseconds: savedMs);
        if (saved < x.value.duration - const Duration(seconds: 3)) {
          await x.seekTo(saved);
        } else {
          store.setPlaybackPosition(path, Duration.zero);
        }
      }
      c = x;
      x.addListener(_on);
      await x.setPlaybackSpeed(speed);
      await x.setVolume(volume);
      await x.play();
      loading = false;
    } catch (e) {
      store.log('player: $e');
      unawaited(made?.dispose() ?? Future<void>.value());
      if (gen == _gen) {
        c = null;
        failed = true;
        loading = false;
      }
    }
    if (gen == _gen) notifyListeners();
  }

  void _on() {
    final VideoPlayerController? x = c;
    if (x == null) return;
    final VideoPlayerValue v = x.value;
    if (cur?.path != null && v.isInitialized) _schedulePositionSave();
    if (v.duration > Duration.zero) {
      if (!_ended && v.position >= v.duration) {
        _ended = true;
        _persistPosition();
        unawaited(_finished());
      } else if (_ended &&
          v.position < v.duration - const Duration(seconds: 1)) {
        _ended = false;
      }
    }
    notifyListeners();
  }

  Future<void> _finished() async {
    if (loopMode == 2 || (loopMode == 1 && queue.length == 1)) {
      await c?.seekTo(Duration.zero);
      _persistPosition();
      await c?.play();
      _ended = false;
      return;
    }
    if (hasNext) {
      _persistPosition();
      index++;
      await _open();
    } else if (loopMode == 1) {
      _persistPosition();
      index = 0;
      await _open();
    }
  }

  Future<void> next() async {
    if (hasNext) {
      _persistPosition();
      index++;
      await _open();
    } else if (queue.length > 1 && loopMode == 1) {
      index = 0;
      await _open();
    }
  }

  Future<void> prev() async {
    final Duration pos = c?.value.position ?? Duration.zero;
    if (pos > const Duration(seconds: 3) || !hasPrev) {
      await seek(Duration.zero);
      return;
    }
    _persistPosition();
    index--;
    await _open();
  }

  Future<void> jump(int i) async {
    if (i < 0 || i >= queue.length) return;
    _persistPosition();
    index = i;
    await _open();
  }

  Future<void> toggle() async {
    final VideoPlayerController? x = c;
    if (x == null) return;
    if (x.value.isPlaying) {
      await x.pause();
      _persistPosition();
    } else {
      if (_ended) {
        await x.seekTo(Duration.zero);
        _ended = false;
      }
      await x.play();
    }
    notifyListeners();
  }

  Future<void> seek(Duration d) async {
    await c?.seekTo(d);
    _ended = false;
  }

  Future<void> setSpeed(double s) async {
    speed = s;
    await c?.setPlaybackSpeed(s);
    notifyListeners();
  }

  Future<void> setVolume(double value) async {
    volume = value.clamp(0.0, 1.0).toDouble();
    await c?.setVolume(volume);
    notifyListeners();
  }

  void _schedulePositionSave() {
    if (_positionTimer != null) return;
    _positionTimer = Timer(const Duration(seconds: 5), _persistPosition);
  }

  void _persistPosition() {
    _positionTimer?.cancel();
    _positionTimer = null;
    final String? path = cur?.path;
    final VideoPlayerValue? value = c?.value;
    if (path == null || value == null || !value.isInitialized) return;
    if (value.duration > Duration.zero &&
        value.duration - value.position <= const Duration(seconds: 3)) {
      store.setPlaybackPosition(path, Duration.zero);
    } else {
      store.setPlaybackPosition(path, value.position);
    }
  }

  void cycleLoop() {
    loopMode = (loopMode + 1) % 3;
    notifyListeners();
  }

  Future<void> stop() async {
    _persistPosition();
    _gen++;
    _positionTimer?.cancel();
    _positionTimer = null;
    final VideoPlayerController? x = c;
    x?.removeListener(_on);
    c = null;
    queue = <Track>[];
    index = -1;
    loading = false;
    failed = false;
    notifyListeners();
    await x?.dispose();
  }
}

final Jukebox jb = Jukebox();

class MiniPlayer extends StatelessWidget {
  const MiniPlayer({super.key});
  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: jb,
    builder: (_, __) {
      final Track? t = jb.cur;
      if (t == null) return const SizedBox.shrink();
      final VideoPlayerValue? v = jb.c?.value;
      final double f = (v == null || v.duration.inMilliseconds <= 0)
          ? 0
          : (v.position.inMilliseconds / v.duration.inMilliseconds)
                .clamp(0.0, 1.0)
                .toDouble();
      final String? th = t.thumb;
      return GestureDetector(
        onTap: openPlayerPage,
        behavior: HitTestBehavior.opaque,
        child: Container(
          margin: const EdgeInsets.fromLTRB(14, 0, 14, 8),
          decoration: BoxDecoration(
            color: C.card,
            borderRadius: BorderRadius.circular(18),
            border: Border.all(color: op(C.cyan, .35)),
            boxShadow: [BoxShadow(color: op(Colors.black, .6), blurRadius: 18)],
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Directionality(
                textDirection: TextDirection.ltr,
                child: ClipRRect(
                  borderRadius: const BorderRadius.vertical(
                    top: Radius.circular(18),
                  ),
                  child: LinearProgressIndicator(
                    value: f,
                    minHeight: 3,
                    backgroundColor: op(C.line, .7),
                    color: C.cyan,
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(10, 8, 6, 8),
                child: Row(
                  children: [
                    ClipRRect(
                      borderRadius: BorderRadius.circular(10),
                      child: SizedBox(
                        width: 40,
                        height: 40,
                        child: th != null && th.isNotEmpty
                            ? Image.network(
                                th,
                                fit: BoxFit.cover,
                                cacheWidth: 120,
                                errorBuilder: (_, __, ___) => miniIcon(t),
                              )
                            : miniIcon(t),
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
                              fontSize: 12.5,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                          Text(
                            jb.failed
                                ? 'تعذر التشغيل'
                                : (jb.loading
                                      ? 'جارٍ التحميل…'
                                      : (jb.queue.length > 1
                                            ? '${jb.index + 1} / ${jb.queue.length}'
                                            : (t.quality.isEmpty
                                                  ? 'مشغّل طرب'
                                                  : t.quality))),
                            style: TextStyle(
                              color: jb.failed ? C.red : C.dim,
                              fontSize: 10.5,
                            ),
                          ),
                        ],
                      ),
                    ),
                    Directionality(
                      textDirection: TextDirection.ltr,
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          IconButton(
                            onPressed: jb.hasPrev ? jb.prev : null,
                            visualDensity: VisualDensity.compact,
                            icon: Icon(
                              Icons.skip_previous_rounded,
                              color: jb.hasPrev ? C.text : C.dim,
                            ),
                          ),
                          jb.loading
                              ? const Padding(
                                  padding: EdgeInsets.all(10),
                                  child: SizedBox(
                                    width: 20,
                                    height: 20,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2.2,
                                      color: C.cyan,
                                    ),
                                  ),
                                )
                              : cBtn(
                                  jb.playing
                                      ? Icons.pause_rounded
                                      : Icons.play_arrow_rounded,
                                  C.wave,
                                  38,
                                  jb.toggle,
                                ),
                          IconButton(
                            onPressed: jb.hasNext ? jb.next : null,
                            visualDensity: VisualDensity.compact,
                            icon: Icon(
                              Icons.skip_next_rounded,
                              color: jb.hasNext ? C.text : C.dim,
                            ),
                          ),
                        ],
                      ),
                    ),
                    IconButton(
                      onPressed: jb.stop,
                      visualDensity: VisualDensity.compact,
                      icon: const Icon(
                        Icons.close_rounded,
                        color: C.dim,
                        size: 20,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      );
    },
  );

  Widget miniIcon(Track t) => Container(
    decoration: BoxDecoration(
      gradient: LinearGradient(
        colors: t.audio
            ? [op(C.violet, .55), op(C.blue, .3)]
            : [op(C.teal, .5), op(C.blue, .3)],
      ),
    ),
    child: Icon(
      t.audio ? Icons.music_note_rounded : Icons.play_arrow_rounded,
      color: Colors.white,
      size: 22,
    ),
  );
}

// ══════════════════ الجذر ══════════════════

class Root extends StatefulWidget {
  const Root({super.key});
  @override
  State<Root> createState() => _RootState();
}

class _RootState extends State<Root> {
  int i = 0;
  @override
  void initState() {
    super.initState();
    tabIdx.addListener(onTab);
  }

  void onTab() {
    if (mounted) setState(() => i = tabIdx.value);
  }

  @override
  void dispose() {
    tabIdx.removeListener(onTab);
    super.dispose();
  }

  Future<void> onPop(bool did, Object? r) async {
    if (did) return;
    if (i != 0) {
      setState(() => i = 0);
      tabIdx.value = 0;
      return;
    }
    unawaited(SystemNavigator.pop());
  }

  @override
  Widget build(BuildContext context) {
    const List<IconData> ic = [
      Icons.cloud_download_rounded,
      Icons.music_note_rounded,
      Icons.video_library_rounded,
      Icons.more_horiz_rounded,
    ];
    const List<String> lb = ['المصادر', 'الملفات', 'القوائم', 'المزيد'];
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: onPop,
      child: Scaffold(
        extendBody: true,
        body: IndexedStack(
          index: i,
          children: const [SourcesPage(), FilesPage(), ListsPage(), MorePage()],
        ),
        bottomNavigationBar: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const MiniPlayer(),
            ListenableBuilder(
              listenable: store,
              builder: (_, __) => SafeArea(
                top: false,
                child: Container(
                  margin: const EdgeInsets.fromLTRB(14, 0, 14, 10),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 6,
                    vertical: 8,
                  ),
                  decoration: BoxDecoration(
                    color: C.card,
                    borderRadius: BorderRadius.circular(28),
                    border: Border.all(color: C.line),
                    boxShadow: [
                      BoxShadow(
                        color: op(Colors.black, .6),
                        blurRadius: 20,
                        offset: const Offset(0, 6),
                      ),
                    ],
                  ),
                  child: Row(
                    children: List.generate(4, (k) {
                      final bool on = k == i;
                      final int b = k == 1 ? store.badge : 0;
                      return Expanded(
                        child: GestureDetector(
                          behavior: HitTestBehavior.opaque,
                          onTap: () {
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
                              children: [
                                Stack(
                                  clipBehavior: Clip.none,
                                  children: [
                                    Icon(
                                      ic[k],
                                      size: 21,
                                      color: on ? C.cyan : C.dim,
                                    ),
                                    if (b > 0)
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
                                            borderRadius: BorderRadius.circular(
                                              9,
                                            ),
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
                                  ],
                                ),
                                const SizedBox(height: 3),
                                Text(
                                  lb[k],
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
              ),
            ),
          ],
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
      var pr=null;
      try{
        var mp=document.getElementById('movie_player');
        if(mp&&mp.getPlayerResponse) pr=mp.getPlayerResponse();
      }catch(e){}
      if(!pr) pr=window.ytInitialPlayerResponse;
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
            if(!u&&x.signatureCipher){
              try{
                var sp=new URLSearchParams(x.signatureCipher);
                if(!sp.get('s')) u=sp.get('url');
              }catch(e){}
            }
            if(u) out.player.push({url:u,itag:x.itag||0,mime:x.mimeType||'',q:x.qualityLabel||x.quality||'',len:x.contentLength?parseInt(x.contentLength):0,h:x.height||0,fps:x.fps||0,br:x.averageBitrate||x.bitrate||0});
          });
        }
      }
    }catch(e){}
    try{
      var og=document.querySelector('meta[property="og:image"]'); if(og) out.thumb=og.getAttribute('content')||out.thumb;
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
  window.__lqCollect=collect;
  if(window.__lqT) return;
  window.__lqT=setInterval(function(){ try{ Lq.postMessage(collect()); }catch(e){} },2000);
  try{ Lq.postMessage(collect()); }catch(e){}
})();
''';

class BrowserHost extends StatefulWidget {
  final String url;
  const BrowserHost(this.url, {super.key});
  @override
  State<BrowserHost> createState() => _BrowserHostState();
}

class _BrowserHostState extends State<BrowserHost> {
  WebViewController? c;
  final TextEditingController urlC = TextEditingController();
  String cur = '';
  String? pageError;
  int prog = 0;
  bool probing = false, asked = false;
  String probedFor = '';
  Timer? probeTimer;
  Future<void> _webViewReady = Future<void>.value();
  bool get ok => Platform.isAndroid || Platform.isIOS;

  @override
  void initState() {
    super.initState();
    cur = widget.url;
    urlC.text = widget.url;
    if (!ok) return;
    final WebViewController controller = WebViewController();
    c = controller;
    store.web = controller;
    _webViewReady = _configureWebView(controller);
  }

  Future<void> _configureWebView(WebViewController controller) async {
    try {
      await controller.setJavaScriptMode(JavaScriptMode.unrestricted);
      await controller.setBackgroundColor(Colors.black);
      await controller.setUserAgent(uaMobile);
      await controller.addJavaScriptChannel('Lq', onMessageReceived: onMsg);
      await controller.setNavigationDelegate(
        NavigationDelegate(
          onPageStarted: (u) {
            if (mounted) {
              setState(() {
                cur = u;
                urlC.text = u;
                pageError = null;
                prog = 0;
                asked = false;
                store.cap = null;
              });
            }
          },
          onProgress: (p) {
            if (mounted) setState(() => prog = p);
          },
          onUrlChange: (x) {
            final String u = x.url ?? '';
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
          },
          onPageFinished: (u) {
            unawaited(controller.runJavaScript(kSniff));
            if (mounted) setState(() => prog = 100);
            if (isVideoPage(u) && !asked) startProbe();
          },
          onWebResourceError: (WebResourceError error) {
            if (error.isForMainFrame == false) return;
            final String detail = error.description.trim();
            store.log(
              'webview ${error.errorCode}: $detail (${error.url ?? cur})',
            );
            if (mounted) {
              setState(
                () => pageError = detail.isEmpty
                    ? 'تعذر تحميل الصفحة (رمز ${error.errorCode})'
                    : '$detail (${error.errorCode})',
              );
            }
          },
        ),
      );
      await controller.loadRequest(Uri.parse(widget.url));
    } catch (e) {
      store.log('webview: $e');
      if (mounted) setState(() => pageError = errText(e));
    }
  }

  static bool isVideoPage(String u) {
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

  void onMsg(JavaScriptMessage m) {
    try {
      final Map<String, dynamic> j =
          jsonDecode(m.message) as Map<String, dynamic>;
      final Capture cap = store.parseCapture(j, cur);
      if (cap.opts.isEmpty) return;
      store.setCap(cap);
      if (probing && !asked && !downloadApi.isConfigured) {
        asked = true;
        stopProbe();
        openSheet(cap);
      }
    } catch (_) {}
  }

  void startProbe() {
    stopProbe();
    setState(() => probing = true);
    probeTimer = Timer(const Duration(seconds: 22), () {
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
    if (downloadApi.isConfigured) {
      unawaited(_tryServerInspect(cur));
    }
  }

  void stopProbe() {
    probeTimer?.cancel();
    probeTimer = null;
    if (mounted) setState(() => probing = false);
  }

  Future<bool> _tryServerInspect(String page) async {
    try {
      final Map<String, dynamic> info = await downloadApi.inspect(page);
      if (!mounted || page != cur || asked) return asked;
      final Capture capture = store.parseApiCapture(info, page);
      if (capture.opts.isEmpty) {
        throw const DownloadApiException(
          'لم يُرجع الخادم جودات قابلة للتنزيل.',
        );
      }
      store.setCap(capture);
      asked = true;
      stopProbe();
      openSheet(capture);
      return true;
    } catch (e) {
      store.log('api inspect: $e');
      if (!mounted || page != cur) return false;
      final Capture? fallback = store.cap;
      if (fallback != null &&
          !fallback.serverBacked &&
          fallback.opts.isNotEmpty) {
        asked = true;
        stopProbe();
        snack(
          'تعذر الخادم؛ سيُستخدم التنزيل المباشر',
          ic: Icons.info_outline_rounded,
          col: C.amber,
        );
        openSheet(fallback);
        return true;
      }
      snack(
        'تعذر الاتصال بخادم التحميل: ${errText(e)}',
        ic: Icons.cloud_off_rounded,
        col: C.amber,
      );
      return false;
    }
  }

  Future<void> manual() async {
    final WebViewController? w = c;
    if (w == null) return;
    setState(() => probing = true);
    if (downloadApi.isConfigured) {
      final bool handled = await _tryServerInspect(cur);
      if (!mounted || handled) return;
    }
    try {
      await w.runJavaScript('window.__lqT=null;');
      await w.runJavaScript(kSniff);
      await Future<void>.delayed(const Duration(milliseconds: 900));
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
      stopProbe();
    }
  }

  void openSheet(Capture cap) => sheet(context, (_) => DownloadSheet(cap));

  void load(String v) {
    String u = v.trim();
    if (u.isEmpty) return;
    if (!RegExp(r'^https?://').hasMatch(u)) {
      u = (u.contains('.') && !u.contains(' '))
          ? 'https://$u'
          : 'https://www.google.com/search?q=${Uri.encodeComponent(u)}';
    }
    setState(() {
      cur = u;
      asked = false;
      pageError = null;
      prog = 0;
      store.cap = null;
    });
    unawaited(_navigate(u));
  }

  Future<void> _navigate(String url) async {
    try {
      await _webViewReady;
      await c?.loadRequest(Uri.parse(url));
    } catch (e) {
      store.log('webview navigation: $e');
      if (mounted) setState(() => pageError = errText(e));
    }
  }

  @override
  void dispose() {
    probeTimer?.cancel();
    urlC.dispose();
    store.web = null;
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final WebViewController? w = c;
    return Scaffold(
      backgroundColor: Colors.black,
      body: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(10, 8, 10, 6),
              child: Row(
                children: [
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 4,
                      vertical: 3,
                    ),
                    decoration: dec(color: C.card, r: 20),
                    child: Row(
                      children: [
                        IconButton(
                          onPressed: manual,
                          visualDensity: VisualDensity.compact,
                          icon: const Icon(
                            Icons.download_rounded,
                            color: C.cyan,
                            size: 21,
                          ),
                        ),
                        IconButton(
                          onPressed: () async {
                            if (w != null && await w.canGoBack()) {
                              unawaited(w.goBack());
                            }
                          },
                          visualDensity: VisualDensity.compact,
                          icon: const Icon(
                            Icons.arrow_back_rounded,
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
                    icon: const Icon(
                      Icons.refresh_rounded,
                      color: C.dim,
                      size: 20,
                    ),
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
                          style: const TextStyle(fontSize: 11.5, color: C.text),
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
                    padding: const EdgeInsets.symmetric(
                      horizontal: 4,
                      vertical: 3,
                    ),
                    decoration: dec(color: C.card, r: 20),
                    child: Row(
                      children: [
                        IconButton(
                          onPressed: () async {
                            if (w != null && await w.canGoForward()) {
                              unawaited(w.goForward());
                            }
                          },
                          visualDensity: VisualDensity.compact,
                          icon: const Icon(
                            Icons.arrow_forward_rounded,
                            color: C.dim,
                            size: 19,
                          ),
                        ),
                        IconButton(
                          onPressed: () => Navigator.pop(context),
                          visualDensity: VisualDensity.compact,
                          icon: const Icon(
                            Icons.close_rounded,
                            color: C.text,
                            size: 21,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            ListenableBuilder(
              listenable: store,
              builder: (_, __) {
                final List<Task> a = store.active
                    .where((t) => t.total > 0)
                    .toList();
                if (a.isEmpty) return const SizedBox.shrink();
                final int p = store.pctAll;
                return SizedBox(
                  height: 16,
                  child: Stack(
                    children: [
                      Positioned.fill(child: bar(p / 100, cs: C.ocean, h: 16)),
                      Center(
                        child: Text(
                          '$p%',
                          style: const TextStyle(
                            fontSize: 10.5,
                            fontWeight: FontWeight.w900,
                            color: Colors.white,
                          ),
                        ),
                      ),
                    ],
                  ),
                );
              },
            ),
            if (prog < 100) bar(prog / 100, cs: C.ocean, h: 2.5),
            Expanded(
              child: Stack(
                children: [
                  if (ok && w != null)
                    Positioned.fill(child: WebViewWidget(controller: w))
                  else
                    Positioned.fill(
                      child: empty(
                        Icons.public_off_rounded,
                        'المتصفح غير متاح',
                        'يعمل على أندرويد و iOS فقط.',
                      ),
                    ),
                  if (pageError != null)
                    Positioned.fill(
                      child: ColoredBox(
                        color: Colors.black.withValues(alpha: .92),
                        child: Center(
                          child: Padding(
                            padding: const EdgeInsets.all(28),
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                const Icon(
                                  Icons.public_off_rounded,
                                  color: C.amber,
                                  size: 42,
                                ),
                                const SizedBox(height: 12),
                                const Text(
                                  'تعذر فتح الموقع داخل التطبيق',
                                  textAlign: TextAlign.center,
                                  style: TextStyle(
                                    fontWeight: FontWeight.w900,
                                    fontSize: 15,
                                  ),
                                ),
                                const SizedBox(height: 8),
                                Text(
                                  pageError!,
                                  textAlign: TextAlign.center,
                                  style: const TextStyle(
                                    color: C.dim,
                                    fontSize: 12,
                                  ),
                                ),
                                const SizedBox(height: 14),
                                TextButton.icon(
                                  onPressed: w == null
                                      ? null
                                      : () => w.reload(),
                                  icon: const Icon(Icons.refresh_rounded),
                                  label: const Text('إعادة المحاولة'),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                  if (probing)
                    Positioned(
                      left: 0,
                      right: 0,
                      top: 110,
                      child: Center(
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 18,
                            vertical: 14,
                          ),
                          decoration: BoxDecoration(
                            color: op(Colors.black, .88),
                            borderRadius: BorderRadius.circular(14),
                            border: Border.all(color: C.line),
                          ),
                          child: const Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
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
                                style: TextStyle(
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.w800,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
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
    final TextEditingController c = TextEditingController(text: cap.title);
    final String? name = await showDialog<String>(
      context: ctx,
      builder: (x) => AlertDialog(
        title: const Text(
          'تحميل',
          style: TextStyle(fontSize: 16, fontWeight: FontWeight.w900),
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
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
                  icon: const Icon(
                    Icons.cancel_rounded,
                    size: 17,
                    color: C.dim,
                  ),
                ),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(10),
                  borderSide: const BorderSide(color: C.line),
                ),
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(x),
            child: const Text('إلغاء', style: TextStyle(color: C.dim)),
          ),
          TextButton(
            onPressed: () => Navigator.pop(x, c.text.trim()),
            child: const Text(
              'تحميل',
              style: TextStyle(color: C.blue, fontWeight: FontWeight.w900),
            ),
          ),
        ],
      ),
    );
    c.dispose();
    if (name == null) return;
    if (ctx.mounted) Navigator.pop(ctx);
    await store.start(o, cap, name, audio: audio);
  }

  @override
  Widget build(BuildContext context) {
    final StreamOpt? audio = cap.bestAudio;
    final StreamOpt? mAudio = cap.mp4Audio;
    final StreamOpt? small = cap.smallAudio;
    final List<StreamOpt> vids = cap.videos;
    final StreamOpt? fast = cap.ready.isNotEmpty
        ? cap.ready.first
        : (cap.serverBacked && vids.isNotEmpty ? vids.first : null);
    final int total =
        cap.ready.length +
        vids.length +
        cap.webmVideos.length +
        cap.audios.length;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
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
          style: const TextStyle(color: C.dim, fontSize: 11),
        ),
        const SizedBox(height: 14),
        const Text(
          'تحميل',
          textAlign: TextAlign.center,
          style: TextStyle(fontSize: 15, fontWeight: FontWeight.w900),
        ),
        const SizedBox(height: 10),
        if (fast != null)
          row(
            Icons.videocam_rounded,
            'فيديو سريع (${fast.label})${fast.isVideo && cap.serverBacked ? ' + صوت' : ''}',
            () => nameThen(
              context,
              fast,
              audio: fast.isVideo && cap.serverBacked ? audio : null,
            ),
          ),
        if (fast == null && vids.isNotEmpty && mAudio != null)
          row(
            Icons.videocam_rounded,
            'فيديو سريع (${vids.last.label} + صوت)',
            () => nameThen(context, vids.last, audio: mAudio),
          ),
        if (audio != null)
          row(
            Icons.graphic_eq_rounded,
            'تحميل صوت فقط',
            () => nameThen(context, audio),
          ),
        if (small != null)
          row(
            Icons.compress_rounded,
            'صوت (حجم صغير)',
            () => nameThen(context, small),
          ),
        row(Icons.play_circle_outline_rounded, 'التشغيل في الخلفية', () {
          final StreamOpt? s = audio ?? fast;
          if (s == null) {
            snack(
              'لا يوجد مسار قابل للتشغيل — شغّل الفيديو أولًا',
              ic: Icons.info_rounded,
              col: C.amber,
            );
            return;
          }
          Navigator.pop(context);
          unawaited(
            jb.playQueue(<Track>[
              Track(
                title: cap.title,
                quality: 'بث مباشر',
                url: s.url,
                referer: cap.page,
                thumb: cap.thumb.isEmpty ? null : cap.thumb,
                audio: s.isAudio,
                durSec: cap.duration?.inSeconds ?? 0,
              ),
            ], 0),
          );
          snack(
            'يعمل الآن في الشريط السفلي — يستمر أثناء التنقل',
            ic: Icons.headphones_rounded,
            col: C.cyan,
          );
        }),
        row(Icons.more_horiz_rounded, 'المزيد من الجودات ($total)', () {
          Navigator.pop(context);
          sheet(context, (_) => QualitiesSheet(cap));
        }),
        const SizedBox(height: 6),
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text(
            'إلغاء',
            style: TextStyle(
              color: C.blue,
              fontWeight: FontWeight.w900,
              fontSize: 14,
            ),
          ),
        ),
      ],
    );
  }

  Widget row(IconData i, String t, VoidCallback onTap) => Padding(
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
            children: [
              Expanded(
                child: Text(
                  t,
                  style: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w800,
                  ),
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

/// كل الجودات المتاحة: جاهزة + فيديو/صوت للدمج + WEBM + صوت فقط
class QualitiesSheet extends StatelessWidget {
  final Capture cap;
  const QualitiesSheet(this.cap, {super.key});

  Future<void> go(BuildContext context, StreamOpt o, {StreamOpt? audio}) async {
    Navigator.pop(context);
    await store.start(o, cap, cap.title, audio: audio);
  }

  @override
  Widget build(BuildContext context) {
    final StreamOpt? a = cap.serverBacked ? cap.bestAudio : cap.mp4Audio;
    final List<StreamOpt> ready = cap.ready.reversed.toList();
    final List<StreamOpt> vids = cap.videos;
    final List<StreamOpt> webm = cap.webmVideos;
    final List<StreamOpt> auds = cap.audios;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          cap.title,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w900),
        ),
        const SizedBox(height: 4),
        Text(
          '${ready.length + vids.length + webm.length + auds.length} خيار متاح',
          style: const TextStyle(color: C.dim, fontSize: 11),
        ),
        const SizedBox(height: 12),
        if (vids.isNotEmpty && a != null)
          gBtn(
            'أعلى جودة متاحة (${vids.first.label} + صوت)',
            Icons.high_quality_rounded,
            () => go(context, vids.first, audio: a),
          ),
        if (ready.isNotEmpty) sec('فيديو جاهز (صورة+صوت) • ${ready.length}'),
        for (final StreamOpt o in ready)
          tile(
            Icons.videocam_rounded,
            C.ocean,
            o.label,
            '${fSize(o.bytes)} • ${o.mime.contains('webm') ? 'WEBM' : 'MP4'}',
            () => go(context, o),
          ),
        if (vids.isNotEmpty) sec('فيديو + صوت (دمج تلقائي) • ${vids.length}'),
        if (vids.isNotEmpty && a == null)
          const Padding(
            padding: EdgeInsets.only(bottom: 8),
            child: Text(
              'لا يوجد مسار صوت M4A — شغّل الفيديو حتى يبدأ الصوت ثم أعد المحاولة.',
              style: TextStyle(color: C.amber, fontSize: 11.5),
            ),
          ),
        for (final StreamOpt o in vids)
          tile(
            Icons.merge_type_rounded,
            C.ocean,
            '${o.label} + صوت',
            '${fSize(o.bytes)}${a != null ? ' + ${fSize(a.bytes)}' : ''}',
            () {
              if (a == null) {
                snack(
                  'لا يوجد مسار صوت',
                  ic: Icons.warning_amber_rounded,
                  col: C.amber,
                );
                return;
              }
              go(context, o, audio: a);
            },
          ),
        if (webm.isNotEmpty) sec('فيديو فقط WEBM (بدون صوت) • ${webm.length}'),
        for (final StreamOpt o in webm)
          tile(
            Icons.videocam_off_rounded,
            [C.amber, C.amber],
            '${o.label} • بدون صوت',
            fSize(o.bytes),
            () => go(context, o),
          ),
        if (auds.isNotEmpty) sec('صوت فقط • ${auds.length}'),
        for (final StreamOpt o in auds)
          tile(
            Icons.graphic_eq_rounded,
            [C.violet, C.blue],
            o.label,
            fSize(o.bytes),
            () => go(context, o),
          ),
        if (ready.isEmpty && vids.isEmpty && webm.isEmpty && auds.isEmpty)
          const Padding(
            padding: EdgeInsets.all(12),
            child: Text(
              'لم تُلتقط جودات بعد — شغّل الفيديو ثم أعد فتح القائمة.',
              style: TextStyle(color: C.amber, fontSize: 12),
            ),
          ),
      ],
    );
  }

  Widget tile(
    IconData i,
    List<Color> cs,
    String t,
    String s,
    VoidCallback onTap,
  ) => Padding(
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
            children: [
              Icon(i, color: cs.first, size: 21),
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
                      s,
                      style: const TextStyle(color: C.dim, fontSize: 10.5),
                    ),
                  ],
                ),
              ),
              cBtn(Icons.download_rounded, cs, 30, onTap),
            ],
          ),
        ),
      ),
    ),
  );
}

// ══════════════════ المصادر ══════════════════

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

  void open(String url) =>
      Navigator.of(context)
          .push(MaterialPageRoute(builder: (_) => BrowserHost(url)));

  void go() {
    final String t = q.text.trim();
    if (t.isEmpty) {
      snack('اكتب كلمة أو الصق رابطًا', ic: Icons.search_rounded, col: C.amber);
      return;
    }
    if (RegExp(r'^https?://').hasMatch(t)) {
      if (RegExp(
        r'\.(mp4|m4a|webm|mov|m4v)(\?|$)',
        caseSensitive: false,
      ).hasMatch(t)) {
        unawaited(
          store.direct(t, 'وسائط ${DateTime.now().millisecondsSinceEpoch}'),
        );
        return;
      }
      open(t);
    } else {
      open('https://www.google.com/search?q=${Uri.encodeComponent(t)}');
    }
  }

  Future<void> pasteGo() async {
    final ClipboardData? d = await Clipboard.getData('text/plain');
    final String t = d?.text?.trim() ?? '';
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

  @override
  Widget build(BuildContext context) => SafeArea(
    bottom: false,
    child: ListView(
      padding: const EdgeInsets.fromLTRB(14, 6, 14, 200),
      children: [
        Row(
          children: [
            GestureDetector(
              onTap: () {
                unawaited(
                  Clipboard.setData(
                    const ClipboardData(
                      text: 'طرب — حمّل الصوت والفيديو من كل المصادر.',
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
                children: [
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
            const WaveLogo(size: 40),
            const Spacer(),
            GestureDetector(
              onTap: () => sheet(context, (_) => const HelpSheet()),
              child: const Row(
                children: [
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
              onPageChanged: (i) => setState(() => page = i),
              itemBuilder: (_, i) => promo(i),
            ),
          ),
        ),
        const SizedBox(height: 8),
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            for (int i = 0; i < kPromos.length; i++)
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
          ],
        ),
        const SizedBox(height: 14),
        Row(
          children: [
            GestureDetector(
              onTap: pasteGo,
              child: Container(
                width: 42,
                height: 42,
                decoration: dec(color: C.card, r: 12),
                child: const Icon(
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
                  decoration: const InputDecoration(
                    hintText: 'ابحث في جوجل أو أدخل رابطًا',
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
          children: [
            Expanded(
              child: bigBtn('يوتيوب', Icons.play_arrow_rounded, [
                const Color(0xFFFF0033),
                const Color(0xFFB3001B),
              ], () => open('https://m.youtube.com')),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: bigBtn('ترندات', Icons.local_fire_department_rounded, [
                const Color(0xFFFF7A18),
                const Color(0xFFE23A4E),
              ], () => open('https://m.youtube.com/feed/trending')),
            ),
          ],
        ),
        const SizedBox(height: 14),
        Container(
          decoration: dec(color: C.surface, r: 14),
          child: Column(
            children: [
              for (int i = 0; i < kSources.length; i++) ...[
                sourceRow(kSources[i]),
                if (i != kSources.length - 1)
                  const Divider(height: 1, color: C.line),
              ],
            ],
          ),
        ),
        const SizedBox(height: 14),
        ListenableBuilder(
          listenable: store,
          builder: (_, __) {
            final List<Task> a = store.active;
            if (a.isEmpty) return const SizedBox.shrink();
            return Container(
              padding: const EdgeInsets.all(12),
              decoration: dec(color: C.card, r: 14, bc: op(C.cyan, .35)),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      const Icon(
                        Icons.downloading_rounded,
                        color: C.cyan,
                        size: 19,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          'قيد التنزيل (${a.length})',
                          style: const TextStyle(
                            fontWeight: FontWeight.w900,
                            fontSize: 13,
                          ),
                        ),
                      ),
                      if (store.speedSum > 0)
                        chip(fSpeed(store.speedSum), C.green),
                    ],
                  ),
                  const SizedBox(height: 10),
                  for (final Task t in a.take(3))
                    Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            t.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          const SizedBox(height: 5),
                          bar(t.frac),
                          const SizedBox(height: 4),
                          Text(
                            '${t.merging ? 'دمج…' : '${t.pct}%'} • ${fSize(t.got)}',
                            style: const TextStyle(
                              color: C.dim,
                              fontSize: 10.5,
                            ),
                          ),
                        ],
                      ),
                    ),
                ],
              ),
            );
          },
        ),
      ],
    ),
  );

  Widget promo(int i) {
    final List<String> p = kPromos[i];
    final List<List<Color>> pal = [
      [
        const Color(0xFF7C3AED),
        const Color(0xFFDB2777),
        const Color(0xFFF59E0B),
      ],
      [const Color(0xFF0E9FB4), const Color(0xFF2E7BFF)],
      [const Color(0xFF16A34A), const Color(0xFF0E9FB4)],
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
        children: [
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
              children: [
                Row(
                  children: [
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
                  onTap: () => open('https://m.youtube.com'),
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

  Widget bigBtn(String t, IconData i, List<Color> cs, VoidCallback onTap) =>
      GestureDetector(
        onTap: onTap,
        behavior: HitTestBehavior.opaque,
        child: Container(
          height: 52,
          decoration: dec(color: C.card, r: 13),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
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
      );

  Widget sourceRow(Source s) => InkWell(
    onTap: () => open(s.url),
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
      child: Row(
        children: [
          const Icon(Icons.chevron_left_rounded, color: C.cyan, size: 20),
          const Spacer(),
          Text(
            s.name,
            style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w800),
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

class HelpSheet extends StatelessWidget {
  const HelpSheet({super.key});
  @override
  Widget build(BuildContext context) => Column(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      const Row(
        children: [
          Icon(Icons.help_outline_rounded, color: C.cyan, size: 22),
          SizedBox(width: 8),
          Text(
            'كيف تستخدم طرب',
            style: TextStyle(fontSize: 16, fontWeight: FontWeight.w900),
          ),
        ],
      ),
      const SizedBox(height: 14),
      step(
        '١',
        'افتح المصدر',
        'اضغط يوتيوب أو أي منصة، أو الصق رابطًا في شريط البحث.',
      ),
      step(
        '٢',
        'شغّل الفيديو',
        'شغّله داخل الصفحة ثانية واحدة — يبدأ الالتقاط تلقائيًا.',
      ),
      step(
        '٣',
        'اختر الصيغة',
        'فيديو سريع، صوت فقط، أو «المزيد من الجودات» لكل الجودات المتاحة.',
      ),
      step(
        '٤',
        'سمِّ الملف',
        'أدخل الاسم واضغط تحميل — تظهر النسبة أعلى المتصفح.',
      ),
      step(
        '٥',
        'الملفات والمشغّل',
        'اضغط أي ملف ليعمل في المشغّل، ويستمر بالشريط السفلي أثناء تنقلك.',
      ),
      const SizedBox(height: 6),
      Container(
        padding: const EdgeInsets.all(12),
        decoration: dec(color: op(C.amber, .1), r: 12, bc: op(C.amber, .4)),
        child: const Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(Icons.tips_and_updates_rounded, color: C.amber, size: 20),
            SizedBox(width: 10),
            Expanded(
              child: Text(
                'إن ظهر 403: أعد تشغيل الفيديو واضغط زر التحميل فورًا — روابط البث تنتهي بسرعة.',
                style: TextStyle(color: C.text, fontSize: 11.5, height: 1.8),
              ),
            ),
          ],
        ),
      ),
      const SizedBox(height: 12),
      gBtn('فهمت', Icons.check_rounded, () => Navigator.pop(context)),
    ],
  );

  Widget step(String n, String t, String s) => Padding(
    padding: const EdgeInsets.only(bottom: 12),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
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
            children: [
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
                style: const TextStyle(
                  color: C.dim,
                  fontSize: 11.5,
                  height: 1.7,
                ),
              ),
            ],
          ),
        ),
      ],
    ),
  );
}

// ══════════════════ الملفات ══════════════════

class FilesPage extends StatefulWidget {
  const FilesPage({super.key});
  @override
  State<FilesPage> createState() => _FilesPageState();
}

class _FilesPageState extends State<FilesPage> {
  String q = '';
  int sort = 0;
  String folderView = '';

  List<Task> view() {
    final List<Task> l = store.files
        .where(
          (t) =>
              t.folder == folderView &&
              (q.isEmpty || t.title.toLowerCase().contains(q.toLowerCase())),
        )
        .toList();
    switch (sort) {
      case 1:
        l.sort((a, b) => a.title.compareTo(b.title));
        break;
      case 2:
        l.sort((a, b) => b.total.compareTo(a.total));
        break;
      default:
        l.sort(
          (a, b) =>
              (b.finished ?? b.created).compareTo(a.finished ?? a.created),
        );
    }
    return l;
  }

  Future<void> newFolder() async {
    final TextEditingController c = TextEditingController();
    final String? n = await showDialog<String>(
      context: context,
      builder: (x) => AlertDialog(
        title: const Text(
          'إنشاء مجلد',
          style: TextStyle(fontSize: 16, fontWeight: FontWeight.w900),
        ),
        content: TextField(
          controller: c,
          autofocus: true,
          decoration: const InputDecoration(hintText: 'اسم المجلد'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(x),
            child: const Text('إلغاء', style: TextStyle(color: C.dim)),
          ),
          TextButton(
            onPressed: () => Navigator.pop(x, c.text.trim()),
            child: const Text(
              'إنشاء',
              style: TextStyle(color: C.cyan, fontWeight: FontWeight.w900),
            ),
          ),
        ],
      ),
    );
    c.dispose();
    if (n != null && n.isNotEmpty) {
      store.addFolder(n);
      snack('أُنشئ المجلد', ic: Icons.create_new_folder_rounded, col: C.green);
    }
  }

  Future<void> renameFlow(Task t) async {
    final TextEditingController c = TextEditingController(text: t.title);
    final String? n = await showDialog<String>(
      context: context,
      builder: (x) => AlertDialog(
        title: const Text(
          'إعادة تسمية',
          style: TextStyle(fontSize: 16, fontWeight: FontWeight.w900),
        ),
        content: TextField(controller: c, autofocus: true),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(x),
            child: const Text('إلغاء', style: TextStyle(color: C.dim)),
          ),
          TextButton(
            onPressed: () => Navigator.pop(x, c.text.trim()),
            child: const Text(
              'حفظ',
              style: TextStyle(color: C.green, fontWeight: FontWeight.w900),
            ),
          ),
        ],
      ),
    );
    c.dispose();
    if (n != null && n.isNotEmpty) {
      final bool ok = await store.rename(t, n);
      snack(
        ok ? 'تمت إعادة التسمية' : 'تعذرت',
        ic: ok ? Icons.check_circle_rounded : Icons.error_rounded,
        col: ok ? C.green : C.red,
      );
    }
  }

  void fileMenu(Task t) => sheet(
    context,
    (c) => Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          t.title,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 14),
        ),
        const SizedBox(height: 4),
        Text(
          '${fSize(t.total)} • ${t.quality} • ${t.ext.toUpperCase()}',
          style: const TextStyle(color: C.dim, fontSize: 11),
        ),
        const SizedBox(height: 12),
        act(Icons.play_arrow_rounded, C.green, 'تشغيل', () {
          Navigator.pop(c);
          openPlayer(t, queue: view());
        }),
        act(Icons.playlist_add_rounded, C.cyan, 'إضافة إلى قائمة', () {
          Navigator.pop(c);
          pickList(t);
        }),
        act(Icons.drive_file_move_rounded, C.blue, 'نقل إلى مجلد', () {
          Navigator.pop(c);
          pickFolder(t);
        }),
        act(
          Icons.drive_file_rename_outline_rounded,
          C.amber,
          'إعادة تسمية',
          () {
            Navigator.pop(c);
            unawaited(renameFlow(t));
          },
        ),
        act(Icons.open_in_new_rounded, C.violet, 'فتح بمشغل خارجي', () {
          Navigator.pop(c);
          unawaited(openExt(t.path));
        }),
        act(Icons.copy_rounded, C.dim, 'نسخ المسار', () {
          Navigator.pop(c);
          unawaited(Clipboard.setData(ClipboardData(text: t.path)));
          snack('نُسخ المسار', ic: Icons.copy_rounded, col: C.cyan);
        }),
        act(Icons.delete_outline_rounded, C.red, 'حذف', () {
          Navigator.pop(c);
          store.toTrash(t);
        }),
      ],
    ),
  );

  void pickFolder(Task t) => sheet(
    context,
    (c) => Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text(
          'نقل إلى مجلد',
          style: TextStyle(fontSize: 15, fontWeight: FontWeight.w900),
        ),
        const SizedBox(height: 10),
        act(Icons.folder_off_rounded, C.dim, 'بدون مجلد', () {
          Navigator.pop(c);
          store.move(t, '');
        }),
        for (final String f in store.folders)
          act(Icons.folder_rounded, C.amber, f, () {
            Navigator.pop(c);
            store.move(t, f);
            snack('نُقل إلى $f', ic: Icons.folder_rounded, col: C.green);
          }),
        if (store.folders.isEmpty)
          const Padding(
            padding: EdgeInsets.all(8),
            child: Text(
              'لا مجلدات بعد — أنشئ واحدًا من «إنشاء مجلد».',
              style: TextStyle(color: C.dim, fontSize: 12),
            ),
          ),
      ],
    ),
  );

  void pickList(Task t) => sheet(
    context,
    (c) => Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text(
          'إضافة إلى قائمة',
          style: TextStyle(fontSize: 15, fontWeight: FontWeight.w900),
        ),
        const SizedBox(height: 10),
        for (final Playlist p in store.lists)
          act(Icons.queue_music_rounded, C.cyan, p.name, () {
            Navigator.pop(c);
            store.addToList(p, t);
          }),
        act(Icons.add_rounded, C.green, 'قائمة جديدة', () async {
          Navigator.pop(c);
          final TextEditingController n = TextEditingController();
          final String? name = await showDialog<String>(
            context: context,
            builder: (x) => AlertDialog(
              title: const Text(
                'قائمة جديدة',
                style: TextStyle(fontSize: 16, fontWeight: FontWeight.w900),
              ),
              content: TextField(
                controller: n,
                autofocus: true,
                decoration: const InputDecoration(hintText: 'اسم القائمة'),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(x),
                  child: const Text('إلغاء', style: TextStyle(color: C.dim)),
                ),
                TextButton(
                  onPressed: () => Navigator.pop(x, n.text.trim()),
                  child: const Text(
                    'إنشاء',
                    style: TextStyle(
                      color: C.cyan,
                      fontWeight: FontWeight.w900,
                    ),
                  ),
                ),
              ],
            ),
          );
          n.dispose();
          if (name != null && name.isNotEmpty) {
            final Playlist p = store.newList(name);
            store.addToList(p, t);
          }
        }),
      ],
    ),
  );

  Widget act(IconData i, Color c, String l, VoidCallback onTap) => Padding(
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
            children: [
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

  @override
  Widget build(BuildContext context) => SafeArea(
    bottom: false,
    child: ListenableBuilder(
      listenable: store,
      builder: (_, __) {
        final List<Task> a = store.active;
        final List<Task> items = view();
        final List<Task> tr = store.trash;
        return Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 12, 14, 6),
              child: Row(
                children: [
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
                    folderView.isEmpty ? 'الملفات' : folderView,
                    style: const TextStyle(
                      fontSize: 17,
                      fontWeight: FontWeight.w900,
                    ),
                  ),
                  const Spacer(),
                  if (folderView.isNotEmpty)
                    GestureDetector(
                      onTap: () => setState(() => folderView = ''),
                      child: const Icon(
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
                  onChanged: (v) => setState(() => q = v),
                  style: const TextStyle(fontSize: 13),
                  decoration: const InputDecoration(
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
                children: [
                  tool(
                    Icons.create_new_folder_outlined,
                    'إنشاء مجلد',
                    newFolder,
                  ),
                  const SizedBox(width: 10),
                  PopupMenuButton<int>(
                    initialValue: sort,
                    color: C.card,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                    onSelected: (v) => setState(() => sort = v),
                    itemBuilder: (_) => const [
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
                    child: toolWidget(Icons.sort_rounded, 'ترتيب'),
                  ),
                  const Spacer(),
                  if (items.isNotEmpty && !store.selectMode)
                    GestureDetector(
                      onTap: () => openPlayer(items.first, queue: items),
                      child: chip('▶ تشغيل الكل', C.green),
                    ),
                  if (store.selectMode) ...[
                    GestureDetector(
                      onTap: store.selectAll,
                      child: chip('الكل', C.cyan),
                    ),
                    const SizedBox(width: 6),
                    GestureDetector(
                      onTap: store.selected.isEmpty ? null : store.bulkTrash,
                      child: chip('حذف (${store.selected.length})', C.red),
                    ),
                  ],
                ],
              ),
            ),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(14, 4, 14, 200),
                children: [
                  if (a.isNotEmpty) ...[
                    sec('قيد التنزيل'),
                    for (final Task t in a) activeRow(t),
                  ],
                  if (folderView.isEmpty) ...[
                    sec('المجلدات'),
                    for (final String f in store.folders)
                      folderRow(
                        f,
                        store.files.where((t) => t.folder == f).length,
                        () => setState(() => folderView = f),
                      ),
                    folderRow(
                      'الملفات المحذوفة',
                      tr.length,
                      () => sheet(context, (_) => TrashSheet(trash: tr)),
                      icon: Icons.delete_outline_rounded,
                      color: C.red,
                    ),
                    folderRow(
                      'التخزين السحابي',
                      0,
                      () => snack(
                        'غير مرتبط بحساب — قريبًا',
                        ic: Icons.cloud_off_rounded,
                        col: C.amber,
                      ),
                      icon: Icons.cloud_outlined,
                      color: C.blue,
                      sub: 'لا توجد ملفات',
                    ),
                  ],
                  sec('الملفات (${items.length})'),
                  if (items.isEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: 30),
                      child: empty(
                        Icons.music_video_rounded,
                        'لا ملفات هنا',
                        'حمّل من تبويب المصادر وستظهر هنا.',
                        act: 'المصادر',
                        onAct: () => tabIdx.value = 0,
                      ),
                    )
                  else
                    for (final Task t in items) fileRow(t, items),
                ],
              ),
            ),
          ],
        );
      },
    ),
  );

  Widget tool(IconData i, String t, VoidCallback onTap) =>
      GestureDetector(onTap: onTap, child: toolWidget(i, t));

  Widget toolWidget(IconData i, String t) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
    decoration: dec(color: C.card, r: 11),
    child: Row(
      children: [
        Icon(i, color: C.cyan, size: 17),
        const SizedBox(width: 6),
        Text(
          t,
          style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w800),
        ),
      ],
    ),
  );

  Widget folderRow(
    String name,
    int count,
    VoidCallback onTap, {
    IconData icon = Icons.folder_rounded,
    Color color = C.blue,
    String? sub,
  }) => InkWell(
    onTap: onTap,
    child: Padding(
      padding: const EdgeInsets.symmetric(vertical: 11, horizontal: 4),
      child: Row(
        children: [
          const Icon(Icons.more_horiz_rounded, color: C.dim, size: 18),
          const Spacer(),
          Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Text(
                name,
                style: const TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w800,
                ),
              ),
              Text(
                sub ?? '$count ملف',
                style: const TextStyle(color: C.dim, fontSize: 10.5),
              ),
            ],
          ),
          const SizedBox(width: 10),
          Icon(icon, color: color, size: 24),
        ],
      ),
    ),
  );

  Widget activeRow(Task t) => Container(
    margin: const EdgeInsets.only(bottom: 10),
    padding: const EdgeInsets.all(11),
    decoration: dec(color: C.card, r: 14, bc: op(C.cyan, .3)),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            thumbOf(t, w: 42, h: 42, r: 21),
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
                      fontSize: 12.5,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Wrap(
                    spacing: 5,
                    children: [
                      chip(t.quality, C.violet),
                      chip(
                        t.merging
                            ? 'دمج'
                            : (t.running
                                  ? (t.merge ? t.stage : 'جارٍ')
                                  : (t.state == TS.fail ? 'فشل' : 'متوقف')),
                        t.state == TS.fail ? C.red : C.cyan,
                      ),
                    ],
                  ),
                ],
              ),
            ),
            if (t.state == TS.fail)
              GestureDetector(
                onTap: () => store.resume(t),
                child: const Icon(
                  Icons.refresh_rounded,
                  color: C.cyan,
                  size: 20,
                ),
              )
            else if (!t.merging)
              GestureDetector(
                onTap: () => t.running ? store.pause(t) : store.resume(t),
                child: Icon(
                  t.running
                      ? Icons.pause_circle_filled_rounded
                      : Icons.play_circle_fill_rounded,
                  color: C.amber,
                  size: 26,
                ),
              ),
            const SizedBox(width: 4),
            GestureDetector(
              onTap: () => store.cancel(t),
              child: const Icon(Icons.close_rounded, color: C.red, size: 20),
            ),
          ],
        ),
        const SizedBox(height: 9),
        bar(t.frac),
        const SizedBox(height: 5),
        Row(
          children: [
            Expanded(
              child: Text(
                t.merging
                    ? 'دمج الصورة والصوت…'
                    : '${t.pct}% • ${fSize(t.got)}${t.total > 0 ? ' / ${fSize(t.total)}' : ''}',
                style: const TextStyle(color: C.dim, fontSize: 10.5),
              ),
            ),
            if (t.running && !t.merging)
              Text(
                fSpeed(t.speed),
                style: const TextStyle(
                  color: C.green,
                  fontSize: 10.5,
                  fontWeight: FontWeight.w800,
                ),
              ),
            if (t.state == TS.fail && t.error != null)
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
      ],
    ),
  );

  Widget fileRow(Task t, List<Task> queue) {
    final bool sel = store.selected.contains(t.id);
    return ListenableBuilder(
      listenable: jb,
      builder: (_, __) {
        final bool now = jb.isCurrent(t.path);
        return InkWell(
          onTap: () => store.selectMode
              ? store.toggleSelect(t.id)
              : openPlayer(t, queue: queue),
          onLongPress: () => fileMenu(t),
          child: Container(
            padding: const EdgeInsets.symmetric(vertical: 9, horizontal: 4),
            decoration: BoxDecoration(
              border: const Border(bottom: BorderSide(color: C.line)),
              color: sel ? op(C.cyan, .08) : (now ? op(C.cyan, .05) : null),
            ),
            child: Row(
              children: [
                if (store.selectMode)
                  Padding(
                    padding: const EdgeInsets.only(left: 6),
                    child: Icon(
                      sel ? Icons.check_circle_rounded : Icons.circle_outlined,
                      color: sel ? C.cyan : C.dim,
                      size: 19,
                    ),
                  )
                else
                  GestureDetector(
                    onTap: () => fileMenu(t),
                    child: const Icon(
                      Icons.more_horiz_rounded,
                      color: C.dim,
                      size: 18,
                    ),
                  ),
                const Spacer(),
                Flexible(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      Text(
                        t.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        textAlign: TextAlign.right,
                        style: TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w800,
                          color: now ? C.cyan : C.text,
                        ),
                      ),
                      const SizedBox(height: 3),
                      Text(
                        '${fDate(t.finished ?? t.created)}   ${t.durSec > 0 ? fDur(Duration(seconds: t.durSec)) : t.quality}   ${fSize(t.total)}',
                        style: const TextStyle(color: C.dim, fontSize: 10),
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
      },
    );
  }
}

class TrashSheet extends StatelessWidget {
  final List<Task> trash;
  const TrashSheet({super.key, required this.trash});
  @override
  Widget build(BuildContext context) => Column(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      const Text(
        'الملفات المحذوفة',
        style: TextStyle(fontSize: 15, fontWeight: FontWeight.w900),
      ),
      const SizedBox(height: 10),
      if (trash.isEmpty)
        const Padding(
          padding: EdgeInsets.all(10),
          child: Text(
            'لا ملفات محذوفة.',
            style: TextStyle(color: C.dim, fontSize: 12),
          ),
        ),
      for (final Task t in trash)
        Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: Row(
            children: [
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
    ],
  );
}

// ══════════════════ القوائم ══════════════════

class ListsPage extends StatefulWidget {
  const ListsPage({super.key});
  @override
  State<ListsPage> createState() => _ListsPageState();
}

class _ListsPageState extends State<ListsPage> {
  Future<void> create() async {
    final TextEditingController c = TextEditingController();
    final String? n = await showDialog<String>(
      context: context,
      builder: (x) => AlertDialog(
        title: const Text(
          'قائمة جديدة',
          style: TextStyle(fontSize: 16, fontWeight: FontWeight.w900),
        ),
        content: TextField(
          controller: c,
          autofocus: true,
          decoration: const InputDecoration(hintText: 'اسم القائمة'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(x),
            child: const Text('إلغاء', style: TextStyle(color: C.dim)),
          ),
          TextButton(
            onPressed: () => Navigator.pop(x, c.text.trim()),
            child: const Text(
              'إنشاء',
              style: TextStyle(color: C.cyan, fontWeight: FontWeight.w900),
            ),
          ),
        ],
      ),
    );
    c.dispose();
    if (n != null && n.isNotEmpty) {
      store.newList(n);
      snack('أُنشئت القائمة', ic: Icons.queue_music_rounded, col: C.green);
    }
  }

  @override
  Widget build(BuildContext context) => SafeArea(
    bottom: false,
    child: ListenableBuilder(
      listenable: store,
      builder: (_, __) => Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 12, 14, 8),
            child: Row(
              children: [
                GestureDetector(
                  onTap: create,
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 8,
                    ),
                    decoration: dec(
                      color: op(C.cyan, .14),
                      r: 20,
                      bc: op(C.cyan, .45),
                    ),
                    child: const Row(
                      children: [
                        Icon(Icons.add_rounded, color: C.cyan, size: 18),
                        SizedBox(width: 5),
                        Text(
                          'قائمة',
                          style: TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w900,
                            color: C.cyan,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                const Spacer(),
                const Text(
                  'القوائم',
                  style: TextStyle(fontSize: 17, fontWeight: FontWeight.w900),
                ),
                const Spacer(),
                const SizedBox(width: 60),
              ],
            ),
          ),
          Expanded(
            child: store.lists.isEmpty
                ? empty(
                    Icons.queue_music_rounded,
                    'لا قوائم بعد',
                    'أنشئ قائمة وأضف ملفاتك لتشغيلها دفعة واحدة.',
                    act: 'إنشاء قائمة',
                    onAct: create,
                  )
                : ListView(
                    padding: const EdgeInsets.fromLTRB(14, 4, 14, 200),
                    children: [
                      for (final Playlist p in store.lists) listCard(p),
                    ],
                  ),
          ),
        ],
      ),
    ),
  );

  Widget listCard(Playlist p) {
    final List<Task> items = store.listOf(p);
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.all(12),
      decoration: dec(color: C.card, r: 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 42,
                height: 42,
                decoration: BoxDecoration(
                  gradient: grad(C.wave),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: const Icon(
                  Icons.queue_music_rounded,
                  color: Colors.black,
                  size: 22,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      p.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w900,
                      ),
                    ),
                    Text(
                      '${items.length} ملف',
                      style: const TextStyle(color: C.dim, fontSize: 10.5),
                    ),
                  ],
                ),
              ),
              if (items.isNotEmpty)
                cBtn(
                  Icons.play_arrow_rounded,
                  C.ocean,
                  32,
                  () => openPlayer(items.first, queue: items),
                ),
              const SizedBox(width: 6),
              GestureDetector(
                onTap: () => store.deleteList(p),
                child: const Icon(
                  Icons.delete_outline_rounded,
                  color: C.red,
                  size: 19,
                ),
              ),
            ],
          ),
          if (items.isNotEmpty) ...[
            const SizedBox(height: 10),
            for (final Task t in items.take(6))
              Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: Row(
                  children: [
                    GestureDetector(
                      onTap: () => store.removeFromList(p, t),
                      child: const Icon(
                        Icons.remove_circle_outline_rounded,
                        color: C.dim,
                        size: 17,
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: GestureDetector(
                        onTap: () => openPlayer(t, queue: items),
                        child: Text(
                          t.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 12),
                        ),
                      ),
                    ),
                    Text(
                      t.durSec > 0
                          ? fDur(Duration(seconds: t.durSec))
                          : fSize(t.total),
                      style: const TextStyle(color: C.dim, fontSize: 10),
                    ),
                  ],
                ),
              ),
            if (items.length > 6)
              Text(
                '+${items.length - 6} أخرى',
                style: const TextStyle(color: C.dim, fontSize: 10.5),
              ),
          ],
        ],
      ),
    );
  }
}

// ══════════════════ المزيد ══════════════════

class MorePage extends StatelessWidget {
  const MorePage({super.key});
  @override
  Widget build(BuildContext context) => SafeArea(
    bottom: false,
    child: ListenableBuilder(
      listenable: store,
      builder: (_, __) {
        final int files = store.files.length;
        final int size = store.files.fold<int>(
          0,
          (s, t) => s + math.max(0, t.total),
        );
        return ListView(
          padding: const EdgeInsets.fromLTRB(14, 10, 14, 200),
          children: [
            const Center(child: WaveLogo(size: 62)),
            const SizedBox(height: 6),
            const Center(
              child: Text(
                'طرب',
                style: TextStyle(fontSize: 22, fontWeight: FontWeight.w900),
              ),
            ),
            const Center(
              child: Text(
                'الإصدار 14 — مشغّل · كل الجودات · دمج محسّن',
                style: TextStyle(color: C.dim, fontSize: 11),
              ),
            ),
            const SizedBox(height: 16),
            Row(
              children: [
                stat('الملفات', '$files', C.cyan),
                const SizedBox(width: 10),
                stat('الحجم', fSize(size), C.green),
                const SizedBox(width: 10),
                stat('القوائم', '${store.lists.length}', C.violet),
              ],
            ),
            sec('التنزيل'),
            Container(
              padding: const EdgeInsets.all(12),
              decoration: dec(color: C.card, r: 14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'تنزيلات متزامنة',
                    style: TextStyle(fontSize: 13, fontWeight: FontWeight.w800),
                  ),
                  const SizedBox(height: 10),
                  SegmentedButton<int>(
                    segments: const [
                      ButtonSegment<int>(value: 1, label: Text('1')),
                      ButtonSegment<int>(value: 2, label: Text('2')),
                      ButtonSegment<int>(value: 3, label: Text('3')),
                    ],
                    selected: {store.concurrent},
                    onSelectionChanged: (s) => store.setConcurrent(s.first),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 10),
            row(Icons.folder_rounded, C.amber, 'مجلد الحفظ', store.dir, () {
              unawaited(Clipboard.setData(ClipboardData(text: store.dir)));
              snack('نُسخ المسار', ic: Icons.copy_rounded, col: C.cyan);
            }),
            row(
              Icons.help_outline_rounded,
              C.cyan,
              'المساعدة',
              'كيف تحمّل من كل مصدر',
              () => sheet(context, (_) => const HelpSheet()),
            ),
            row(
              Icons.ios_share_rounded,
              C.blue,
              'مشاركة التطبيق',
              'أرسل طرب لأصدقائك',
              () {
                unawaited(
                  Clipboard.setData(
                    const ClipboardData(
                      text: 'طرب — حمّل الصوت والفيديو من كل المصادر، ورتّبها في قوائم.',
                    ),
                  ),
                );
                snack(
                  'نُسخ نص المشاركة',
                  ic: Icons.ios_share_rounded,
                  col: C.cyan,
                );
              },
            ),
            row(
              Icons.bug_report_rounded,
              C.violet,
              'سجل التشخيص',
              '${store.logs.length} سجل',
              () => sheet(context, (_) => const LogSheet()),
            ),
            row(
              Icons.delete_sweep_rounded,
              C.red,
              'مسح كل الملفات',
              'حذف نهائي من الجهاز',
              () async {
                final bool? ok = await showDialog<bool>(
                  context: context,
                  builder: (x) => AlertDialog(
                    title: const Text(
                      'مسح كل الملفات',
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w900,
                      ),
                    ),
                    content: const Text(
                      'سيُحذف كل ملفات المكتبة نهائيًا من الجهاز.',
                      style: TextStyle(color: C.dim, fontSize: 13),
                    ),
                    actions: [
                      TextButton(
                        onPressed: () => Navigator.pop(x, false),
                        child: const Text(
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
                  ),
                );
                if (ok == true) {
                  await jb.stop();
                  await store.clearAllFiles();
                  snack(
                    'مُسحت الملفات',
                    ic: Icons.delete_sweep_rounded,
                    col: C.amber,
                  );
                }
              },
            ),
            const SizedBox(height: 14),
            const Text(
              '⚖️ نزّل فقط ما تملك حق تنزيله. الدمج يتم داخل جهازك بالكامل بلا خدمات خارجية.',
              style: TextStyle(color: C.dim, fontSize: 11, height: 1.9),
            ),
          ],
        );
      },
    ),
  );

  Widget stat(String l, String v, Color c) => Expanded(
    child: Container(
      padding: const EdgeInsets.all(12),
      decoration: dec(color: C.card, r: 14, bc: op(c, .35)),
      child: Column(
        children: [
          Text(
            v,
            style: TextStyle(
              fontSize: 17,
              fontWeight: FontWeight.w900,
              color: c,
            ),
          ),
          const SizedBox(height: 2),
          Text(l, style: const TextStyle(color: C.dim, fontSize: 10.5)),
        ],
      ),
    ),
  );

  Widget row(IconData i, Color c, String t, String s, VoidCallback onTap) =>
      Padding(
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
                children: [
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
                      children: [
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
                          style: const TextStyle(color: C.dim, fontSize: 10.5),
                        ),
                      ],
                    ),
                  ),
                  const Icon(
                    Icons.chevron_left_rounded,
                    color: C.dim,
                    size: 19,
                  ),
                ],
              ),
            ),
          ),
        ),
      );
}

class LogSheet extends StatelessWidget {
  const LogSheet({super.key});
  @override
  Widget build(BuildContext context) => Column(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      const Text(
        'سجل التشخيص',
        style: TextStyle(fontSize: 15, fontWeight: FontWeight.w900),
      ),
      const SizedBox(height: 10),
      if (store.logs.isEmpty)
        const Text(
          'لا أخطاء مسجلة — كل شيء يعمل.',
          style: TextStyle(color: C.green, fontSize: 12),
        ),
      for (final String l in store.logs.take(24))
        Padding(
          padding: const EdgeInsets.only(bottom: 6),
          child: Directionality(
            textDirection: TextDirection.ltr,
            child: Text(
              l,
              style: const TextStyle(color: C.dim, fontSize: 10, height: 1.5),
            ),
          ),
        ),
    ],
  );
}

// ══════════════════ شاشة المشغّل الكاملة ══════════════════
//  تعرض المشغّل العام jb — الخروج منها لا يوقف التشغيل (يبقى في الشريط المصغّر).

class QueueSheet extends StatelessWidget {
  const QueueSheet({super.key});
  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: jb,
    builder: (_, __) => Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'قائمة التشغيل (${jb.queue.length})',
          style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w900),
        ),
        const SizedBox(height: 10),
        for (int i = 0; i < jb.queue.length; i++)
          InkWell(
            onTap: () {
              Navigator.pop(context);
              unawaited(jb.jump(i));
            },
            child: Container(
              padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 6),
              decoration: BoxDecoration(
                border: const Border(bottom: BorderSide(color: C.line)),
                color: i == jb.index ? op(C.cyan, .08) : null,
              ),
              child: Row(
                children: [
                  SizedBox(
                    width: 24,
                    child: i == jb.index
                        ? const Icon(
                            Icons.equalizer_rounded,
                            color: C.cyan,
                            size: 18,
                          )
                        : Text(
                            '${i + 1}',
                            style: const TextStyle(color: C.dim, fontSize: 11),
                          ),
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      jb.queue[i].title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w700,
                        color: i == jb.index ? C.cyan : C.text,
                      ),
                    ),
                  ),
                  if (jb.queue[i].durSec > 0)
                    Text(
                      fDur(Duration(seconds: jb.queue[i].durSec)),
                      style: const TextStyle(color: C.dim, fontSize: 10),
                    ),
                ],
              ),
            ),
          ),
      ],
    ),
  );
}

class PlayerPage extends StatefulWidget {
  const PlayerPage({super.key});
  @override
  State<PlayerPage> createState() => _PlayerPageState();
}

class _PlayerPageState extends State<PlayerPage> {
  bool showUi = true, closing = false, landscape = false;
  Timer? hide;

  @override
  void initState() {
    super.initState();
    jb.addListener(onJb);
    unawaited(() async {
      try {
        await WakelockPlus.enable();
      } catch (_) {}
    }());
    schedule();
  }

  void onJb() {
    if (!mounted) return;
    if (jb.cur == null && !closing) {
      closing = true;
      Navigator.of(context).maybePop();
      return;
    }
    setState(() {});
  }

  void schedule() {
    hide?.cancel();
    hide = Timer(const Duration(seconds: 3), () {
      if (mounted && jb.playing) setState(() => showUi = false);
    });
  }

  Future<void> toggleLandscape() async {
    final bool enable = !landscape;
    await SystemChrome.setPreferredOrientations(
      enable
          ? const <DeviceOrientation>[
              DeviceOrientation.landscapeLeft,
              DeviceOrientation.landscapeRight,
            ]
          : const <DeviceOrientation>[DeviceOrientation.portraitUp],
    );
    await SystemChrome.setEnabledSystemUIMode(
      enable ? SystemUiMode.immersiveSticky : SystemUiMode.edgeToEdge,
    );
    if (mounted) setState(() => landscape = enable);
    schedule();
  }

  Future<void> showVolume() => showModalBottomSheet<void>(
    context: context,
    backgroundColor: C.card,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
    ),
    builder: (_) => SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 18, 20, 24),
        child: ListenableBuilder(
          listenable: jb,
          builder: (_, __) => Row(
            children: [
              Icon(
                jb.volume == 0
                    ? Icons.volume_off_rounded
                    : Icons.volume_up_rounded,
                color: C.cyan,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Slider(
                  value: jb.volume,
                  onChanged: (value) => unawaited(jb.setVolume(value)),
                  activeColor: C.cyan,
                  inactiveColor: C.line,
                ),
              ),
              SizedBox(
                width: 40,
                child: Text(
                  '${(jb.volume * 100).round()}%',
                  textAlign: TextAlign.end,
                  style: const TextStyle(color: C.dim, fontSize: 12),
                ),
              ),
            ],
          ),
        ),
      ),
    ),
  );

  @override
  void dispose() {
    hide?.cancel();
    jb.removeListener(onJb);
    unawaited(() async {
      if (landscape) {
        await SystemChrome.setPreferredOrientations(const <DeviceOrientation>[
          DeviceOrientation.portraitUp,
        ]);
        await SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
      }
      try {
        if (!store.tasks.any((t) => t.running)) await WakelockPlus.disable();
      } catch (_) {}
    }());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final Track? t = jb.cur;
    final VideoPlayerController? c = jb.c;
    final VideoPlayerValue? v = c?.value;
    final bool audioOnly = (t?.audio ?? false) || (v != null && v.size.isEmpty);
    final bool ready = c != null && v != null && v.isInitialized;
    return Scaffold(
      backgroundColor: Colors.black,
      body: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: ready
            ? () {
                setState(() => showUi = !showUi);
                if (showUi) schedule();
              }
            : null,
        child: t == null
            ? const SizedBox.shrink()
            : jb.failed
            ? failView(t)
            : (!ready || jb.loading)
            ? Stack(
                children: [
                  const Center(child: CircularProgressIndicator(color: C.cyan)),
                  Positioned(
                    top: 0,
                    left: 0,
                    right: 0,
                    child: SafeArea(
                      child: Align(
                        alignment: Alignment.centerRight,
                        child: IconButton(
                          onPressed: () => Navigator.pop(context),
                          icon: const Icon(
                            Icons.keyboard_arrow_down_rounded,
                            color: Colors.white,
                            size: 28,
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              )
            : playerView(t, c, v, audioOnly),
      ),
    );
  }

  Widget failView(Track t) => Center(
    child: Padding(
      padding: const EdgeInsets.all(28),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(Icons.ondemand_video_rounded, color: C.amber, size: 58),
          const SizedBox(height: 14),
          Text(
            t.title,
            textAlign: TextAlign.center,
            style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 15),
          ),
          const SizedBox(height: 8),
          const Text(
            'تعذر التشغيل داخل التطبيق.',
            style: TextStyle(color: C.dim, fontSize: 12.5),
          ),
          const SizedBox(height: 12),
          if (t.path != null)
            SizedBox(
              width: 240,
              child: gBtn(
                'فتح بمشغل خارجي',
                Icons.open_in_new_rounded,
                () => openExt(t.path!),
              ),
            ),
          if (jb.hasNext) ...[
            const SizedBox(height: 8),
            TextButton(
              onPressed: jb.next,
              child: const Text('التالي', style: TextStyle(color: C.cyan)),
            ),
          ],
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('رجوع', style: TextStyle(color: C.dim)),
          ),
        ],
      ),
    ),
  );

  Widget playerView(
    Track t,
    VideoPlayerController c,
    VideoPlayerValue v,
    bool audioOnly,
  ) {
    final Duration dur = v.duration;
    final Duration pos = v.position;
    final double maxMs = math.max(1, dur.inMilliseconds).toDouble();
    final double posMs = math.min(pos.inMilliseconds.toDouble(), maxMs);
    return Stack(
      children: [
        Center(
          child: audioOnly
              ? Container(
                  decoration: const BoxDecoration(
                    gradient: RadialGradient(
                      radius: 1.1,
                      colors: [Color(0xFF062A33), Colors.black],
                    ),
                  ),
                  child: Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const WaveLogo(size: 96),
                        const SizedBox(height: 22),
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 30),
                          child: Text(
                            t.title,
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
                          t.quality,
                          style: const TextStyle(color: C.dim, fontSize: 11),
                        ),
                      ],
                    ),
                  ),
                )
              : AspectRatio(aspectRatio: v.aspectRatio, child: VideoPlayer(c)),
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
                            Icons.keyboard_arrow_down_rounded,
                            color: Colors.white,
                            size: 28,
                          ),
                        ),
                        Expanded(
                          child: Text(
                            t.title,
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
                            jb.cycleLoop();
                            schedule();
                          },
                          icon: Icon(
                            jb.loopMode == 2
                                ? Icons.repeat_one_rounded
                                : Icons.repeat_rounded,
                            color: jb.loopMode == 0 ? Colors.white : C.cyan,
                          ),
                        ),
                        IconButton(
                          tooltip: landscape
                              ? 'الوضع العمودي'
                              : 'ملء الشاشة أفقيًا',
                          onPressed: toggleLandscape,
                          icon: Icon(
                            landscape
                                ? Icons.fullscreen_exit_rounded
                                : Icons.fullscreen_rounded,
                            color: Colors.white,
                          ),
                        ),
                        if (jb.queue.length > 1)
                          IconButton(
                            onPressed: () =>
                                sheet(context, (_) => const QueueSheet()),
                            icon: const Icon(
                              Icons.queue_music_rounded,
                              color: Colors.white,
                            ),
                          ),
                        if (t.path != null)
                          IconButton(
                            onPressed: () => openExt(t.path!),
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
                Directionality(
                  textDirection: TextDirection.ltr,
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      seekBtn(Icons.replay_10_rounded, () {
                        unawaited(jb.seek(pos - const Duration(seconds: 10)));
                        schedule();
                      }),
                      const SizedBox(width: 12),
                      seekBtn(Icons.skip_previous_rounded, () {
                        unawaited(jb.prev());
                        schedule();
                      }, on: jb.hasPrev || pos > const Duration(seconds: 3)),
                      const SizedBox(width: 14),
                      GestureDetector(
                        onTap: () {
                          unawaited(jb.toggle());
                          schedule();
                        },
                        child: Container(
                          width: 66,
                          height: 66,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            gradient: grad(C.wave),
                            boxShadow: [
                              BoxShadow(color: op(C.cyan, .5), blurRadius: 24),
                            ],
                          ),
                          child: Icon(
                            jb.playing
                                ? Icons.pause_rounded
                                : Icons.play_arrow_rounded,
                            color: Colors.black,
                            size: 36,
                          ),
                        ),
                      ),
                      const SizedBox(width: 14),
                      seekBtn(
                        Icons.skip_next_rounded,
                        () {
                          unawaited(jb.next());
                          schedule();
                        },
                        on:
                            jb.hasNext ||
                            (jb.loopMode == 1 && jb.queue.length > 1),
                      ),
                      const SizedBox(width: 12),
                      seekBtn(Icons.forward_10_rounded, () {
                        unawaited(jb.seek(pos + const Duration(seconds: 10)));
                        schedule();
                      }),
                    ],
                  ),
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
                                activeTrackColor: C.cyan,
                                inactiveTrackColor: Colors.white24,
                                thumbColor: C.cyan,
                                thumbShape: const RoundSliderThumbShape(
                                  enabledThumbRadius: 7,
                                ),
                              ),
                              child: Slider(
                                value: posMs,
                                max: maxMs,
                                onChanged: (x) {
                                  unawaited(
                                    jb.seek(Duration(milliseconds: x.toInt())),
                                  );
                                  schedule();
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
                                if (jb.queue.length > 1)
                                  Text(
                                    '${jb.index + 1}/${jb.queue.length}',
                                    style: const TextStyle(
                                      color: C.dim,
                                      fontSize: 11,
                                    ),
                                  ),
                                const SizedBox(width: 12),
                                IconButton(
                                  tooltip: 'الصوت',
                                  visualDensity: VisualDensity.compact,
                                  onPressed: showVolume,
                                  icon: Icon(
                                    jb.volume == 0
                                        ? Icons.volume_off_rounded
                                        : Icons.volume_up_rounded,
                                    color: Colors.white,
                                  ),
                                ),
                                PopupMenuButton<double>(
                                  initialValue: jb.speed,
                                  color: C.card,
                                  onSelected: (s) {
                                    unawaited(jb.setSpeed(s));
                                  },
                                  itemBuilder: (_) => [
                                    for (final double s in <double>[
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
                                      '${jb.speed}x',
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
  }

  Widget seekBtn(IconData i, VoidCallback onTap, {bool on = true}) =>
      GestureDetector(
        onTap: on ? onTap : null,
        child: Container(
          width: 46,
          height: 46,
          decoration: BoxDecoration(
            color: op(Colors.white, on ? .12 : .05),
            shape: BoxShape.circle,
          ),
          child: Icon(i, color: on ? Colors.white : Colors.white30, size: 24),
        ),
      );
}
