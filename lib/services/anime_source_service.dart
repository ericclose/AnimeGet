import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:html/parser.dart' as html_parser;

import '../models/anime_models.dart';
import 'http_client.dart';

class PlaylistFetchResult {
  const PlaylistFetchResult({required this.text, required this.finalUri});
  final String text;
  final Uri finalUri;
}

class ParsedResolutions {
  const ParsedResolutions({required this.resolutions, this.cachedText, this.finalUri});
  final List<ResolutionOption> resolutions;
  final String? cachedText;
  final Uri? finalUri;
}

class AnimeSourceService {
  AnimeSourceService(this._dio);

  final Dio _dio;

  static const List<int> _acgbibiXorKey = <int>[
    0x4e, 0x3f, 0xa9, 0xc2, 0x12, 0x7d, 0x88, 0xef,
    0x55, 0xaa, 0x0b, 0xcd, 0xde, 0xad, 0xbe, 0xef,
  ];
  static final RegExp _epNumRegex = RegExp(r'/play/\d+/(\d+)\.html');
  static final RegExp _urlJsonRegex = RegExp(r'"url"\s*:\s*"([^"]+)"');
  static final RegExp _nameJsonRegex = RegExp(r'"vod_name"\s*:\s*"([^"]+)"');
  static final RegExp _picJsonRegex = RegExp(r'"vod_pic"\s*:\s*"([^"]+)"');
  static final RegExp _nidJsonRegex = RegExp(r'"nid"\s*:\s*(\d+)');
  static final RegExp _resRegex = RegExp(r'RESOLUTION=(\d+)x(\d+)');

  String _generateVerifyToken() {
    final bytes = utf8.encode(DateTime.now().millisecondsSinceEpoch.toString());
    final out = Uint8List(bytes.length);
    for (var i = 0; i < bytes.length; i++) {
      out[i] = bytes[i] ^ _acgbibiXorKey[i & 15];
    }
    return base64Encode(out);
  }

  Future<void> _bypassAcgbibiSecurityIfNeeded() async {
    try {
      await _dio.post<String>(
        'https://www.acgbibi.com/index.php/ajax/verify_check?type=search',
        data: 'i=${Uri.encodeQueryComponent(_generateVerifyToken())}',
        options: Options(
          contentType: 'application/x-www-form-urlencoded; charset=UTF-8',
          responseType: ResponseType.plain,
          headers: const <String, dynamic>{
            'User-Agent': AppHttpClient.chromeUserAgent,
            'Referer': 'https://www.acgbibi.com/',
          },
        ),
      );
    } catch (_) {}
  }

  Future<List<int>> fetchBytes(String url, {required SearchSource source, int retries = 3}) async {
    Object? lastError;
    for (var attempt = 0; attempt < retries; attempt++) {
      try {
        final response = await _dio.get<List<int>>(
          url,
          options: Options(
            responseType: ResponseType.bytes,
            headers: <String, dynamic>{
              'User-Agent': AppHttpClient.safariUserAgent,
              'Referer': '${source.baseUrl}/',
            },
          ),
        );
        if (response.data != null) return response.data!;
      } catch (e) {
        lastError = e;
        if (attempt < retries - 1) await Future<void>.delayed(const Duration(milliseconds: 600));
      }
    }
    throw lastError ?? Exception('请求失败: $url');
  }

  Future<String> fetchHtml(String url, {required SearchSource source}) async {
    var html = utf8.decode(await fetchBytes(url, source: source), allowMalformed: true);
    if (source == SearchSource.acgbibi && html.contains('系统安全验证')) {
      await _bypassAcgbibiSecurityIfNeeded();
      html = utf8.decode(await fetchBytes(url, source: source), allowMalformed: true);
    }
    return html;
  }

