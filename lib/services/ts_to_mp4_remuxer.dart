import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

/// Strips PNG-disguised headers from MPEG-TS segments.
Uint8List stripPngDisguiseHeader(Uint8List data) {
  if (data.length >= 8 &&
      data[0] == 0x89 &&
      data[1] == 0x50 &&
      data[2] == 0x4E &&
      data[3] == 0x47 &&
      data[4] == 0x0D &&
      data[5] == 0x0A &&
      data[6] == 0x1A &&
      data[7] == 0x0A) {
    int? tsOffset;
    // Need offset + 188*2 < data.length to verify 3 consecutive 0x47 sync bytes.
    final maxOffset = data.length - 188 * 2 - 1;
    final searchEnd = maxOffset < 512 ? maxOffset : 512;
    for (var offset = 8; offset <= searchEnd; offset++) {
      if (data[offset] == 0x47 &&
          data[offset + 188] == 0x47 &&
          data[offset + 376] == 0x47) {
        tsOffset = offset;
        break;
      }
    }
    tsOffset ??= (data.length >= 74 && data[73] == 0x47)
        ? 73
        : ((data.length >= 69 && data[68] == 0x47) ? 68 : null);
    if (tsOffset != null) return Uint8List.sublistView(data, tsOffset);
  }
  return data;
}

class _MediaSample {
  _MediaSample(this.data, this.pts, this.dts, this.isKeyFrame);
  final Uint8List data;
  final int pts;
  final int dts;
  final bool isKeyFrame;
}

class _PesBuffer {
  final BytesBuilder builder = BytesBuilder(copy: false);
  int? pts;
  int? dts;
}

/// Zero-allocation typed-memory big-endian ISO BMFF box writer.
class _Mp4Buf {
  _Mp4Buf(int size) : bytes = Uint8List(size) {
    _bd = ByteData.sublistView(bytes);
  }

  final Uint8List bytes;
  late final ByteData _bd;
  int pos = 0;

  void u8(int v) => bytes[pos++] = v & 0xFF;

  void u16(int v) {
    _bd.setUint16(pos, v & 0xFFFF, Endian.big);
    pos += 2;
  }

  void u32(int v) {
    _bd.setUint32(pos, v & 0xFFFFFFFF, Endian.big);
    pos += 4;
  }

  void u64(int v) {
    _bd.setUint32(pos, (v >> 32) & 0xFFFFFFFF, Endian.big);
    _bd.setUint32(pos + 4, v & 0xFFFFFFFF, Endian.big);
    pos += 8;
  }

  void ascii(String s) {
    for (var i = 0; i < s.length; i++) {
      bytes[pos++] = s.codeUnitAt(i);
    }
  }

  void zero(int count) => pos += count;

  void raw(Uint8List src) {
    bytes.setRange(pos, pos + src.length, src);
    pos += src.length;
  }

  void unityMatrix() {
    u32(0x00010000);
    zero(12);
    u32(0x00010000);
    zero(12);
    u32(0x40000000);
  }

  void boxHeader(String type, int totalSize) {
    u32(totalSize);
    ascii(type);
  }
}

/// Pure-Dart lossless MPEG-TS (H.264 + AAC) to MP4 (ISO BMFF) remuxer.
class TsToMp4Remuxer {
  static const int _tsPacketSize = 188;
  static const int _syncByte = 0x47;
  static const int _ptsMask = 0x1FFFFFFFF; // 33-bit MPEG-TS PTS/DTS mask
  static const int _maxU32 = 0xFFFFFFFF;

  static const List<int> _aacSampleRates = <int>[
    96000, 88200, 64000, 48000, 44100, 32000, 24000, 22050, 16000, 12000, 11025, 8000, 7350,
  ];

  static const Set<int> _highProfileIdcs = <int>{
    100, 110, 122, 244, 44, 83, 86, 118, 128, 138, 139, 134, 135,
  };

