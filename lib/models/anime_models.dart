import 'package:flutter/foundation.dart';

enum SearchSource {
  kvms4(displayName: '4K影视', domain: 'www.4kvms.com', apiBaseUrl: 'https://www.4kvms.com'),
  acgbibi(displayName: 'acgbibi【精品】', domain: 'www.acgbibi.com', apiBaseUrl: 'https://www.acgbibi.com');

  const SearchSource({
    required this.displayName,
    required this.domain,
    required this.apiBaseUrl,
  });

  final String displayName;
  final String domain;
  final String apiBaseUrl;

  String get baseUrl => 'https://$domain';

  static SearchSource fromName(String? name) => SearchSource.values.firstWhere(
        (s) => s.name == name,
        orElse: () => SearchSource.kvms4,
      );
}

class Cartoon {
  Cartoon({
    required this.id,
    required this.title,
    required this.link,
    this.source = SearchSource.kvms4,
  });

  final String id;
  final String title;
  final String link;
  final SearchSource source;

  @override
  bool operator ==(Object other) =>
      identical(this, other) || other is Cartoon && id == other.id;

  @override
  int get hashCode => id.hashCode;
}

class Episode {
  Episode({
    required this.id,
    required this.epNum,
    required this.title,
    required this.href,
    this.seasonTitle = '',
  });

  factory Episode.fromJson(Map<String, dynamic> json) => Episode(
        id: json['id']?.toString() ?? '',
        epNum: (json['epNum'] as num?)?.toInt() ?? 1,
        title: json['title']?.toString() ?? '',
        href: json['href']?.toString() ?? '',
        seasonTitle: json['seasonTitle']?.toString() ?? '',
      );

  final String id;
  final int epNum;
  final String title;
  final String href;
  final String seasonTitle;

  Map<String, dynamic> toJson() => <String, dynamic>{
        'id': id,
        'epNum': epNum,
        'title': title,
        'href': href,
        'seasonTitle': seasonTitle,
      };

  @override
  bool operator ==(Object other) =>
      identical(this, other) || other is Episode && id == other.id;

  @override
  int get hashCode => id.hashCode;
}

class ResolutionOption {
  const ResolutionOption({
    required this.width,
    required this.height,
    required this.label,
    required this.url,
  });

  final int width;
  final int height;
  final String label;
  final String url;
}

enum SegmentState { pending, downloaded, failed }

enum DownloadPhase {
  queued,
  parsing,
  downloading,
  paused,
  merging,
  remuxing,
  completed,
  failed,
}

class DownloadTask extends ChangeNotifier {
  DownloadTask({
    required this.id,
    required this.cartoonTitle,
    required this.episodeNum,
    required this.episodeTitle,
    required this.episode,
    this.source = SearchSource.kvms4,
  });

  factory DownloadTask.fromJson(Map<String, dynamic> json) {
    final task = DownloadTask(
      id: json['id']?.toString() ?? '',
      cartoonTitle: json['cartoonTitle']?.toString() ?? '',
      episodeNum: (json['episodeNum'] as num?)?.toInt() ?? 1,
      episodeTitle: json['episodeTitle']?.toString() ?? '',
      episode: Episode.fromJson(
        (json['episode'] as Map?)?.cast<String, dynamic>() ?? const <String, dynamic>{},
      ),
      source: SearchSource.fromName(json['source']?.toString()),
    );

    final rawPhase = json['phase']?.toString() ?? 'queued';
    var restoredPhase = DownloadPhase.values.firstWhere(
      (p) => p.name == rawPhase,
      orElse: () => DownloadPhase.queued,
    );
    if (restoredPhase == DownloadPhase.parsing ||
        restoredPhase == DownloadPhase.downloading ||
        restoredPhase == DownloadPhase.merging ||
        restoredPhase == DownloadPhase.remuxing) {
      restoredPhase = DownloadPhase.paused;
    }

    task._phase = restoredPhase;
    task._totalCount = ((json['totalCount'] as num?)?.toInt() ?? 0).clamp(0, 1 << 30);
    task._completedCount = ((json['completedCount'] as num?)?.toInt() ?? 0).clamp(
      0,
      task._totalCount > 0 ? task._totalCount : (1 << 30),
    );
    task.resolvedUrl = json['resolvedUrl']?.toString();
    task.playlistUrl = json['playlistUrl']?.toString();
    task._outputPath = json['outputPath']?.toString();
    task._errorReason = json['errorReason']?.toString();
    task.isCancelled = (json['isCancelled'] as bool?) ?? false;

    final segList = json['segmentsStatus'];
    if (segList is List) {
      var done = 0;
      task._segmentsStatus = List<SegmentState>.generate(segList.length, (i) {
        final idx = ((segList[i] as num?)?.toInt() ?? 0).clamp(0, SegmentState.values.length - 1);
        final st = SegmentState.values[idx];
        if (st == SegmentState.downloaded) done++;
        return st;
      });
      task._downloadedSegments = done;
    }
    return task;
  }

  final String id;
  final String cartoonTitle;
  final int episodeNum;
  final String episodeTitle;
  final Episode episode;
  final SearchSource source;

  DownloadPhase _phase = DownloadPhase.queued;
  DownloadPhase get phase => _phase;

  int _completedCount = 0;
  int get completedCount => _completedCount;

  int _totalCount = 0;
  int get totalCount => _totalCount;

  String _downloadSpeed = '';
  String get downloadSpeed => _downloadSpeed;

  int _activeConnections = 0;
  int get activeConnections => _activeConnections;

