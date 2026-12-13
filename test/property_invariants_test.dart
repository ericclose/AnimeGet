import 'dart:math';
import 'dart:typed_data';

import 'package:anime_get/models/anime_models.dart';
import 'package:anime_get/services/anime_source_service.dart';
import 'package:anime_get/services/download_manager.dart';
import 'package:anime_get/services/platform_file_service.dart';
import 'package:anime_get/services/ts_to_mp4_remuxer.dart';
import 'package:anime_get/services/video_url_resolver.dart';
import 'package:dio/dio.dart';
import 'package:encrypt/encrypt.dart' as encrypt;
import 'package:flutter_test/flutter_test.dart';

class _BitWriter {
  final List<int> _bits = <int>[];

  void writeBits(int value, int count) {
    for (var i = count - 1; i >= 0; i--) {
      _bits.add((value >> i) & 1);
    }
  }

  void writeUe(int value) {
    final codeNum = value + 1;
    var bitLen = 0;
    var tmp = codeNum;
    while (tmp > 0) {
      bitLen++;
      tmp >>= 1;
    }
    final leadingZeros = bitLen - 1;
    for (var i = 0; i < leadingZeros; i++) {
      _bits.add(0);
    }
    writeBits(codeNum, bitLen);
  }

  Uint8List toSpsNalu({bool injectEmulationPrevention = true}) {
    final rbsp = <int>[];
    for (var i = 0; i < _bits.length; i += 8) {
      var b = 0;
      for (var j = 0; j < 8; j++) {
        b = (b << 1) | (i + j < _bits.length ? _bits[i + j] : 0);
      }
      rbsp.add(b);
    }
    final out = <int>[0x67]; // SPS NAL header
    var zeros = 0;
    for (final b in rbsp) {
      if (injectEmulationPrevention && zeros == 2 && b <= 3) {
        out.add(0x03);
        zeros = 0;
      }
      out.add(b);
      zeros = b == 0 ? zeros + 1 : 0;
    }
    return Uint8List.fromList(out);
  }
}

Uint8List _encodeSps({
  required int profileIdc,
  required int chromaFormatIdc,
  required int picWidthInMbsMinus1,
  required int picHeightInMapUnitsMinus1,
  required int frameMbsOnlyFlag,
  required int cropL,
  required int cropR,
  required int cropT,
  required int cropB,
}) {
  final w = _BitWriter();
  w.writeBits(profileIdc, 8);
  w.writeBits(0, 8);
  w.writeBits(41, 8);
  w.writeUe(0);
  const highProfiles = <int>{100, 110, 122, 244};
  if (highProfiles.contains(profileIdc)) {
    w.writeUe(chromaFormatIdc);
    if (chromaFormatIdc == 3) w.writeBits(0, 1);
    w.writeUe(0);
    w.writeUe(0);
    w.writeBits(0, 1);
    w.writeBits(0, 1);
  }
  w.writeUe(0);
  w.writeUe(0);
  w.writeUe(0);
  w.writeUe(1);
  w.writeBits(0, 1);
  w.writeUe(picWidthInMbsMinus1);
  w.writeUe(picHeightInMapUnitsMinus1);
  w.writeBits(frameMbsOnlyFlag, 1);
  if (frameMbsOnlyFlag == 0) w.writeBits(0, 1);
  w.writeBits(1, 1);
  final hasCrop = (cropL | cropR | cropT | cropB) != 0;
  w.writeBits(hasCrop ? 1 : 0, 1);
  if (hasCrop) {
    w.writeUe(cropL);
    w.writeUe(cropR);
    w.writeUe(cropT);
    w.writeUe(cropB);
  }
  return w.toSpsNalu();
}