  Future<List<Cartoon>> search(String query, SearchSource source) async {
    final trimmed = query.trim();
    if (trimmed.isEmpty || trimmed.startsWith('http://') || trimmed.startsWith('https://')) {
      return <Cartoon>[];
    }
    final encoded = Uri.encodeComponent(trimmed);
    return switch (source) {
      SearchSource.acgbibi => parseSearchResultsAcgbibi(
          await fetchHtml('${source.baseUrl}/search/$encoded-------------.html', source: source),
        ),
      SearchSource.kvms4 => parseSearchResults4Kvms(
          await fetchHtml('${source.baseUrl}/search?q=$encoded', source: source),
        ),
    };
  }

  Future<List<Episode>> fetchEpisodes(Cartoon cartoon) async {
    final detailUrl =
        cartoon.link.startsWith('/') ? '${cartoon.source.baseUrl}${cartoon.link}' : cartoon.link;
    final html = await fetchHtml(detailUrl, source: cartoon.source);
    return switch (cartoon.source) {
      SearchSource.acgbibi => parseEpisodesAcgbibi(html),
      SearchSource.kvms4 => parseEpisodes4Kvms(html),
    };
  }

  String extractTargetUrlToResolve({
    required String html,
    required String playUrlStr,
    required SearchSource source,
  }) =>
      source == SearchSource.acgbibi ? extractAcgbibiIframeUrl(html, playUrlStr) : playUrlStr;

  List<Cartoon> parseSearchResults4Kvms(String html) {
    final cartoons = <Cartoon>[];
    for (final item in html_parser.parse(html).querySelectorAll('div.group')) {
      final a = item.querySelector('a[href^="/play/"]');
      if (a == null) continue;
      final link = a.attributes['href']?.trim() ?? '';
      final title = a.querySelector('h3')?.text.trim() ?? '';
      if (title.isNotEmpty && link.isNotEmpty) {
        cartoons.add(Cartoon(id: 'kvms4_$link', title: title, link: link, source: SearchSource.kvms4));
      }
    }
    return cartoons;
  }

  List<Episode> parseEpisodes4Kvms(String html) {
    final episodes = <Episode>[];
    final seen = <String>{};
    var epCounter = 1;
    for (final link in html_parser.parse(html).querySelectorAll('a.episode-link')) {
      final href = link.attributes['href']?.trim() ?? '';
      if (href.isEmpty || !seen.add(href)) continue;
      var title = (link.querySelector('span')?.text ?? link.text).replaceAll('\n', '').trim();
      if (title.isEmpty) title = '$epCounter';
      episodes.add(Episode(id: 'kvms4_ep_${epCounter}_$href', epNum: epCounter, title: title, href: href));
      epCounter++;
    }
    return episodes;
  }

  List<Cartoon> parseSearchResultsAcgbibi(String html) {
    final cartoons = <Cartoon>[];
    final seen = <String>{};
    for (final a in html_parser.parse(html).querySelectorAll('h4.title a')) {
      final title = a.text.trim();
      final href = a.attributes['href']?.trim() ?? '';
      if (title.isEmpty || href.isEmpty || !seen.add(href)) continue;
      cartoons.add(Cartoon(id: 'acgbibi_$href', title: title, link: href, source: SearchSource.acgbibi));
    }
    return cartoons;
  }

  List<Episode> parseEpisodesAcgbibi(String html) {
    final doc = html_parser.parse(html);
    var links = doc.querySelector('#playlist1')?.querySelectorAll('a[href*="/play/"]') ?? [];
    if (links.isEmpty) links = doc.querySelectorAll('a[href*="/play/1/"]');
    if (links.isEmpty) {
      links = doc.querySelectorAll('a[href*="/play/"]').where((l) {
        final t = l.text.trim();
        return t.isNotEmpty && t != '立即播放';
      }).toList();
    }

    final episodes = <Episode>[];
    final seen = <String>{};
    var epCounter = 1;
    for (final link in links) {
      final href = link.attributes['href']?.trim() ?? '';
      if (href.isEmpty || !seen.add(href)) continue;
      var title = link.text.trim();
      if (title.isEmpty || title == '立即播放') continue;
      if (int.tryParse(title) != null) {
        title = '第$title集';
      } else if (title.endsWith('集') && !title.startsWith('第')) {
        title = '第$title';
      }
      final epNum = int.tryParse(_epNumRegex.firstMatch(href)?.group(1) ?? '') ?? epCounter;
      episodes.add(
        Episode(
          id: 'acgbibi_ep_${epNum}_$href',
          epNum: epNum,
          title: title,
          href: href,
          seasonTitle: '精品',
        ),
      );
      epCounter++;
    }
    return episodes;
  }

