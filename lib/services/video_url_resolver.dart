import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:encrypt/encrypt.dart' as encrypt;
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:html/parser.dart' as html_parser;

import '../models/anime_models.dart';
import 'http_client.dart';

class _CachedUrl {
  const _CachedUrl(this.url, this.timestamp);
  final String url;
  final DateTime timestamp;
}

/// Video URL resolver combining fast HTTP/AES extraction with HeadlessInAppWebView JS Hook fallback.
class VideoUrlResolver {
  VideoUrlResolver(this._dio);

  final Dio _dio;
  final Map<String, _CachedUrl> _resolvedCache = <String, _CachedUrl>{};

  static final encrypt.Key _v2PlayerKey = encrypt.Key.fromUtf8('ABABEF777999CCCD');
  static final encrypt.Encrypter _v2Encrypter = encrypt.Encrypter(
    encrypt.AES(_v2PlayerKey, mode: encrypt.AESMode.cbc, padding: 'PKCS7'),
  );
  static final RegExp _playDataRegex =
      RegExp(r'''playData\s*\(\s*['"]([^'"]+)['"]\s*,\s*['"]([^'"]+)['"]\s*\)''');
  static final RegExp _playerUrlRegex = RegExp(r'"url"\s*:\s*"([^"]+)"');
  static final RegExp _mediaUrlRegex = RegExp(
    r'''https?://[^\s"'<>\\]+\.(?:m3u8|mp4|flv|mkv|webm|m4v)(?:\?[^\s"'<>\\]*)?''',
    caseSensitive: false,
  );
  static final RegExp _hlsLoadSourceRegex =
      RegExp(r'''loadSource\s*\(\s*['"](https?://[^'"]+)['"]\s*\)''', caseSensitive: false);
  static final RegExp _artplayerUrlRegex =
      RegExp(r'''url\s*:\s*['"](https?://[^'"]+)['"]''', caseSensitive: false);

  static const List<String> _blockedExtensions = <String>[
    '.jpg', '.jpeg', '.png', '.gif', '.webp', '.svg', '.ico', '.bmp',
    '.css', '.js', '.html', '.htm', '.json',
  ];

  static const MethodChannel _linuxWebViewChannel = MethodChannel('com.animeget/linux_webview');

  static const String _hookScriptSource = r'''
(function(){
  window.capturedVideoUrl=null;
  function ok(u){
    if(!u||typeof u!=='string'||(!u.startsWith('http://')&&!u.startsWith('https://')))return false;
    var c=u.split('?')[0].toLowerCase();
    if(/\.(jpg|jpeg|png|gif|webp|svg|ico|bmp|css|js|woff|woff2|ttf|eot)$/i.test(c))return false;
    return !/(douyin\.com\/note|bilibili\.com\/read|weibo\.com|\/danm[au]ku|google-analytics|googletagmanager)/.test(c);
  }
  function send(u,s){
    if(!ok(u))return;
    var p=JSON.stringify({url:u,source:s});
    if(window.flutter_inappwebview&&window.flutter_inappwebview.callHandler)window.flutter_inappwebview.callHandler('videoCaptured',p);
    else if(window.webkit&&window.webkit.messageHandlers&&window.webkit.messageHandlers.videoCaptured)window.webkit.messageHandlers.videoCaptured.postMessage(p);
  }
  var d=Object.getOwnPropertyDescriptor(HTMLMediaElement.prototype,'src');
  if(d)Object.defineProperty(HTMLMediaElement.prototype,'src',{get:function(){return d.get.call(this);},set:function(v){if(ok(v))send(v,'HTMLMediaElement.src');d.set.call(this,v);},configurable:true});
  var sa=Element.prototype.setAttribute;
  Element.prototype.setAttribute=function(n,v){if(n==='src'&&v){var t=(this.tagName||'').toLowerCase();if((t==='video'||t==='source')&&ok(v))send(v,'setAttribute');}return sa.apply(this,arguments);};
  function wh(v){if(!v||!v.prototype||v.prototype._h)return v;v.prototype._h=1;var o=v.prototype.loadSource;v.prototype.loadSource=function(s){if(ok(s))send(s,'Hls.loadSource');return o.apply(this,arguments);};return v;}
  var ch=wh(window.Hls);Object.defineProperty(window,'Hls',{get:function(){return ch;},set:function(v){ch=wh(v);},configurable:true});
  function wa(f){if(!f||f._h)return f;var w=function(o){if(o&&typeof o.url==='string'&&ok(o.url))send(o.url,'Artplayer');return new f(o);};w.prototype=f.prototype;w._h=1;try{Object.getOwnPropertyNames(f).forEach(function(k){w[k]=f[k];});}catch(e){}return w;}
  var ca=wa(window.Artplayer);Object.defineProperty(window,'Artplayer',{get:function(){return ca;},set:function(v){ca=wa(v);},configurable:true});
  setInterval(function(){if(!window.capturedVideoUrl&&window.art&&typeof window.art.url==='string'&&ok(window.art.url))send(window.art.url,'window.art.url');},200);
})();
''';