  int bytesDownloadedThisSecond = 0;
  int _downloadedSegments = 0;

  List<SegmentState> _segmentsStatus = <SegmentState>[];
  List<SegmentState> get segmentsStatus => _segmentsStatus;

  String? resolvedUrl;
  String? playlistUrl;

  String _parsingStage = '正在解析直链...';
  String get parsingStage => _parsingStage;

  String? _outputPath;
  String? get outputPath => _outputPath;

  String? _errorReason;
  String? get errorReason => _errorReason;

  bool isCancelled = false;

  Map<String, dynamic> toJson() => <String, dynamic>{
        'id': id,
        'cartoonTitle': cartoonTitle,
        'episodeNum': episodeNum,
        'episodeTitle': episodeTitle,
        'episode': episode.toJson(),
        'source': source.name,
        'phase': _phase.name,
        'completedCount': _completedCount,
        'totalCount': _totalCount,
        'segmentsStatus': _segmentsStatus.map((s) => s.index).toList(),
        'resolvedUrl': resolvedUrl,
        'playlistUrl': playlistUrl,
        'outputPath': _outputPath,
        'errorReason': _errorReason,
        'isCancelled': isCancelled,
      };

  bool get isActive =>
      !isCancelled &&
      (_phase == DownloadPhase.parsing ||
          _phase == DownloadPhase.downloading ||
          _phase == DownloadPhase.merging ||
          _phase == DownloadPhase.remuxing);

  double get _ratio =>
      _totalCount > 0 ? (_completedCount / _totalCount).clamp(0.0, 1.0) : 0.0;

  double get progress => switch (_phase) {
        DownloadPhase.downloading || DownloadPhase.paused => _ratio * 0.9,
        DownloadPhase.merging => 0.9 + 0.08 * _ratio,
        DownloadPhase.remuxing => 0.98,
        DownloadPhase.completed => 1.0,
        DownloadPhase.queued || DownloadPhase.parsing || DownloadPhase.failed => 0.0,
      };

  String get statusDescription => switch (_phase) {
        DownloadPhase.queued => '等待中',
        DownloadPhase.parsing => _parsingStage,
        DownloadPhase.downloading =>
          '正在下载分片: $_completedCount/$_totalCount (${(_ratio * 100).toStringAsFixed(1)}%)',
        DownloadPhase.paused => '已暂停 ($_completedCount/$_totalCount)',
        DownloadPhase.merging =>
          '正在合并分片: $_completedCount/$_totalCount (${(_ratio * 100).toStringAsFixed(1)}%)',
        DownloadPhase.remuxing => '正在转换为 MP4...',
        DownloadPhase.completed => '下载成功！保存至: ${_outputPath ?? ""}',
        DownloadPhase.failed => '失败: ${_errorReason ?? "未知错误"}',
      };

  void setQueued() {
    isCancelled = false;
    _phase = DownloadPhase.queued;
    _errorReason = null;
    _downloadSpeed = '';
    _activeConnections = 0;
    notifyListeners();
  }

  void setParsing([String stage = '正在解析直链...']) {
    _phase = DownloadPhase.parsing;
    _parsingStage = stage;
    notifyListeners();
  }

  void setDownloading({required int completed, required int total}) {
    _phase = DownloadPhase.downloading;
    _totalCount = total < 0 ? 0 : total;
    _completedCount = completed.clamp(0, _totalCount > 0 ? _totalCount : 0);
    notifyListeners();
  }

  void setPaused() {
    _phase = DownloadPhase.paused;
    _downloadSpeed = '';
    _activeConnections = 0;
    notifyListeners();
  }

  void setMerging({required int completed, required int total}) {
    _phase = DownloadPhase.merging;
    _totalCount = total < 0 ? 0 : total;
    _completedCount = completed.clamp(0, _totalCount > 0 ? _totalCount : 0);
    _activeConnections = 0;
    notifyListeners();
  }

  void setRemuxing() {
    _phase = DownloadPhase.remuxing;
    _activeConnections = 0;
    notifyListeners();
  }

  void setCompleted(String path) {
    _phase = DownloadPhase.completed;
    _outputPath = path;
    _downloadSpeed = '';
    _activeConnections = 0;
    notifyListeners();
  }

  void setFailed(String reason) {
    _phase = DownloadPhase.failed;
    _errorReason = reason;
    _downloadSpeed = '';
    _activeConnections = 0;
    notifyListeners();
  }

  void incrementActiveConnections() {
    _activeConnections++;
    notifyListeners();
  }

  void decrementActiveConnections() {
    if (_activeConnections > 0) {
      _activeConnections--;
      notifyListeners();
    }
  }

  void updateDownloadSpeed(String speed) {
    if (_downloadSpeed == speed) return;
    _downloadSpeed = speed;
    notifyListeners();
  }

  void setSegmentsStatus(List<SegmentState> states) {
    _segmentsStatus = states;
    var done = 0;
    for (var i = 0; i < states.length; i++) {
      if (states[i] == SegmentState.downloaded) done++;
    }
    _downloadedSegments = done;
    notifyListeners();
  }

  /// O(1) incremental segment status update.
  void updateSegmentState(int index, SegmentState state) {
    if (index < 0 || index >= _segmentsStatus.length) return;
    final prev = _segmentsStatus[index];
    if (prev == state) return;
    _segmentsStatus[index] = state;
    if (prev == SegmentState.downloaded) _downloadedSegments--;
    if (state == SegmentState.downloaded) _downloadedSegments++;
    _completedCount = _downloadedSegments;
    _totalCount = _segmentsStatus.length;
    notifyListeners();
  }
}