  String _decodeJsonString(String raw) {
    try {
      return jsonDecode('"$raw"') as String;
    } catch (_) {
      return raw;
    }
  }

  String extractAcgbibiIframeUrl(String html, String playUrlStr) {
    var playerToken = '';
    var picUrl = '';
    var animeName = '';
    var nid = '1';

    final startIdx = html.indexOf('player_aaaa');
    if (startIdx >= 0) {
      final endIdx = html.indexOf('</script>', startIdx);
      final script = endIdx >= 0 ? html.substring(startIdx, endIdx) : html.substring(startIdx);

      final urlRaw = _urlJsonRegex.firstMatch(script)?.group(1);
      if (urlRaw != null) {
        try {
          playerToken = Uri.decodeComponent(urlRaw);
        } catch (_) {
          playerToken = urlRaw;
        }
      }
      final nameRaw = _nameJsonRegex.firstMatch(script)?.group(1);
      if (nameRaw != null) animeName = _decodeJsonString(nameRaw);
      final picRaw = _picJsonRegex.firstMatch(script)?.group(1);
      if (picRaw != null) picUrl = _decodeJsonString(picRaw).replaceAll(r'\/', '/');
      nid = _nidJsonRegex.firstMatch(script)?.group(1) ?? nid;
    }
    if (nid == '1') nid = _epNumRegex.firstMatch(playUrlStr)?.group(1) ?? nid;
    if (playerToken.isEmpty) return playUrlStr;

    return 'https://art.v2player.top:8989/player/?url=$playerToken'
        '&dmid=&next=&name=${Uri.encodeQueryComponent(animeName)}&nid=$nid'
        '&ph=https://as.cfhls.top/&h=https://www.acgbibi.com&pic=${Uri.encodeQueryComponent(picUrl)}';
  }

  Future<PlaylistFetchResult> fetchPlaylistText(Uri url, {required String initialReferer}) async {
    final referers = <String>[
      initialReferer,
      if (initialReferer.isNotEmpty) '',
      if (url.host.isNotEmpty && 'https://${url.host}/' != initialReferer) 'https://${url.host}/',
    ];
    int? lastStatus;
    String? geoHint;
    Object? lastErr;

    for (final ref in referers) {
      try {
        final res = await _dio.get<List<int>>(
          url.toString(),
          options: Options(
            responseType: ResponseType.bytes,
            receiveTimeout: const Duration(seconds: 10),
            headers: <String, dynamic>{
              'User-Agent': AppHttpClient.chromeUserAgent,
              if (ref.isNotEmpty) 'Referer': ref,
            },
          ),
        );
        final status = res.statusCode ?? 200;
        final text = utf8.decode(res.data ?? const <int>[], allowMalformed: true);
        if (text.contains('海外无法访问') || text.contains('中国大陆')) geoHint = '海外无法访问';
        if (status == 200) {
          if (text.contains('#EXTM3U') || text.contains('#EXTINF') || text.contains('#EXT-X-')) {
            return PlaylistFetchResult(text: text, finalUri: res.realUri);
          }
          if (text.contains('<html') || text.contains('<!DOCTYPE')) {
            lastStatus = 200;
            continue;
          }
          if (text.trim().isNotEmpty) return PlaylistFetchResult(text: text, finalUri: res.realUri);
        } else {
          lastStatus = status;
        }
      } catch (e) {
        lastErr = e;
      }
    }

    if (geoHint != null) throw Exception('播放列表下载失败: 视频源限制仅限中国大陆 IP 访问。请检查代理或网络环境后重试。');
    if (lastStatus == 403) throw Exception('播放列表下载失败 (HTTP 403): 防盗链或访问被拒绝');
    if (lastStatus == 404) throw Exception('播放列表下载失败 (HTTP 404): 资源链接不存在或已失效');
    if (lastStatus != null) throw Exception('播放列表下载失败 (HTTP $lastStatus)');
    if (lastErr != null) throw Exception('播放列表下载失败: $lastErr');
    throw Exception('播放列表下载失败: 未能获取有效的播放列表');
  }