  /// Remuxes [tsFile] into [mp4File] off the UI isolate.
  static Future<bool> remux(File tsFile, File mp4File) async {
    final tsPath = tsFile.path;
    final mp4Path = mp4File.path;
    return Isolate.run(() {
      try {
        final tsBytes = File(tsPath).readAsBytesSync();
        final mp4Bytes = remuxBytes(tsBytes);
        if (mp4Bytes == null || mp4Bytes.isEmpty) return false;
        File(mp4Path).writeAsBytesSync(mp4Bytes, flush: true);
        return true;
      } catch (_) {
        return false;
      }
    });
  }

  /// Remuxes raw MPEG-TS bytes into MP4 bytes in memory with single-pass allocation.
  static Uint8List? remuxBytes(Uint8List tsBytes) {
    final len = tsBytes.length;
    if (len < _tsPacketSize) return null;

    var offset = 0;
    while (offset + _tsPacketSize <= len && tsBytes[offset] != _syncByte) {
      offset++;
    }
    if (offset + _tsPacketSize > len) return null;

    int? pmtPid;
    int? videoPid;
    int? audioPid;
    final videoPes = _PesBuffer();
    final audioPes = _PesBuffer();
    final videoSamples = <_MediaSample>[];
    final audioSamples = <_MediaSample>[];

    Uint8List? sps;
    Uint8List? pps;
    var audioObjType = 2;
    var audioFreqIndex = 4;
    var audioChannels = 2;

    void flushVideoPes() {
      if (videoPes.builder.length == 0) return;
      final pesData = videoPes.builder.takeBytes();
      final pts = videoPes.pts ?? 0;
      final dts = videoPes.dts ?? pts;
      final nalus = _splitAnnexBNalus(pesData);
      if (nalus.isEmpty) return;

      var isKeyFrame = false;
      var totalLen = 0;
      final kept = <Uint8List>[];
      for (var i = 0; i < nalus.length; i++) {
        final nalu = nalus[i];
        if (nalu.isEmpty) continue;
        final naluType = nalu[0] & 0x1F;
        if (naluType == 7) {
          sps ??= Uint8List.fromList(nalu);
        } else if (naluType == 8) {
          pps ??= Uint8List.fromList(nalu);
        } else if (naluType != 9) {
          if (naluType == 5) isKeyFrame = true;
          kept.add(nalu);
          totalLen += 4 + nalu.length;
        }
      }
      if (totalLen == 0) return;

      final avccData = Uint8List(totalLen);
      final bd = ByteData.sublistView(avccData);
      var wp = 0;
      for (var i = 0; i < kept.length; i++) {
        final nalu = kept[i];
        bd.setUint32(wp, nalu.length, Endian.big);
        wp += 4;
        avccData.setRange(wp, wp + nalu.length, nalu);
        wp += nalu.length;
      }
      videoSamples.add(_MediaSample(avccData, pts, dts, isKeyFrame));
    }

    void flushAudioPes() {
      if (audioPes.builder.length == 0) return;
      final pesData = audioPes.builder.takeBytes();
      var basePts = audioPes.pts ?? 0;
      var pos = 0;
      while (pos + 7 <= pesData.length) {
        if (pesData[pos] != 0xFF || (pesData[pos + 1] & 0xF0) != 0xF0) {
          pos++;
          continue;
        }
        final headerLen = (pesData[pos + 1] & 0x01) != 0 ? 7 : 9;
        if (pos + headerLen > pesData.length) break;
        final frameLen = ((pesData[pos + 3] & 0x03) << 11) |
            (pesData[pos + 4] << 3) |
            ((pesData[pos + 5] & 0xE0) >> 5);
        if (frameLen < headerLen || pos + frameLen > pesData.length) break;

        audioObjType = ((pesData[pos + 2] >> 6) & 0x03) + 1;
        audioFreqIndex = (pesData[pos + 2] >> 2) & 0x0F;
        audioChannels = ((pesData[pos + 2] & 0x01) << 2) | ((pesData[pos + 3] >> 6) & 0x03);
        audioSamples.add(
          _MediaSample(
            Uint8List.sublistView(pesData, pos + headerLen, pos + frameLen),
            basePts,
            basePts,
            true,
          ),
        );
        final sr = audioFreqIndex < _aacSampleRates.length ? _aacSampleRates[audioFreqIndex] : 44100;
        basePts = (basePts + (1024 * 90000) ~/ sr) & _ptsMask;
        pos += frameLen;
      }
    }

    for (var pos = offset; pos + _tsPacketSize <= len; pos += _tsPacketSize) {
      if (tsBytes[pos] != _syncByte) continue;
      final b1 = tsBytes[pos + 1];
      final pusi = (b1 & 0x40) != 0;
      final pid = ((b1 & 0x1F) << 8) | tsBytes[pos + 2];
      final afc = (tsBytes[pos + 3] >> 4) & 0x03;
      if (afc == 2 || afc == 0) continue;

      var payloadStart = pos + 4;
      if (afc == 3) payloadStart += 1 + tsBytes[payloadStart];
      final pktEnd = pos + _tsPacketSize;
      if (payloadStart >= pktEnd) continue;

      final payload = Uint8List.sublistView(tsBytes, payloadStart, pktEnd);
      if (pid == 0x0000) {
        pmtPid ??= _parsePat(payload, pusi);
      } else if (pmtPid != null && pid == pmtPid) {
        final (v, a) = _parsePmt(payload, pusi);
        videoPid ??= v;
        audioPid ??= a;
      } else if (videoPid != null && pid == videoPid) {
        if (pusi) {
          flushVideoPes();
          final pes = _parsePesHeader(payload);
          videoPes.pts = pes.pts;
          videoPes.dts = pes.dts;
          videoPes.builder.add(pes.payload);
        } else {
          videoPes.builder.add(payload);
        }
      } else if (audioPid != null && pid == audioPid) {
        if (pusi) {
          flushAudioPes();
          final pes = _parsePesHeader(payload);
          audioPes.pts = pes.pts;
          audioPes.dts = pes.dts;
          audioPes.builder.add(pes.payload);
        } else {
          audioPes.builder.add(payload);
        }
      }
    }

    flushVideoPes();
    flushAudioPes();

    if (videoSamples.isEmpty || sps == null || pps == null) return null;
    return _buildMp4(
      videoSamples: videoSamples,
      audioSamples: audioSamples,
      sps: sps!,
      pps: pps!,
      audioObjType: audioObjType,
      audioFreqIndex: audioFreqIndex,
      audioChannels: audioChannels,
    );
  }