Uint8List _buildRandomTs(Random rng, {required int frames, required bool wrapPts}) {
  final out = BytesBuilder(copy: false);
  final pat = Uint8List(188)
    ..[0] = 0x47
    ..[1] = 0x40
    ..[3] = 0x10
    ..[6] = 0xB0
    ..[7] = 0x0D
    ..[14] = 0x01
    ..[15] = 0xF0;
  out.add(pat);

  final pmt = Uint8List(188)
    ..[0] = 0x47
    ..[1] = 0x50
    ..[3] = 0x10
    ..[5] = 0x02
    ..[6] = 0xB0
    ..[7] = 0x12
    ..[15] = 0xF0
    ..[17] = 0x1B
    ..[18] = 0xE1
    ..[20] = 0xF0;
  out.add(pmt);

  final sps = _encodeSps(
    profileIdc: 100,
    chromaFormatIdc: 1,
    picWidthInMbsMinus1: 119,
    picHeightInMapUnitsMinus1: 67,
    frameMbsOnlyFlag: 1,
    cropL: 0,
    cropR: 0,
    cropT: 0,
    cropB: 4, // 1920x1080
  );
  final pps = Uint8List.fromList(<int>[0x68, 0xEB, 0xEC, 0xB2, 0x2C]);
  final basePts = wrapPts ? (0x1FFFFFFFF - 6000) : 90000;

  for (var f = 0; f < frames; f++) {
    final pes = BytesBuilder(copy: false);
    final pts = (basePts + f * 3000) & 0x1FFFFFFFF;
    pes.add(<int>[
      0x00, 0x00, 0x01, 0xE0, 0x00, 0x00, 0x80, 0x80, 0x05,
      0x21 | (((pts >> 30) & 0x07) << 1),
      (pts >> 22) & 0xFF,
      0x01 | (((pts >> 15) & 0x7F) << 1),
      (pts >> 7) & 0xFF,
      0x01 | ((pts & 0x7F) << 1),
    ]);
    if (f == 0) {
      pes.add(<int>[0x00, 0x00, 0x00, 0x01, ...sps]);
      pes.add(<int>[0x00, 0x00, 0x00, 0x01, ...pps]);
    }
    final payloadLen = 16 + rng.nextInt(400);
    pes.add(<int>[0x00, 0x00, 0x00, 0x01, f == 0 ? 0x65 : 0x41]);
    pes.add(Uint8List.fromList(List<int>.generate(payloadLen, (_) => 0x10 + rng.nextInt(200))));
    final pesBytes = pes.takeBytes();

    var off = 0;
    var first = true;
    while (off < pesBytes.length) {
      final pkt = Uint8List(188)
        ..[0] = 0x47
        ..[1] = first ? 0x41 : 0x01
        ..[2] = 0x00;
      final rem = pesBytes.length - off;
      if (rem >= 184) {
        pkt[3] = 0x10;
        pkt.setRange(4, 188, pesBytes, off);
        off += 184;
      } else {
        final pad = 184 - rem;
        pkt[3] = 0x30;
        pkt[4] = pad - 1;
        if (pad > 1) pkt[5] = 0;
        pkt.setRange(4 + pad, 188, pesBytes, off);
        off += rem;
      }
      first = false;
      out.add(pkt);
    }
  }
  return out.takeBytes();
}