  /// Parses `#EXT-X-STREAM-INF` variants sorted by height descending.
  static List<ResolutionOption> parseMasterVariants(String text, Uri baseUri) {
    final options = <ResolutionOption>[];
    final lines = const LineSplitter().convert(text);
    for (var i = 0; i < lines.length; i++) {
      final line = lines[i].trim();
      if (!line.startsWith('#EXT-X-STREAM-INF')) continue;
      final m = _resRegex.firstMatch(line);
      final width = int.tryParse(m?.group(1) ?? '') ?? 0;
      final height = int.tryParse(m?.group(2) ?? '') ?? 0;
      var j = i + 1;
      while (j < lines.length && lines[j].trim().isEmpty) {
        j++;
      }
      if (j < lines.length) {
        final label = height == 2160 ? '4K' : (height == 1440 ? '2K/1440P' : '${height}P');
        options.add(
          ResolutionOption(
            width: width,
            height: height,
            label: label,
            url: baseUri.resolve(lines[j].trim()).toString(),
          ),
        );
      }
    }
    options.sort((a, b) => b.height.compareTo(a.height));
    return options;
  }

  Future<ParsedResolutions> parseResolutions({
    required String masterUrl,
    required String referer,
  }) async {
    final uri = Uri.tryParse(masterUrl);
    if (uri == null) return const ParsedResolutions(resolutions: <ResolutionOption>[]);
    try {
      final res = await fetchPlaylistText(uri, initialReferer: referer);
      if (!res.text.contains('#EXT-X-STREAM-INF')) {
        return ParsedResolutions(
          resolutions: <ResolutionOption>[
            ResolutionOption(width: 0, height: 0, label: '原画', url: masterUrl),
          ],
          cachedText: res.text,
          finalUri: res.finalUri,
        );
      }
      return ParsedResolutions(
        resolutions: parseMasterVariants(res.text, res.finalUri),
        cachedText: res.text,
        finalUri: res.finalUri,
      );
    } catch (_) {
      return const ParsedResolutions(resolutions: <ResolutionOption>[]);
    }
  }

  Future<List<Uri>> parseSegmentUrls({
    required String playlistUrlStr,
    required String referer,
    String? cachedText,
    Uri? cachedFinalUri,
    int depth = 0,
  }) async {
    if (depth >= 4) throw Exception('播放列表嵌套层级过多');
    final playlistUri = Uri.tryParse(playlistUrlStr);
    if (playlistUri == null) throw Exception('播放列表 URL 无效: $playlistUrlStr');

    final (text, finalUri) = (cachedText != null && cachedFinalUri != null)
        ? (cachedText, cachedFinalUri)
        : await fetchPlaylistText(playlistUri, initialReferer: referer).then((r) => (r.text, r.finalUri));

    if (text.contains('#EXT-X-STREAM-INF')) {
      final variants = parseMasterVariants(text, finalUri);
      if (variants.isNotEmpty) {
        return parseSegmentUrls(
          playlistUrlStr: variants.first.url,
          referer: referer,
          depth: depth + 1,
        );
      }
    }

    final segmentUrls = <Uri>[];
    for (final rawLine in const LineSplitter().convert(text)) {
      final trimmed = rawLine.trim();
      if (trimmed.isEmpty || trimmed.startsWith('#')) continue;
      segmentUrls.add(finalUri.resolve(trimmed));
    }
    if (segmentUrls.isEmpty) throw Exception('未在播放列表中找到任何分片');
    return segmentUrls;
  }
}