  static int? _parsePat(Uint8List payload, bool pusi) {
    final i = pusi ? (payload.isEmpty ? -1 : 1 + payload[0]) : 0;
    if (i < 0 || i + 12 > payload.length || payload[i] != 0x00) return null;
    final sectionLen = ((payload[i + 1] & 0x0F) << 8) | payload[i + 2];
    final end = (i + 3 + sectionLen - 4).clamp(0, payload.length);
    for (var j = i + 8; j + 4 <= end; j += 4) {
      if (((payload[j] << 8) | payload[j + 1]) != 0) {
        return ((payload[j + 2] & 0x1F) << 8) | payload[j + 3];
      }
    }
    return null;
  }

  static (int?, int?) _parsePmt(Uint8List payload, bool pusi) {
    final i = pusi ? (payload.isEmpty ? -1 : 1 + payload[0]) : 0;
    if (i < 0 || i + 12 > payload.length || payload[i] != 0x02) return (null, null);
    final sectionLen = ((payload[i + 1] & 0x0F) << 8) | payload[i + 2];
    final progInfoLen = ((payload[i + 10] & 0x0F) << 8) | payload[i + 11];
    final end = (i + 3 + sectionLen - 4).clamp(0, payload.length);
    int? videoPid;
    int? audioPid;
    for (var j = i + 12 + progInfoLen; j + 5 <= end;) {
      final type = payload[j];
      final elemPid = ((payload[j + 1] & 0x1F) << 8) | payload[j + 2];
      final esInfoLen = ((payload[j + 3] & 0x0F) << 8) | payload[j + 4];
      if (type == 0x1B) {
        videoPid ??= elemPid;
      } else if (type == 0x0F || type == 0x11) {
        audioPid ??= elemPid;
      }
      j += 5 + esInfoLen;
    }
    return (videoPid, audioPid);
  }