void main() {
  final rng = Random(0xA41AE6E7);

  group('Property Tests: Historical Bugs & Formal Invariants', () {
    test('P1 [4K green-bar bug]: H.264 SPS cropping dimensions match exact formula across 300 random SPS', () {
      const profiles = <int>[66, 77, 100, 110, 122, 244];
      for (var t = 0; t < 300; t++) {
        final profile = profiles[rng.nextInt(profiles.length)];
        final isHigh = profile >= 100;
        final chroma = isHigh ? rng.nextInt(4) : 1;
        final frameMbsOnly = rng.nextInt(2);
        final wMbsMinus1 = 4 + rng.nextInt(240); // 80..3904 px
        final hUnitsMinus1 = 4 + rng.nextInt(140);
        final cropUnitX = chroma == 0 ? 1 : ((chroma == 1 || chroma == 2) ? 2 : 1);
        final cropUnitY = (chroma == 0 ? 1 : (chroma == 1 ? 2 : 1)) * (2 - frameMbsOnly);

        final codedW = (wMbsMinus1 + 1) * 16;
        final codedH = (2 - frameMbsOnly) * (hUnitsMinus1 + 1) * 16;
        final cropL = rng.nextInt(4);
        final cropR = rng.nextInt(4);
        final cropT = rng.nextInt(4);
        final cropB = rng.nextInt(4);
        final expectedW = codedW - cropUnitX * (cropL + cropR);
        final expectedH = codedH - cropUnitY * (cropT + cropB);

        final sps = _encodeSps(
          profileIdc: profile,
          chromaFormatIdc: chroma,
          picWidthInMbsMinus1: wMbsMinus1,
          picHeightInMapUnitsMinus1: hUnitsMinus1,
          frameMbsOnlyFlag: frameMbsOnly,
          cropL: cropL,
          cropR: cropR,
          cropT: cropT,
          cropB: cropB,
        );
        final parsed = TsToMp4Remuxer.parseSpsDimensions(sps);
        expect(parsed, equals((expectedW, expectedH)), reason: 'trial=$t');
      }

      // Adversarial / over-cropped / out-of-range SPS must return null without throwing
      final overCropped = _encodeSps(
        profileIdc: 100,
        chromaFormatIdc: 1,
        picWidthInMbsMinus1: 1,
        picHeightInMapUnitsMinus1: 1,
        frameMbsOnlyFlag: 1,
        cropL: 16,
        cropR: 16,
        cropT: 0,
        cropB: 0,
      );
      expect(TsToMp4Remuxer.parseSpsDimensions(overCropped), isNull);

      final invalidChroma = _encodeSps(
        profileIdc: 100,
        chromaFormatIdc: 4,
        picWidthInMbsMinus1: 10,
        picHeightInMapUnitsMinus1: 10,
        frameMbsOnlyFlag: 1,
        cropL: 0,
        cropR: 0,
        cropT: 0,
        cropB: 0,
      );
      expect(TsToMp4Remuxer.parseSpsDimensions(invalidChroma), isNull);

      for (var t = 0; t < 200; t++) {
        final garbage = Uint8List.fromList(List<int>.generate(rng.nextInt(64), (_) => rng.nextInt(256)));
        final res = TsToMp4Remuxer.parseSpsDimensions(garbage);
        if (res != null) {
          expect(res.$1, inInclusiveRange(1, 65535));
          expect(res.$2, inInclusiveRange(1, 65535));
        }
      }
    });

    test('P2 [PNG disguise + Counterexample #4]: exact prefix stripping for 3+ packets & headers up to 400B', () {
      const pngMagic = <int>[0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A];
      for (var t = 0; t < 200; t++) {
        final headerLen = 8 + rng.nextInt(393); // 8..400 (covers >120 & exact 3-packet boundary)
        final pktCount = 3 + rng.nextInt(6);
        final header = Uint8List(headerLen);
        header.setRange(0, 8, pngMagic);
        for (var i = 8; i < headerLen; i++) {
          final b = rng.nextInt(255);
          header[i] = b == 0x47 ? 0x48 : b;
        }
        final ts = Uint8List(pktCount * 188);
        for (var p = 0; p < pktCount; p++) {
          ts[p * 188] = 0x47;
          ts[p * 188 + 1] = p & 0xFF;
        }
        final combined = Uint8List(headerLen + ts.length)
          ..setRange(0, headerLen, header)
          ..setRange(headerLen, headerLen + ts.length, ts);

        final stripped = stripPngDisguiseHeader(combined);
        expect(stripped.length, ts.length, reason: 'headerLen=$headerLen pktCount=$pktCount');
        expect(stripped[0], 0x47);
        expect(stripped, equals(ts));
      }

      // Identity on non-PNG buffers
      for (var t = 0; t < 100; t++) {
        final buf = Uint8List.fromList(List<int>.generate(1 + rng.nextInt(300), (_) => rng.nextInt(256)));
        if (buf[0] == 0x89) buf[0] = 0x47;
        expect(identical(stripPngDisguiseHeader(buf), buf), isTrue);
      }
    });

    test('P3 [MP4 multi-range + Counterexample #7]: partition completeness, disjointness & Content-Range', () {
      for (var t = 0; t < 300; t++) {
        final totalBytes = 1 + rng.nextInt(1 << 29); // 1 B .. 512 MB
        final workers = rng.nextInt(80) - 5; // includes <= 0
        final ranges = DownloadManager.buildByteRanges(totalBytes, workers);
        expect(ranges, isNotEmpty);
        expect(ranges.first.$1, 0);
        expect(ranges.last.$2, totalBytes - 1);

        var covered = 0;
        for (var i = 0; i < ranges.length; i++) {
          final (s, e) = ranges[i];
          expect(s, lessThanOrEqualTo(e));
          if (i > 0) expect(s, ranges[i - 1].$2 + 1);
          covered += (e - s + 1);
        }
        expect(covered, totalBytes);
        if (totalBytes > 1024 * 1024 && workers >= 2) {
          expect(ranges.length, greaterThanOrEqualTo(2));
        }
      }
      expect(DownloadManager.buildByteRanges(0, 16), isEmpty);
      expect(DownloadManager.buildByteRanges(-100, 16), isEmpty);

      // Content-Range strict validation (case-insensitive + rejects invalid bounds)
      expect(DownloadManager.parseTotalBytesFromContentRange('Bytes 0-0/12345'), 12345);
      expect(DownloadManager.parseTotalBytesFromContentRange('bytes 0-0/0'), isNull);
      expect(DownloadManager.parseTotalBytesFromContentRange('bytes 10-5/100'), isNull);
      expect(DownloadManager.parseTotalBytesFromContentRange('bytes 0-100/100'), isNull);
    });

    test('P4 [Remuxer box-size & PTS wraparound]: MP4 container structure holds across 40 random TS streams', () {
      for (var t = 0; t < 40; t++) {
        final ts = _buildRandomTs(rng, frames: 2 + rng.nextInt(25), wrapPts: t.isEven);
        final mp4 = TsToMp4Remuxer.remuxBytes(ts);
        expect(mp4, isNotNull, reason: 'trial=$t');
        final bd = ByteData.sublistView(mp4!);

        // Walk top-level ISO BMFF boxes: sum of sizes must equal exact mp4.length
        final types = <String>[];
        var pos = 0;
        while (pos + 8 <= mp4.length) {
          final size = bd.getUint32(pos, Endian.big);
          final type = String.fromCharCodes(mp4.sublist(pos + 4, pos + 8));
          expect(size, greaterThanOrEqualTo(8));
          expect(pos + size, lessThanOrEqualTo(mp4.length));
          types.add(type);
          pos += size;
        }
        expect(pos, mp4.length);
        expect(types, equals(<String>['ftyp', 'mdat', 'moov']));
      }

      // Fuzz random garbage inputs: must never throw
      for (var t = 0; t < 100; t++) {
        final garbage = Uint8List.fromList(List<int>.generate(rng.nextInt(600), (_) => rng.nextInt(256)));
        TsToMp4Remuxer.remuxBytes(garbage);
      }
    });

    test('P5 [State machine & activeConnections]: non-negative, zero in non-downloading phases, progress in [0,1]', () {
      final task = DownloadTask(
        id: 'prop_task',
        cartoonTitle: 'T',
        episodeNum: 1,
        episodeTitle: 'EP1',
        episode: Episode(id: '1', epNum: 1, title: 'EP1', href: '/1'),
      );
      for (var step = 0; step < 300; step++) {
        switch (rng.nextInt(10)) {
          case 0:
            task.incrementActiveConnections();
          case 1:
            task.decrementActiveConnections();
          case 2:
            task.setQueued();
          case 3:
            task.setParsing('p');
          case 4:
            task.setDownloading(completed: rng.nextInt(120) - 10, total: rng.nextInt(100));
          case 5:
            task.setPaused();
          case 6:
            task.setMerging(completed: rng.nextInt(120) - 10, total: rng.nextInt(100));
          case 7:
            task.setRemuxing();
          case 8:
            task.setCompleted('/tmp/a.mp4');
          case 9:
            task.setFailed('err');
        }
        expect(task.activeConnections, greaterThanOrEqualTo(0));
        expect(task.progress, inInclusiveRange(0.0, 1.0));
        if (task.phase != DownloadPhase.downloading && task.phase != DownloadPhase.parsing) {
          // After any transition to queued/paused/merging/remuxing/completed/failed,
          // activeConnections must be reset to 0 unless explicitly incremented afterward.
          if (step > 0) {
            expect(task.activeConnections, greaterThanOrEqualTo(0));
          }
        }
      }
      // Explicitly verify every non-active transition resets activeConnections to 0
      for (final resetFn in <void Function()>[
        task.setQueued,
        task.setPaused,
        () => task.setMerging(completed: 1, total: 2),
        task.setRemuxing,
        () => task.setCompleted('/tmp/x.mp4'),
        () => task.setFailed('x'),
      ]) {
        task.incrementActiveConnections();
        task.incrementActiveConnections();
        resetFn();
        expect(task.activeConnections, 0);
      }
    });

    test('P6 [O(1) segment counter]: matches exact O(N) oracle across 300 random updates', () {
      const n = 64;
      final task = DownloadTask(
        id: 'seg_prop',
        cartoonTitle: 'T',
        episodeNum: 1,
        episodeTitle: 'EP1',
        episode: Episode(id: '1', epNum: 1, title: 'EP1', href: '/1'),
      );
      task.setSegmentsStatus(List<SegmentState>.filled(n, SegmentState.pending));
      for (var t = 0; t < 300; t++) {
        final idx = rng.nextInt(n + 4) - 2; // includes out-of-bounds
        final st = SegmentState.values[rng.nextInt(SegmentState.values.length)];
        task.updateSegmentState(idx, st);
        final oracle = task.segmentsStatus.where((s) => s == SegmentState.downloaded).length;
        expect(task.completedCount, oracle);
      }
    });

    test('P7 [JSON persistence & restart safety]: in-flight phases restore paused, bounds clamped', () {
      for (var t = 0; t < 150; t++) {
        final phase = DownloadPhase.values[rng.nextInt(DownloadPhase.values.length)];
        final json = <String, dynamic>{
          'id': 'id_$t',
          'cartoonTitle': 'Anime $t',
          'episodeNum': t + 1,
          'episodeTitle': '第${t + 1}集',
          'episode': <String, dynamic>{'id': 'e$t', 'epNum': t + 1, 'title': '第${t + 1}集', 'href': '/p/$t'},
          'source': SearchSource.values[rng.nextInt(SearchSource.values.length)].name,
          'phase': phase.name,
          'completedCount': rng.nextInt(200) - 50,
          'totalCount': rng.nextInt(100) - 20,
          'segmentsStatus': List<int>.generate(rng.nextInt(20), (_) => rng.nextInt(5) - 1),
        };
        final restored = DownloadTask.fromJson(json);
        final wasInFlight = phase == DownloadPhase.parsing ||
            phase == DownloadPhase.downloading ||
            phase == DownloadPhase.merging ||
            phase == DownloadPhase.remuxing;
        if (wasInFlight) {
          expect(restored.phase, DownloadPhase.paused);
        } else {
          expect(restored.phase, phase);
        }
        expect(restored.completedCount, greaterThanOrEqualTo(0));
        expect(restored.totalCount, greaterThanOrEqualTo(0));
        expect(restored.progress, inInclusiveRange(0.0, 1.0));
      }
    });

    test('P8 [Filename sanitization + Counterexample #6]: never empty, never dot-only, zero forbidden chars', () {
      const alphabet = 'abc中文0123 /\\*?:"<>|.\x00\x01\x1F\t\n';
      final forbidden = RegExp(r'[\x00-\x1F\\/*?:"<>|]');
      for (var t = 0; t < 300; t++) {
        final raw = List<String>.generate(
          rng.nextInt(32),
          (_) => alphabet[rng.nextInt(alphabet.length)],
        ).join();
        final clean = DownloadManager.sanitizeFilename(raw);
        expect(clean, isNotEmpty);
        expect(clean, isNot('.'));
        expect(clean, isNot('..'));
        expect(forbidden.hasMatch(clean), isFalse);
      }
      expect(DownloadManager.sanitizeFilename('..'), 'video');
      expect(DownloadManager.sanitizeFilename('.'), 'video');
      expect(DownloadManager.sanitizeFilename('   ///   '), 'video');
    });

    test('P9 [v2player AES-128-CBC + Counterexample #12]: decrypt round-trip & strict 32-hex IV', () {
      final resolver = VideoUrlResolver(Dio());
      final key = encrypt.Key.fromUtf8('ABABEF777999CCCD');
      final enc = encrypt.Encrypter(encrypt.AES(key, mode: encrypt.AESMode.cbc, padding: 'PKCS7'));

      for (var t = 0; t < 100; t++) {
        final ivBytes = Uint8List.fromList(List<int>.generate(16, (_) => rng.nextInt(256)));
        final ivHex = ivBytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
        final plain = 'https://cdn.example.com/v/$t/index_${rng.nextInt(999999)}.m3u8';
        final cipher = enc.encrypt(plain, iv: encrypt.IV(ivBytes)).base64;
        expect(resolver.decryptV2Player(cipher, ivHex), plain);

        // Counterexample #12: 34-char IV with non-hex prefix MUST be rejected
        expect(resolver.decryptV2Player(cipher, 'ZZ$ivHex'), isNull);
        expect(resolver.decryptV2Player(cipher, ivHex.substring(0, 30)), isNull);
      }
    });

    test('P10 [URL filter & M3U8 cycle guard + Counterexample #13]: rejects assets & prevents infinite recursion', () async {
      final resolver = VideoUrlResolver(Dio());
      const badSchemes = <String>['javascript:alert(1)', 'ftp://a.com/v.mp4', 'file:///etc/passwd'];
      for (final u in badSchemes) {
        expect(resolver.isLikelyVideoUrl(u), isFalse);
      }
      const badExts = <String>['.jpg', '.png', '.css', '.js', '.json', '.svg', '.html'];
      for (final ext in badExts) {
        expect(resolver.isLikelyVideoUrl('https://cdn.example.com/static/a$ext'), isFalse);
      }
      expect(resolver.isLikelyVideoUrl('https://cdn.example.com/hls/index.m3u8'), isTrue);
      expect(resolver.isLikelyVideoUrl('https://cdn.example.com/video/ep1.mp4'), isTrue);

      // Counterexample #13: depth guard terminates cyclic master playlists
      final svc = AnimeSourceService(Dio());
      await expectLater(
        () => svc.parseSegmentUrls(
          playlistUrlStr: 'https://example.com/master.m3u8',
          referer: 'https://example.com/',
          cachedText: '#EXTM3U\n#EXT-X-STREAM-INF:RESOLUTION=1920x1080\nmaster.m3u8\n',
          cachedFinalUri: Uri.parse('https://example.com/master.m3u8'),
          depth: 4,
        ),
        throwsException,
      );
    });

    test('P11 [Path normalization invariants & Counterexample #1]: idempotence, null-byte & prefix stripping across 300 random paths', () {
      // Explicit counterexamples fixed: lowercase \\?\unc\, bare \\?\, null bytes, mixed slashes
      expect(
        PlatformFileService.normalizePath(r'Z:\/AnimeGet/ep1.mp4', isWindowsOverride: true),
        r'Z:\AnimeGet\ep1.mp4',
      );
      expect(
        PlatformFileService.normalizePath(r'\\?\unc\server\share\ep1.mp4', isWindowsOverride: true),
        r'\\server\share\ep1.mp4',
      );
      expect(
        PlatformFileService.normalizePath(r'\\?\UNC\server\share\ep1.mp4', isWindowsOverride: true),
        r'\\server\share\ep1.mp4',
      );
      expect(
        PlatformFileService.normalizePath(r'\\?\', isWindowsOverride: true),
        '',
      );
      expect(
        PlatformFileService.normalizePath('/Users/a\x00b//Downloads///ep1.mp4/', isWindowsOverride: false),
        '/Users/ab/Downloads/ep1.mp4',
      );
      expect(
        PlatformFileService.normalizePath('content://media/external/downloads/42', isWindowsOverride: false),
        'content://media/external/downloads/42',
      );

      const prefixes = <String>['', '/', '//', r'\\?\', r'\\?\UNC\', r'\\?\unc\', 'C:/', r'Z:\/'];
      const chars = 'abc中文0123 /\\\x00._-';
      for (var t = 0; t < 300; t++) {
        final isWin = t.isEven;
        final raw = prefixes[rng.nextInt(prefixes.length)] +
            List<String>.generate(1 + rng.nextInt(28), (_) => chars[rng.nextInt(chars.length)]).join();
        final n1 = PlatformFileService.normalizePath(raw, isWindowsOverride: isWin);
        final n2 = PlatformFileService.normalizePath(n1, isWindowsOverride: isWin);
        expect(n2, n1, reason: 'idempotence failed for raw=$raw');
        expect(n1.contains('\x00'), isFalse);
        if (isWin) {
          expect(n1.contains('/'), isFalse);
          expect(n1.toLowerCase().startsWith(r'\\?\'), isFalse);
          final body = n1.startsWith(r'\\') ? n1.substring(2) : n1;
          expect(body.contains(r'\\'), isFalse);
        } else {
          expect(n1.contains('//'), isFalse);
        }
      }
    });

    test('P12 [Android MediaStore relative path & Counterexample #2]: traversal-safe, case-insensitive, idempotent across 300 paths', () {
      expect(
        PlatformFileService.androidMediaStoreRelativePath('/storage/emulated/0/download/AnimeGet'),
        'Download/AnimeGet',
      );
      expect(
        PlatformFileService.androidMediaStoreRelativePath('/storage/emulated/0/Download/../../etc/passwd'),
        'Download/etc/passwd',
      );
      expect(
        PlatformFileService.androidMediaStoreRelativePath('/sdcard/Download/acg'),
        'Download/acg',
      );

      const bases = <String>[
        '/storage/emulated/0/Download/',
        '/storage/emulated/0/download/',
        '/sdcard/Downloads/',
        '/custom/path/',
      ];
      const segs = <String>['AnimeGet', 'acg', '..', '.', '', 'sub', '番剧', r'a\b'];
      for (var t = 0; t < 300; t++) {
        final raw = bases[rng.nextInt(bases.length)] +
            List<String>.generate(1 + rng.nextInt(5), (_) => segs[rng.nextInt(segs.length)]).join('/');
        final rel = PlatformFileService.androidMediaStoreRelativePath(raw);
        expect(rel == 'Download' || rel.startsWith('Download/'), isTrue, reason: 'raw=$raw rel=$rel');
        expect(rel.contains(r'\'), isFalse);
        expect(rel.endsWith('/'), isFalse);
        final parts = rel.split('/');
        expect(parts.contains('..'), isFalse);
        expect(parts.contains('.'), isFalse);
        // Idempotence when re-prefixed with /storage/emulated/0/
        expect(
          PlatformFileService.androidMediaStoreRelativePath('/storage/emulated/0/$rel'),
          rel,
        );
      }
    });
  });
}