  /// Strict AES-128-CBC decryption for v2player; requires exact 32-char hex IV.
  String? decryptV2Player(String cipherBase64, String ivHex) {
    if (ivHex.length != 32) return null;
    try {
      final ivBytes = Uint8List(16);
      for (var i = 0; i < 16; i++) {
        final byte = int.tryParse(ivHex.substring(i * 2, i * 2 + 2), radix: 16);
        if (byte == null) return null;
        ivBytes[i] = byte;
      }
      return _v2Encrypter.decrypt64(cipherBase64, iv: encrypt.IV(ivBytes));
    } catch (_) {
      return null;
    }
  }

  Future<String?> _resolveV2Player(String iframeUrl) async {
    for (var attempt = 0; attempt < 2; attempt++) {
      try {
        final res = await _dio.get<String>(
          iframeUrl,
          options: Options(
            responseType: ResponseType.plain,
            receiveTimeout: const Duration(seconds: 10),
            headers: const <String, dynamic>{
              'User-Agent': AppHttpClient.chromeUserAgent,
              'Referer': 'https://www.acgbibi.com/',
            },
          ),
        );
        final html = res.data;
        if (html == null || html.isEmpty) continue;
        final m = _playDataRegex.firstMatch(html);
        if (m != null) {
          final decrypted = decryptV2Player(m.group(1)!, m.group(2)!);
          if (decrypted != null && decrypted.isNotEmpty) return decrypted;
        }
      } catch (_) {}
    }
    return null;
  }

  bool isLikelyVideoUrl(String urlStr) {
    final uri = Uri.tryParse(urlStr);
    if (uri == null) return false;
    final scheme = uri.scheme.toLowerCase();
    if (scheme != 'http' && scheme != 'https') return false;

    final lower = urlStr.toLowerCase();
    final cleanPath = uri.path.toLowerCase();
    final hasM3u8 = lower.contains('.m3u8') || lower.contains('/m3u8/');
    if (!hasM3u8) {
      for (var i = 0; i < _blockedExtensions.length; i++) {
        if (cleanPath.endsWith(_blockedExtensions[i])) return false;
      }
    }
    if (lower.contains('douyin.com/note') ||
        lower.contains('bilibili.com/read') ||
        lower.contains('/danmuku') ||
        lower.contains('/danmaku') ||
        lower.contains('google-analytics')) {
      return false;
    }
    return hasM3u8 ||
        lower.contains('.mp4') ||
        lower.contains('.flv') ||
        lower.contains('.mkv') ||
        lower.contains('.ts') ||
        lower.contains('.webm') ||
        lower.contains('.m4v') ||
        lower.contains('video') ||
        lower.contains('stream') ||
        lower.contains('player');
  }

  Future<String?> resolve(String iframeUrl, {int depth = 0}) async {
    final cached = _resolvedCache[iframeUrl];
    if (cached != null && DateTime.now().difference(cached.timestamp).inSeconds < 300) {
      return cached.url;
    }
    final uri = Uri.tryParse(iframeUrl);
    if (uri == null) return null;

    String? cache(String? url) {
      if (url != null && url.isNotEmpty) _resolvedCache[iframeUrl] = _CachedUrl(url, DateTime.now());
      return url;
    }

    final directV = uri.queryParameters['v'];
    if (directV != null && directV.isNotEmpty && isLikelyVideoUrl(directV)) return cache(directV);

    if (iframeUrl.contains('v2player')) {
      final v2 = await _resolveV2Player(iframeUrl);
      if (v2 != null && v2.isNotEmpty) return cache(v2);
    }

    final httpUrl = await _resolveViaHttp(iframeUrl, uri, depth: depth);
    if (httpUrl != null) return cache(httpUrl);

    if (depth == 0 && !kIsWeb) {
      if (Platform.isAndroid || Platform.isMacOS || Platform.isWindows) {
        return cache(await _resolveViaHeadlessWebView(iframeUrl));
      }
      if (Platform.isLinux) return cache(await _resolveViaLinuxWebKitGtk(iframeUrl));
    }
    return null;
  }

  static String refererForUrl(String url, {SearchSource? source}) {
    final host = Uri.tryParse(url)?.host.toLowerCase() ?? '';
    return (source == SearchSource.acgbibi ||
            host.contains('acgbibi.com') ||
            host.contains('v2player.top') ||
            url.contains('v2player'))
        ? 'https://www.acgbibi.com/'
        : 'https://www.4kvms.com/';
  }