  static ({int? pts, int? dts, Uint8List payload}) _parsePesHeader(Uint8List data) {
    if (data.length < 9 || data[0] != 0 || data[1] != 0 || data[2] != 1) {
      return (pts: null, dts: null, payload: data);
    }
    final flags = data[7];
    final payloadStart = 9 + data[8];
    if (payloadStart > data.length) {
      return (pts: null, dts: null, payload: Uint8List(0));
    }
    int? pts;
    int? dts;
    if ((flags & 0x80) != 0 && data.length >= 14) {
      pts = _readPts(data, 9);
      if ((flags & 0x40) != 0 && data.length >= 19) dts = _readPts(data, 14);
    }
    return (pts: pts, dts: dts ?? pts, payload: Uint8List.sublistView(data, payloadStart));
  }

  static int _readPts(Uint8List d, int p) =>
      ((d[p] & 0x0E) << 29) |
      (d[p + 1] << 22) |
      ((d[p + 2] & 0xFE) << 14) |
      (d[p + 3] << 7) |
      ((d[p + 4] & 0xFE) >> 1);

  /// Fast Boyer-Moore-Horspool-inspired Annex-B start code splitter.
  static List<Uint8List> _splitAnnexBNalus(Uint8List data) {
    final nalus = <Uint8List>[];
    final len = data.length;
    var i = 0;
    var naluStart = -1;

    while (i + 2 < len) {
      final b2 = data[i + 2];
      if (b2 > 1) {
        i += 3;
        continue;
      }
      if (data[i] == 0 && data[i + 1] == 0) {
        var scLen = 0;
        if (b2 == 1) {
          scLen = 3;
        } else if (b2 == 0 && i + 3 < len && data[i + 3] == 1) {
          scLen = 4;
        }
        if (scLen > 0) {
          if (naluStart >= 0 && i > naluStart) {
            nalus.add(Uint8List.sublistView(data, naluStart, i));
          }
          i += scLen;
          naluStart = i;
          continue;
        }
      }
      i++;
    }
    if (naluStart >= 0 && naluStart < len) {
      nalus.add(Uint8List.sublistView(data, naluStart));
    }
    return nalus;
  }

  /// Parses display width and height from an H.264 SPS NALU (including NAL header).
  static (int width, int height)? parseSpsDimensions(Uint8List sps) {
    if (sps.length < 4) return null;
    try {
      final rbsp = Uint8List(sps.length - 1);
      var rbspLen = 0;
      var zeros = 0;
      for (var i = 1; i < sps.length; i++) {
        final b = sps[i];
        if (zeros == 2 && b == 0x03) {
          zeros = 0;
          continue;
        }
        zeros = b == 0 ? zeros + 1 : 0;
        rbsp[rbspLen++] = b;
      }
      if (rbspLen < 3) return null;

      final r = _BitReader(rbsp, rbspLen);
      final profileIdc = r.readBits(8);
      r.readBits(16); // constraint flags + level_idc
      r.readUe(); // seq_parameter_set_id

      var chromaFormatIdc = 1;
      var separateColourPlaneFlag = 0;
      if (_highProfileIdcs.contains(profileIdc)) {
        chromaFormatIdc = r.readUe();
        if (chromaFormatIdc > 3) return null;
        if (chromaFormatIdc == 3) separateColourPlaneFlag = r.readBits(1);
        r.readUe();
        r.readUe();
        r.readBits(1);
        if (r.readBits(1) == 1) {
          final limit = chromaFormatIdc != 3 ? 8 : 12;
          for (var i = 0; i < limit; i++) {
            if (r.readBits(1) == 1) {
              var lastScale = 8;
              var nextScale = 8;
              for (var j = 0, sz = i < 6 ? 16 : 64; j < sz; j++) {
                if (nextScale != 0) nextScale = (lastScale + r.readSe() + 256) & 0xFF;
                if (nextScale != 0) lastScale = nextScale;
              }
            }
          }
        }
      }

      r.readUe(); // log2_max_frame_num_minus4
      final pocType = r.readUe();
      if (pocType == 0) {
        r.readUe();
      } else if (pocType == 1) {
        r.readBits(1);
        r.readSe();
        r.readSe();
        final numRef = r.readUe();
        if (numRef > 255) return null;
        for (var i = 0; i < numRef; i++) {
          r.readSe();
        }
      }

      r.readUe();
      r.readBits(1);
      final picWidthInMbsMinus1 = r.readUe();
      final picHeightInMapUnitsMinus1 = r.readUe();
      final frameMbsOnlyFlag = r.readBits(1);
      if (frameMbsOnlyFlag == 0) r.readBits(1);
      r.readBits(1);

      var cropL = 0, cropR = 0, cropT = 0, cropB = 0;
      if (r.readBits(1) == 1) {
        cropL = r.readUe();
        cropR = r.readUe();
        cropT = r.readUe();
        cropB = r.readUe();
      }

      final chromaArrayType = separateColourPlaneFlag == 0 ? chromaFormatIdc : 0;
      final cropUnitX = chromaArrayType == 0 ? 1 : ((chromaFormatIdc == 1 || chromaFormatIdc == 2) ? 2 : 1);
      final cropUnitY = (chromaArrayType == 0 ? 1 : (chromaFormatIdc == 1 ? 2 : 1)) * (2 - frameMbsOnlyFlag);

      final width = (picWidthInMbsMinus1 + 1) * 16 - cropUnitX * (cropL + cropR);
      final height = (2 - frameMbsOnlyFlag) * (picHeightInMapUnitsMinus1 + 1) * 16 - cropUnitY * (cropT + cropB);
      if (width > 0 && height > 0 && width <= 65535 && height <= 65535) {
        return (width, height);
      }
      return null;
    } catch (_) {
      return null;
    }
  }

