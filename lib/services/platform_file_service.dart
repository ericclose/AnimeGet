import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

/// Native OS Open File, Show in Folder, Default Path (`Downloads/AnimeGet` on desktop,
/// `Download/AnimeGet` via MediaStore.Downloads on Android 10+), and temp/media helpers.
class PlatformFileService {
  static const MethodChannel _ch = MethodChannel('com.animeget/system_files');
  static String? _cachedDefaultDir;
  static String? _lastRelInput;
  static String _lastRelOutput = 'Download/AnimeGet';

  @visibleForTesting
  static void clearCache() {
    _cachedDefaultDir = null;
    _lastRelInput = null;
  }

  /// Single-pass zero-RegExp path normalizer (handles mixed slashes, `\x00` stripping,
  /// case-insensitive `\\?\UNC\` / `\\?\`, forward-slash UNC `//server/share`, trailing slashes).
  static String normalizePath(String raw, {bool? isWindowsOverride}) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty || trimmed.startsWith('content://')) return trimmed;
    final isWin = isWindowsOverride ?? (!kIsWeb && Platform.isWindows);
    final len = trimmed.length;

    if (!isWin) {
      // Zero-allocation fast path for already-clean POSIX paths.
      var clean = true;
      for (var i = 0; i < len; i++) {
        final c = trimmed.codeUnitAt(i);
        if (c == 0 || (c == 0x2F && i > 0 && trimmed.codeUnitAt(i - 1) == 0x2F)) {
          clean = false;
          break;
        }
      }
      if (clean && (len <= 1 || trimmed.codeUnitAt(len - 1) != 0x2F)) return trimmed;

      final buf = StringBuffer();
      var prevSlash = false;
      for (var i = 0; i < len; i++) {
        final c = trimmed.codeUnitAt(i);
        if (c == 0) continue;
        final isSlash = c == 0x2F;
        if (isSlash && prevSlash) continue;
        buf.writeCharCode(c);
        prevSlash = isSlash;
      }
      var s = buf.toString();
      while (s.length > 1) {
        final next = s.trimRight();
        if (next.length > 1 && next.codeUnitAt(next.length - 1) == 0x2F) {
          s = next.substring(0, next.length - 1);
        } else {
          s = next;
          break;
        }
      }
      return s;
    }

    // Windows path: normalize '/' -> '\', strip '\x00', strip \\?\UNC\ (case-insensitive) & \\?\.
    final buf = StringBuffer();
    for (var i = 0; i < len; i++) {
      final c = trimmed.codeUnitAt(i);
      if (c == 0) continue;
      buf.writeCharCode(c == 0x2F ? 0x5C : c);
    }
    var p = buf.toString();
    if (p.length >= 8 &&
        p.startsWith(r'\\?\') &&
        (p.codeUnitAt(4) | 0x20) == 0x75 && // u
        (p.codeUnitAt(5) | 0x20) == 0x6E && // n
        (p.codeUnitAt(6) | 0x20) == 0x63 && // c
        p.codeUnitAt(7) == 0x5C) {
      p = r'\\' + p.substring(8);
    } else if (p.startsWith(r'\\?\')) {
      p = p.substring(4);
    }

    final isUnc = p.startsWith(r'\\');
    final out = StringBuffer(isUnc ? r'\\' : '');
    var prevBs = false;
    for (var i = isUnc ? 2 : 0; i < p.length; i++) {
      final c = p.codeUnitAt(i);
      final isBs = c == 0x5C;
      if (isBs && prevBs) continue;
      out.writeCharCode(c);
      prevBs = isBs;
    }
    var res = out.toString();
    while (res.length > 3) {
      final next = res.trimRight();
      if (next.length > 3 && next.codeUnitAt(next.length - 1) == 0x5C) {
        res = next.substring(0, next.length - 1);
      } else {
        res = next;
        break;
      }
    }
    res = res.trim();
    return res == r'\\' ? '' : res;
  }

  /// Extracts a traversal-safe `Download/...` relative path for Android MediaStore.Downloads.
  static String androidMediaStoreRelativePath(String downloadDir) {
    if (identical(downloadDir, _lastRelInput) || downloadDir == _lastRelInput) {
      return _lastRelOutput;
    }
    final norm = normalizePath(downloadDir, isWindowsOverride: false).replaceAll(r'\', '/');
    final lower = norm.toLowerCase();
    String? tail;
    for (final marker in const <String>['/download/', '/downloads/']) {
      final idx = lower.indexOf(marker);
      if (idx >= 0) {
        tail = norm.substring(idx + marker.length);
        break;
      }
    }
    late final String result;
    if (tail == null) {
      result = (lower.endsWith('/download') || lower.endsWith('/downloads'))
          ? 'Download'
          : 'Download/AnimeGet';
    } else {
      final parts = <String>[];
      for (final seg in tail.split('/')) {
        if (seg.isEmpty || seg == '.') continue;
        if (seg == '..') {
          if (parts.isNotEmpty) parts.removeLast();
          continue;
        }
        parts.add(seg);
      }
      result = parts.isEmpty ? 'Download/AnimeGet' : 'Download/${parts.join('/')}';
    }
    _lastRelInput = downloadDir;
    _lastRelOutput = result;
    return result;
  }

  /// Resolves `<Downloads>/AnimeGet` (desktop) or `Download/AnimeGet` (Android), memoized.
  static Future<String> resolveDefaultDownloadDirectory() async {
    if (_cachedDefaultDir != null) return _cachedDefaultDir!;
    String resolved;
    try {
      if (!kIsWeb && Platform.isAndroid) {
        final nativeDir = await _invoke<String>('getDefaultDownloadDirectory');
        resolved = (nativeDir != null && nativeDir.isNotEmpty)
            ? normalizePath(nativeDir)
            : '/storage/emulated/0/Download/AnimeGet';
      } else if (!kIsWeb && (Platform.isMacOS || Platform.isWindows || Platform.isLinux)) {
        final base = await getDownloadsDirectory() ?? _fallbackEnvDownloads();
        if (base != null) {
          String basePath;
          try {
            basePath = await base.resolveSymbolicLinks();
          } on FileSystemException {
            basePath = base.path;
          }
          final target = Directory('$basePath${Platform.pathSeparator}AnimeGet');
          try {
            if (!target.existsSync()) target.createSync(recursive: true);
          } catch (_) {}
          resolved = normalizePath(target.path);
        } else {
          resolved = await _appDocsFallback();
        }
      } else {
        resolved = await _appDocsFallback();
      }
    } catch (_) {
      resolved = Directory.systemTemp.path;
    }
    return _cachedDefaultDir = resolved;
  }

  static Directory? _fallbackEnvDownloads() {
    final home = Platform.isWindows
        ? (Platform.environment['USERPROFILE'] ?? Platform.environment['HOMEPATH'])
        : Platform.environment['HOME'];
    if (home == null || home.isEmpty) return null;
    final dl = Directory('$home${Platform.pathSeparator}Downloads');
    return dl.existsSync() ? dl : Directory(home);
  }

  static Future<String> _appDocsFallback() async {
    final doc = await getApplicationDocumentsDirectory();
    final target = Directory('${doc.path}${Platform.pathSeparator}AnimeGet');
    if (!target.existsSync()) target.createSync(recursive: true);
    return normalizePath(target.path);
  }

  static Future<Directory> resolveTempWorkDir(String taskId, String downloadDir) async {
    final base = (!kIsWeb && Platform.isAndroid)
        ? '${(await getTemporaryDirectory()).path}${Platform.pathSeparator}animeget_work'
        : downloadDir;
    final dir = Directory('$base${Platform.pathSeparator}temp_$taskId');
    if (!dir.existsSync()) dir.createSync(recursive: true);
    return dir;
  }

  static Future<void> deleteTempWorkDir(String taskId, String downloadDir) async {
    for (final base in <String>[
      downloadDir,
      if (!kIsWeb && Platform.isAndroid)
        '${(await getTemporaryDirectory()).path}${Platform.pathSeparator}animeget_work',
    ]) {
      final dir = Directory('$base${Platform.pathSeparator}temp_$taskId');
      if (dir.existsSync()) {
        try {
          dir.deleteSync(recursive: true);
        } catch (_) {}
      }
    }
  }

  static Future<String> saveCompletedVideo({
    required File stagedFile,
    required String targetDir,
    required String fileName,
  }) async {
    if (!kIsWeb && Platform.isAndroid) {
      final uri = await _invoke<String>('exportToMediaStore', <String, String>{
        'sourcePath': stagedFile.path,
        'displayName': fileName,
        'relativePath': androidMediaStoreRelativePath(targetDir),
      });
      if (uri != null && uri.isNotEmpty) {
        try {
          if (stagedFile.existsSync()) stagedFile.deleteSync();
        } catch (_) {}
        return uri;
      }
    }
    final dest = normalizePath('$targetDir${Platform.pathSeparator}$fileName');
    if (normalizePath(stagedFile.path) != dest) {
      final f = File(dest);
      if (!f.parent.existsSync()) f.parent.createSync(recursive: true);
      if (f.existsSync()) f.deleteSync();
      try {
        stagedFile.renameSync(dest);
      } on FileSystemException {
        stagedFile.copySync(dest);
        try {
          stagedFile.deleteSync();
        } catch (_) {}
      }
    }
    if (!kIsWeb && Platform.isAndroid) {
      await _invoke<bool>('scanFile', <String, String>{'path': dest});
    }
    return dest;
  }

  static Future<bool> deleteFileOrUri(String? pathOrUri) async {
    if (pathOrUri == null || pathOrUri.trim().isEmpty || kIsWeb) return false;
    if (pathOrUri.startsWith('content://') && Platform.isAndroid) {
      return (await _invoke<bool>('deleteContentUri', <String, String>{'uri': pathOrUri})) ?? false;
    }
    try {
      final f = File(pathOrUri);
      if (f.existsSync()) {
        f.deleteSync();
        return true;
      }
    } catch (_) {}
    return false;
  }

  static Future<bool> openFile(String? targetPath) async {
    if (targetPath == null || targetPath.trim().isEmpty || kIsWeb) return false;
    final path = normalizePath(targetPath);
    if (Platform.isLinux) return _openLinux(path);
    if (await _invoke<bool>('openFile', <String, String>{'path': path}) == true) return true;
    return Platform.isMacOS && (await Process.run('open', <String>[path])).exitCode == 0;
  }

  static Future<bool> showInFolder(String? targetPath, {String? fallbackDir}) async {
    if (kIsWeb) return false;
    final chosen = (targetPath != null && targetPath.trim().isNotEmpty) ? targetPath : (fallbackDir ?? '');
    if (chosen.trim().isEmpty) return false;
    final path = normalizePath(chosen);
    if (Platform.isLinux) return _showLinux(path, fallbackDir);
    if (await _invoke<bool>('showInFolder', <String, String>{'path': path}) == true) return true;
    if (Platform.isMacOS) {
      final args = File(path).existsSync() ? <String>['-R', path] : <String>[_existingDir(path, fallbackDir)];
      return (await Process.run('open', args)).exitCode == 0;
    }
    return false;
  }

  static Future<T?> _invoke<T>(String method, [Map<String, String>? args]) async {
    try {
      return await _ch.invokeMethod<T>(method, args);
    } catch (_) {
      return null;
    }
  }

  static String _existingDir(String path, String? fallback) => Directory(path).existsSync()
      ? path
      : (File(path).parent.existsSync() ? File(path).parent.path : (fallback ?? path));

  static Future<bool> _openLinux(String path) async {
    for (final cmd in const <List<String>>[<String>['gio', 'open'], <String>['xdg-open']]) {
      try {
        if ((await Process.run(cmd.first, <String>[...cmd.skip(1), path])).exitCode == 0) return true;
      } catch (_) {}
    }
    return false;
  }

  static Future<bool> _showLinux(String path, String? fallback) async {
    final isFile = File(path).existsSync();
    final target = isFile ? path : _existingDir(path, fallback);
    try {
      final res = await Process.run('dbus-send', <String>[
        '--session', '--print-reply',
        '--dest=org.freedesktop.FileManager1', '/org/freedesktop/FileManager1',
        isFile ? 'org.freedesktop.FileManager1.ShowItems' : 'org.freedesktop.FileManager1.ShowFolders',
        'array:string:${Uri.file(target).toString()}', 'string:',
      ]);
      if (res.exitCode == 0) return true;
    } catch (_) {}
    return _openLinux(_existingDir(path, fallback));
  }
}