  String? _extractCapturedUrl(String raw) {
    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map<String, dynamic>) return decoded['url']?.toString();
    } catch (_) {}
    return raw;
  }

  Future<String?> _resolveViaLinuxWebKitGtk(String iframeUrl) async {
    try {
      final raw = await _linuxWebViewChannel.invokeMethod<String>(
        'resolveVideoUrl',
        <String, dynamic>{
          'url': iframeUrl,
          'referer': refererForUrl(iframeUrl),
          'userAgent': AppHttpClient.chromeUserAgent,
          'hookScript': _hookScriptSource,
          'timeoutSeconds': 30,
        },
      );
      if (raw == null || raw.isEmpty) return null;
      final candidate = _extractCapturedUrl(raw);
      return (candidate != null && isLikelyVideoUrl(candidate)) ? candidate : null;
    } catch (_) {
      return null;
    }
  }

  Future<String?> _resolveViaHttp(String iframeUrl, Uri uri, {required int depth}) async {
    if (depth >= 2) return null;
    try {
      final response = await _dio.get<String>(
        iframeUrl,
        options: Options(
          responseType: ResponseType.plain,
          receiveTimeout: const Duration(seconds: 12),
          headers: <String, dynamic>{
            'User-Agent': AppHttpClient.chromeUserAgent,
            'Referer': refererForUrl(iframeUrl),
          },
        ),
      );
      final html = response.data;
      if (html == null || html.isEmpty) return null;

      final doc = html_parser.parse(html);
      for (final el in doc.querySelectorAll('video[src], source[src]')) {
        final src = el.attributes['src']?.trim();
        if (src != null && isLikelyVideoUrl(src)) return uri.resolve(src).toString();
      }

      final m = _playerUrlRegex.firstMatch(html);
      if (m != null) {
        var rawUrl = m.group(1)!.replaceAll(r'\/', '/');
        try {
          rawUrl = Uri.decodeComponent(rawUrl);
        } catch (_) {}
        if (isLikelyVideoUrl(rawUrl)) return rawUrl;
      }

      for (final regex in <RegExp>[_hlsLoadSourceRegex, _artplayerUrlRegex, _mediaUrlRegex]) {
        for (final match in regex.allMatches(html)) {
          final candidate = match.group(regex == _mediaUrlRegex ? 0 : 1);
          if (candidate != null && isLikelyVideoUrl(candidate)) return candidate;
        }
      }

      for (final iframe in doc.querySelectorAll('iframe[src]')) {
        final src = iframe.attributes['src']?.trim();
        if (src == null || src.isEmpty) continue;
        final nestedUrl = uri.resolve(src).toString();
        if (nestedUrl != iframeUrl) {
          final nested = await _resolveViaHttp(nestedUrl, Uri.parse(nestedUrl), depth: depth + 1);
          if (nested != null) return nested;
        }
      }
    } catch (_) {}
    return null;
  }

  Future<String?> _resolveViaHeadlessWebView(String iframeUrl) async {
    final completer = Completer<String?>();
    Timer? timeoutTimer;
    HeadlessInAppWebView? webView;

    Future<void> finish(String? result) async {
      timeoutTimer?.cancel();
      timeoutTimer = null;
      if (!completer.isCompleted) completer.complete(result);
      try {
        await webView?.dispose();
      } catch (_) {}
      webView = null;
    }

    try {
      webView = HeadlessInAppWebView(
        initialUrlRequest: URLRequest(
          url: WebUri(iframeUrl),
          headers: <String, String>{
            'User-Agent': AppHttpClient.chromeUserAgent,
            'Referer': refererForUrl(iframeUrl),
          },
        ),
        initialSettings: InAppWebViewSettings(
          userAgent: AppHttpClient.chromeUserAgent,
          mediaPlaybackRequiresUserGesture: false,
          javaScriptEnabled: true,
        ),
        initialUserScripts: UnmodifiableListView<UserScript>(<UserScript>[
          UserScript(
            source: _hookScriptSource,
            injectionTime: UserScriptInjectionTime.AT_DOCUMENT_START,
            forMainFrameOnly: false,
          ),
        ]),
        onWebViewCreated: (controller) {
          controller.addJavaScriptHandler(
            handlerName: 'videoCaptured',
            callback: (args) {
              if (args.isEmpty) return;
              final candidate = _extractCapturedUrl(args.first?.toString() ?? '');
              if (candidate != null && isLikelyVideoUrl(candidate)) unawaited(finish(candidate));
            },
          );
        },
        onLoadResource: (_, resource) {
          final resUrl = resource.url?.toString();
          if (resUrl != null &&
              (resUrl.contains('.m3u8') || resUrl.contains('/m3u8/') || resUrl.contains('.mp4')) &&
              isLikelyVideoUrl(resUrl)) {
            unawaited(finish(resUrl));
          }
        },
        onReceivedServerTrustAuthRequest: (_, _) async =>
            ServerTrustAuthResponse(action: ServerTrustAuthResponseAction.PROCEED),
      );

      timeoutTimer = Timer(const Duration(seconds: 30), () => unawaited(finish(null)));
      await webView?.run();
      return await completer.future;
    } catch (_) {
      await finish(null);
      return null;
    }
  }
}