  static int _ptsDelta(int prev, int next, int defaultDelta) {
    final raw = (next - prev) & _ptsMask;
    // Treat wraparound deltas > half the 33-bit range as non-monotonic
    return (raw > 0 && raw < (1 << 32)) ? raw : defaultDelta;
  }

  static Uint8List _buildMp4({
    required List<_MediaSample> videoSamples,
    required List<_MediaSample> audioSamples,
    required Uint8List sps,
    required Uint8List pps,
    required int audioObjType,
    required int audioFreqIndex,
    required int audioChannels,
  }) {
    const ftypSize = 32;
    var mdatPayloadLen = 0;
    final videoOffsets = Int64List(videoSamples.length);
    for (var i = 0; i < videoSamples.length; i++) {
      videoOffsets[i] = mdatPayloadLen;
      mdatPayloadLen += videoSamples[i].data.length;
    }
    final audioOffsets = Int64List(audioSamples.length);
    for (var i = 0; i < audioSamples.length; i++) {
      audioOffsets[i] = mdatPayloadLen;
      mdatPayloadLen += audioSamples[i].data.length;
    }

    // ISO BMFF 64-bit largesize box header when mdat exceeds 4 GiB - 8
    final useLargeMdat = mdatPayloadLen + 8 > _maxU32;
    final mdatHeaderSize = useLargeMdat ? 16 : 8;
    final mdatBaseOffset = ftypSize + mdatHeaderSize;

    final videoDuration = _computeTrackDuration(videoSamples, 3000);
    final audioSampleRate = audioFreqIndex < _aacSampleRates.length
        ? _aacSampleRates[audioFreqIndex]
        : 44100;
    final (width, height) = parseSpsDimensions(sps) ?? (1920, 1080);

    final mvhd = _buildMvhd(timescale: 90000, duration: videoDuration);
    final vTrak = _buildVideoTrak(
      timescale: 90000,
      duration: videoDuration,
      width: width,
      height: height,
      sps: sps,
      pps: pps,
      samples: videoSamples,
      baseOffset: mdatBaseOffset,
      relOffsets: videoOffsets,
    );
    final aTrak = audioSamples.isNotEmpty
        ? _buildAudioTrak(
            timescale: audioSampleRate,
            duration: audioSamples.length * 1024,
            movieDuration: videoDuration,
            samples: audioSamples,
            baseOffset: mdatBaseOffset,
            relOffsets: audioOffsets,
            objType: audioObjType,
            freqIndex: audioFreqIndex,
            channels: audioChannels,
          )
        : null;

    final moovSize = 8 + mvhd.length + vTrak.length + (aTrak?.length ?? 0);
    final totalSize = ftypSize + mdatHeaderSize + mdatPayloadLen + moovSize;

    // Single-pass final allocation: copy each sample directly to its final slot!
    final out = _Mp4Buf(totalSize);

    // ftyp (32 bytes)
    out.boxHeader('ftyp', ftypSize);
    out.ascii('isom');
    out.u32(0x00000200);
    out.ascii('isomiso2avc1mp41');

    // mdat header + direct sample payloads
    if (useLargeMdat) {
      out.u32(1);
      out.ascii('mdat');
      out.u64(mdatHeaderSize + mdatPayloadLen);
    } else {
      out.boxHeader('mdat', mdatHeaderSize + mdatPayloadLen);
    }
    for (var i = 0; i < videoSamples.length; i++) {
      out.raw(videoSamples[i].data);
    }
    for (var i = 0; i < audioSamples.length; i++) {
      out.raw(audioSamples[i].data);
    }

    // moov
    out.boxHeader('moov', moovSize);
    out.raw(mvhd);
    out.raw(vTrak);
    if (aTrak != null) out.raw(aTrak);
    return out.bytes;
  }

  static int _computeTrackDuration(List<_MediaSample> samples, int defaultDelta) {
    if (samples.length <= 1) return defaultDelta;
    var total = 0;
    for (var i = 0; i < samples.length - 1; i++) {
      total += _ptsDelta(samples[i].dts, samples[i + 1].dts, defaultDelta);
    }
    return total + defaultDelta;
  }

  static Uint8List _buildMvhd({required int timescale, required int duration}) {
    final b = _Mp4Buf(108);
    b.boxHeader('mvhd', 108);
    b.zero(12); // version/flags + creation + mod
    b.u32(timescale);
    b.u32(duration);
    b.u32(0x00010000);
    b.u16(0x0100);
    b.zero(10);
    b.unityMatrix();
    b.zero(24);
    b.u32(3);
    return b.bytes;
  }

  static Uint8List _buildTkhd({
    required int trackId,
    required int duration,
    required int width,
    required int height,
    required bool isAudio,
  }) {
    final b = _Mp4Buf(92);
    b.boxHeader('tkhd', 92);
    b.u32(3); // flags: enabled + in_movie
    b.zero(8);
    b.u32(trackId);
    b.u32(0);
    b.u32(duration);
    b.zero(12);
    b.u16(isAudio ? 0x0100 : 0);
    b.u16(0);
    b.unityMatrix();
    b.u32(width << 16);
    b.u32(height << 16);
    return b.bytes;
  }

  static Uint8List _buildMdhd(int timescale, int duration) {
    final b = _Mp4Buf(32);
    b.boxHeader('mdhd', 32);
    b.zero(12);
    b.u32(timescale);
    b.u32(duration);
    b.u32(0x55C40000); // 'und'
    return b.bytes;
  }

  static Uint8List _buildHdlr(String type, String name) {
    final size = 33 + name.length;
    final b = _Mp4Buf(size);
    b.boxHeader('hdlr', size);
    b.zero(8);
    b.ascii(type);
    b.zero(12);
    b.ascii(name);
    b.u8(0);
    return b.bytes;
  }

  static Uint8List _buildDinf() {
    final b = _Mp4Buf(36);
    b.boxHeader('dinf', 36);
    b.boxHeader('dref', 28);
    b.u32(0);
    b.u32(1);
    b.boxHeader('url ', 12);
    b.u32(1);
    return b.bytes;
  }

  static Uint8List _buildStscOnePerChunk() {
    final b = _Mp4Buf(28);
    b.boxHeader('stsc', 28);
    b.u32(0);
    b.u32(1);
    b.u32(1);
    b.u32(1);
    b.u32(1);
    return b.bytes;
  }

  static Uint8List _buildStsz(List<_MediaSample> samples) {
    final size = 20 + samples.length * 4;
    final b = _Mp4Buf(size);
    b.boxHeader('stsz', size);
    b.u32(0);
    b.u32(0);
    b.u32(samples.length);
    for (var i = 0; i < samples.length; i++) {
      b.u32(samples[i].data.length);
    }
    return b.bytes;
  }

  static Uint8List _buildCo64(int baseOffset, Int64List relOffsets) {
    final size = 16 + relOffsets.length * 8;
    final b = _Mp4Buf(size);
    b.boxHeader('co64', size);
    b.u32(0);
    b.u32(relOffsets.length);
    for (var i = 0; i < relOffsets.length; i++) {
      b.u64(baseOffset + relOffsets[i]);
    }
    return b.bytes;
  }

  static Uint8List _buildStts(List<_MediaSample> samples, int defaultDelta) {
    final counts = <int>[];
    final deltas = <int>[];
    for (var i = 0; i < samples.length; i++) {
      final d = (i + 1 < samples.length)
          ? _ptsDelta(samples[i].dts, samples[i + 1].dts, defaultDelta)
          : defaultDelta;
      if (deltas.isNotEmpty && deltas.last == d) {
        counts[counts.length - 1]++;
      } else {
        counts.add(1);
        deltas.add(d);
      }
    }
    final size = 16 + counts.length * 8;
    final b = _Mp4Buf(size);
    b.boxHeader('stts', size);
    b.u32(0);
    b.u32(counts.length);
    for (var i = 0; i < counts.length; i++) {
      b.u32(counts[i]);
      b.u32(deltas[i]);
    }
    return b.bytes;
  }

  static Uint8List _buildStss(List<_MediaSample> samples) {
    final keys = <int>[];
    for (var i = 0; i < samples.length; i++) {
      if (samples[i].isKeyFrame) keys.add(i + 1);
    }
    if (keys.isEmpty) keys.add(1);
    final size = 16 + keys.length * 4;
    final b = _Mp4Buf(size);
    b.boxHeader('stss', size);
    b.u32(0);
    b.u32(keys.length);
    for (var i = 0; i < keys.length; i++) {
      b.u32(keys[i]);
    }
    return b.bytes;
  }

  static Uint8List _wrapBox(String type, List<Uint8List> children) {
    var size = 8;
    for (var i = 0; i < children.length; i++) {
      size += children[i].length;
    }
    final b = _Mp4Buf(size);
    b.boxHeader(type, size);
    for (var i = 0; i < children.length; i++) {
      b.raw(children[i]);
    }
    return b.bytes;
  }

  static Uint8List _buildVideoTrak({
    required int timescale,
    required int duration,
    required int width,
    required int height,
    required Uint8List sps,
    required Uint8List pps,
    required List<_MediaSample> samples,
    required int baseOffset,
    required Int64List relOffsets,
  }) {
    final avccSize = 8 + 11 + sps.length + pps.length;
    final avc1Size = 8 + 78 + avccSize;
    final stsdSize = 16 + avc1Size;
    final stsd = _Mp4Buf(stsdSize);
    stsd.boxHeader('stsd', stsdSize);
    stsd.u32(0);
    stsd.u32(1);
    stsd.boxHeader('avc1', avc1Size);
    stsd.zero(6);
    stsd.u16(1);
    stsd.zero(16);
    stsd.u16(width);
    stsd.u16(height);
    stsd.u32(0x00480000);
    stsd.u32(0x00480000);
    stsd.u32(0);
    stsd.u16(1);
    stsd.zero(32);
    stsd.u16(0x0018);
    stsd.u16(0xFFFF);
    stsd.boxHeader('avcC', avccSize);
    stsd.u8(1);
    stsd.u8(sps.length > 1 ? sps[1] : 0x64);
    stsd.u8(sps.length > 2 ? sps[2] : 0x00);
    stsd.u8(sps.length > 3 ? sps[3] : 0x1F);
    stsd.u8(0xFF);
    stsd.u8(0xE1);
    stsd.u16(sps.length);
    stsd.raw(sps);
    stsd.u8(1);
    stsd.u16(pps.length);
    stsd.raw(pps);

    final vmhd = _Mp4Buf(20)
      ..boxHeader('vmhd', 20)
      ..u32(1)
      ..zero(8);
    final stbl = _wrapBox('stbl', <Uint8List>[
      stsd.bytes,
      _buildStts(samples, 3000),
      _buildStss(samples),
      _buildStscOnePerChunk(),
      _buildStsz(samples),
      _buildCo64(baseOffset, relOffsets),
    ]);
    final minf = _wrapBox('minf', <Uint8List>[vmhd.bytes, _buildDinf(), stbl]);
    final mdia = _wrapBox('mdia', <Uint8List>[
      _buildMdhd(timescale, duration),
      _buildHdlr('vide', 'VideoHandler'),
      minf,
    ]);
    return _wrapBox('trak', <Uint8List>[
      _buildTkhd(trackId: 1, duration: duration, width: width, height: height, isAudio: false),
      mdia,
    ]);
  }

  static Uint8List _buildAudioTrak({
    required int timescale,
    required int duration,
    required int movieDuration,
    required List<_MediaSample> samples,
    required int baseOffset,
    required Int64List relOffsets,
    required int objType,
    required int freqIndex,
    required int channels,
  }) {
    final asc1 = ((objType & 0x1F) << 3) | ((freqIndex >> 1) & 0x07);
    final asc2 = ((freqIndex & 0x01) << 7) | ((channels & 0x0F) << 3);

    const esdsSize = 39;
    const mp4aSize = 8 + 28 + esdsSize;
    const stsdSize = 16 + mp4aSize;
    final stsd = _Mp4Buf(stsdSize);
    stsd.boxHeader('stsd', stsdSize);
    stsd.u32(0);
    stsd.u32(1);
    stsd.boxHeader('mp4a', mp4aSize);
    stsd.zero(6);
    stsd.u16(1);
    stsd.zero(8);
    stsd.u16(channels);
    stsd.u16(16);
    stsd.zero(4);
    stsd.u32(timescale << 16);
    stsd.boxHeader('esds', esdsSize);
    stsd.u32(0);
    stsd.raw(Uint8List.fromList(<int>[
      0x03, 25, 0x00, 0x02, 0x00,
      0x04, 17, 0x40, 0x15, 0x00, 0x00, 0x00,
      0x00, 0x01, 0xF4, 0x00, 0x00, 0x01, 0xF4, 0x00,
      0x05, 2, asc1, asc2,
      0x06, 1, 0x02,
    ]));

    final stts = _Mp4Buf(24)
      ..boxHeader('stts', 24)
      ..u32(0)
      ..u32(1)
      ..u32(samples.length)
      ..u32(1024);
    final smhd = _Mp4Buf(16)
      ..boxHeader('smhd', 16)
      ..zero(8);
    final stbl = _wrapBox('stbl', <Uint8List>[
      stsd.bytes,
      stts.bytes,
      _buildStscOnePerChunk(),
      _buildStsz(samples),
      _buildCo64(baseOffset, relOffsets),
    ]);
    final minf = _wrapBox('minf', <Uint8List>[smhd.bytes, _buildDinf(), stbl]);
    final mdia = _wrapBox('mdia', <Uint8List>[
      _buildMdhd(timescale, duration),
      _buildHdlr('soun', 'SoundHandler'),
      minf,
    ]);
    return _wrapBox('trak', <Uint8List>[
      _buildTkhd(trackId: 2, duration: movieDuration, width: 0, height: 0, isAudio: true),
      mdia,
    ]);
  }
}

class _BitReader {
  _BitReader(this._bytes, this._length);
  final Uint8List _bytes;
  final int _length;
  int _byteOffset = 0;
  int _bitOffset = 0;

  int readBits(int count) {
    var result = 0;
    for (var i = 0; i < count; i++) {
      if (_byteOffset >= _length) throw const FormatException('Unexpected end of SPS RBSP');
      result = (result << 1) | ((_bytes[_byteOffset] >> (7 - _bitOffset)) & 1);
      if (++_bitOffset == 8) {
        _bitOffset = 0;
        _byteOffset++;
      }
    }
    return result;
  }

  int readUe() {
    var zeros = 0;
    while (readBits(1) == 0) {
      if (++zeros > 31) throw const FormatException('Exp-Golomb overflow');
    }
    return zeros == 0 ? 0 : ((1 << zeros) - 1) + readBits(zeros);
  }

  int readSe() {
    final ue = readUe();
    return ue == 0 ? 0 : ((ue & 1) == 1 ? 1 : -1) * ((ue + 1) >> 1);
  }
}
