import 'package:material_ui/material_ui.dart';

import '../models/anime_models.dart';
import '../services/download_manager.dart';
import 'theme.dart';
import 'widgets/common_widgets.dart';

class SearchPane extends StatefulWidget {
  const SearchPane({
    super.key,
    required this.manager,
    required this.isDesktop,
    required this.onStartDownloadPressed,
  });

  final DownloadManager manager;
  final bool isDesktop;
  final VoidCallback onStartDownloadPressed;

  @override
  State<SearchPane> createState() => _SearchPaneState();
}

class _SearchPaneState extends State<SearchPane> {
  final TextEditingController _searchController = TextEditingController();
  final FocusNode _searchFocusNode = FocusNode();
  final LayerLink _searchBarLink = LayerLink();
  final OverlayPortalController _historyOverlayController =
      OverlayPortalController();
  final GlobalKey _searchBarKey = GlobalKey();
  final Object _searchTapGroup = Object();

  String _selectedSeason = '';
  bool _multiSelectMode = true;
  bool _isHistoryOpen = false;
  bool _filterByInput = false;
  Cartoon? _lastCartoon;

  @override
  void initState() {
    super.initState();
    _searchFocusNode.addListener(_onSearchFocusChanged);
    _searchController.addListener(_syncHistoryOverlay);
  }

  List<String> _filteredHistory() {
    final history = widget.manager.searchHistory;
    if (!_filterByInput) return history;
    final query = _searchController.text.trim().toLowerCase();
    if (query.isEmpty) return history;
    return history.where((item) => item.toLowerCase().contains(query)).toList();
  }

  void _syncHistoryOverlay() {
    if (!mounted) return;
    final shouldShow = _isHistoryOpen && _filteredHistory().isNotEmpty;
    if (shouldShow && !_historyOverlayController.isShowing) {
      _historyOverlayController.show();
    } else if (!shouldShow && _historyOverlayController.isShowing) {
      _historyOverlayController.hide();
    }
  }

  void _openHistoryDropdown() {
    _isHistoryOpen = true;
    _filterByInput = false;
    _syncHistoryOverlay();
  }

  void _onSearchFocusChanged() {
    if (_searchFocusNode.hasFocus) {
      _isHistoryOpen = true;
      _filterByInput = false;
      _syncHistoryOverlay();
    }
    if (mounted) setState(() {});
  }

  void _closeHistoryDropdown() {
    _isHistoryOpen = false;
    _filterByInput = false;
    if (_historyOverlayController.isShowing) {
      _historyOverlayController.hide();
    }
    if (_searchFocusNode.hasFocus) {
      _searchFocusNode.unfocus();
    }
  }

  void _submitSearch([String? overrideQuery]) {
    _closeHistoryDropdown();
    widget.manager.performSearch(overrideQuery ?? _searchController.text);
  }

  @override
  void dispose() {
    _searchFocusNode.removeListener(_onSearchFocusChanged);
    _searchController.removeListener(_syncHistoryOverlay);
    _searchFocusNode.dispose();
    _searchController.dispose();
    super.dispose();
  }

  void _syncSeason() {
    final eps = widget.manager.episodes;
    if (widget.manager.selectedCartoon != _lastCartoon) {
      _lastCartoon = widget.manager.selectedCartoon;
      _selectedSeason = eps.isNotEmpty ? eps.first.seasonTitle : '';
    }
  }

  void _selectSource(SearchSource source) {
    widget.manager.changeSource(source);
    if (_searchController.text.trim().isNotEmpty) {
      widget.manager.performSearch(_searchController.text);
    }
  }

  @override
  Widget build(BuildContext context) {
    _syncSeason();

    return Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 1360),
        child: Padding(
          padding: EdgeInsets.fromLTRB(
            widget.isDesktop ? 24 : 16,
            widget.isDesktop ? 20 : 12,
            widget.isDesktop ? 24 : 16,
            widget.isDesktop ? 20 : 12,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              if (widget.isDesktop) ...<Widget>[
                _buildKpiStrip(context),
                const SizedBox(height: 16),
              ],
              if (widget.isDesktop || widget.manager.selectedCartoon == null) ...<Widget>[
                _buildSearchHero(context),
                SizedBox(height: widget.isDesktop ? 16 : 14),
              ],
              Expanded(
                child: widget.isDesktop
                    ? Row(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: <Widget>[
                          SizedBox(
                            width: 350,
                            child: _buildResultsPanel(context),
                          ),
                          const SizedBox(width: 18),
                          Expanded(child: _buildDetailPanel(context)),
                        ],
                      )
                    : (widget.manager.selectedCartoon != null
                        ? Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: <Widget>[
                              TextButton.icon(
                                style: TextButton.styleFrom(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 6,
                                    vertical: 4,
                                  ),
                                  minimumSize: const Size(0, 34),
                                  tapTargetSize:
                                      MaterialTapTargetSize.shrinkWrap,
                                ),
                                onPressed:
                                    widget.manager.clearSelectedCartoon,
                                icon: const Icon(
                                  Icons.arrow_back_ios_new_rounded,
                                  size: 15,
                                ),
                                label: const Text(
                                  '返回搜索结果',
                                  style: TextStyle(fontWeight: FontWeight.w600),
                                ),
                              ),
                              const SizedBox(height: 8),
                              Expanded(child: _buildDetailPanel(context)),
                            ],
                          )
                        : _buildResultsPanel(context)),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildKpiStrip(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final success = AppTheme.successColor(context);
    final manager = widget.manager;
    final activeCount = manager.downloadTasks.where((t) => t.isActive).length;
    final completedCount = manager.downloadTasks
        .where((t) => t.phase == DownloadPhase.completed)
        .length;

    return Row(
      children: <Widget>[
        Expanded(
          child: _kpiCard(
            context,
            icon: Icons.dns_rounded,
            accent: cs.primary,
            value: '${SearchSource.values.length}',
            label: '可用动漫源',
          ),
        ),
        const SizedBox(width: 14),
        Expanded(
          child: _kpiCard(
            context,
            icon: Icons.downloading_rounded,
            accent: cs.tertiary,
            value: '$activeCount',
            label: '进行中任务',
          ),
        ),
        const SizedBox(width: 14),
        Expanded(
          child: _kpiCard(
            context,
            icon: Icons.check_circle_rounded,
            accent: success,
            value: '$completedCount',
            label: '已完成剧集',
          ),
        ),
        const SizedBox(width: 14),
        Expanded(
          child: _kpiCard(
            context,
            icon: Icons.speed_rounded,
            accent: cs.primary,
            value: manager.currentDownloadSpeedString,
            label: '实时总速率',
            isMono: true,
          ),
        ),
      ],
    );
  }

  Widget _kpiCard(
    BuildContext context, {
    required IconData icon,
    required Color accent,
    required String value,
    required String label,
    bool isMono = false,
  }) {
    final cs = Theme.of(context).colorScheme;
    return DashboardSurfaceCard(
      elevated: true,
      borderRadius: 16,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      child: Row(
        children: <Widget>[
          Container(
            width: 42,
            height: 42,
            decoration: BoxDecoration(
              color: accent.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Icon(icon, color: accent, size: 21),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisAlignment: MainAxisAlignment.center,
              children: <Widget>[
                Text(
                  value,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: isMono ? 18 : 21,
                    fontWeight: FontWeight.w800,
                    fontFamily: isMono ? 'monospace' : null,
                    fontFeatures: isMono
                        ? const <FontFeature>[FontFeature.tabularFigures()]
                        : null,
                    color: cs.onSurface,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  label,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w500,
                    color: cs.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSearchHero(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final manager = widget.manager;

    final searchBar = CompositedTransformTarget(
      link: _searchBarLink,
      child: OverlayPortal(
        controller: _historyOverlayController,
        overlayChildBuilder: _buildHistoryDropdown,
        child: TapRegion(
          groupId: _searchTapGroup,
          onTapOutside: (_) => _closeHistoryDropdown(),
          child: Container(
            key: _searchBarKey,
            height: widget.isDesktop ? 50 : 48,
            decoration: BoxDecoration(
              color: cs.surfaceContainerLowest,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(
                color:
                    _searchFocusNode.hasFocus ? cs.primary : cs.outlineVariant,
                width: _searchFocusNode.hasFocus ? 1.5 : 1,
              ),
              boxShadow: AppTheme.softShadow(context),
            ),
            padding: EdgeInsets.only(
              left: widget.isDesktop ? 16 : 14,
              right: 6,
            ),
            child: Row(
              children: <Widget>[
                Icon(Icons.search_rounded, size: 20, color: cs.primary),
                const SizedBox(width: 10),
                Expanded(
                  child: TextField(
                    controller: _searchController,
                    focusNode: _searchFocusNode,
                    onTap: _openHistoryDropdown,
                    onChanged: (_) {
                      _filterByInput = true;
                      _isHistoryOpen = true;
                      _syncHistoryOverlay();
                    },
                    style: const TextStyle(fontSize: 14.5),
                    decoration: InputDecoration(
                      hintText: widget.isDesktop
                          ? '搜索动漫名称 (例如: 大王饶命)'
                          : '搜索动漫名称，如 大王饶命',
                      hintStyle: TextStyle(
                        color: cs.onSurfaceVariant.withValues(alpha: 0.75),
                      ),
                      border: InputBorder.none,
                      isDense: true,
                    ),
                    onSubmitted: _submitSearch,
                  ),
                ),
                ValueListenableBuilder<TextEditingValue>(
                  valueListenable: _searchController,
                  builder: (context, value, _) {
                    if (value.text.isEmpty || manager.isSearching) {
                      return const SizedBox.shrink();
                    }
                    return IconButton(
                      icon: Icon(
                        Icons.close_rounded,
                        size: 18,
                        color: cs.onSurfaceVariant,
                      ),
                      padding: EdgeInsets.zero,
                      constraints: const BoxConstraints(
                        minWidth: 32,
                        minHeight: 32,
                      ),
                      tooltip: '清除输入',
                      onPressed: _searchController.clear,
                    );
                  },
                ),
                if (manager.isSearching)
                  const Padding(
                    padding: EdgeInsets.all(10),
                    child: SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    ),
                  )
                else
                  FilledButton(
                    onPressed: _submitSearch,
                    style: FilledButton.styleFrom(
                      padding: EdgeInsets.symmetric(
                        horizontal: widget.isDesktop ? 18 : 14,
                      ),
                      minimumSize: const Size(0, 36),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(11),
                      ),
                    ),
                    child: const Text('检索'),
                  ),
              ],
            ),
          ),
        ),
      ),
    );

    final sourceSelector = Container(
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        color: cs.surfaceContainerLow,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: cs.outlineVariant.withValues(alpha: 0.7)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: SearchSource.values.map((source) {
          final selected = manager.selectedSource == source;
          return Material(
            color: selected ? cs.surfaceContainerLowest : Colors.transparent,
            borderRadius: BorderRadius.circular(9),
            child: InkWell(
              borderRadius: BorderRadius.circular(9),
              onTap: () => _selectSource(source),
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 160),
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 7,
                ),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(9),
                  boxShadow: selected ? AppTheme.softShadow(context) : null,
                ),
                child: Text(
                  source.displayName,
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                    color: selected ? cs.primary : cs.onSurfaceVariant,
                  ),
                ),
              ),
            ),
          );
        }).toList(),
      ),
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        if (widget.isDesktop)
          Row(
            children: <Widget>[
              Expanded(child: searchBar),
              const SizedBox(width: 14),
              sourceSelector,
            ],
          )
        else ...<Widget>[
          searchBar,
          const SizedBox(height: 10),
          sourceSelector,
        ],
      ],
    );
  }

  Widget _buildHistoryDropdown(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final box =
        _searchBarKey.currentContext?.findRenderObject() as RenderBox?;
    final width = box?.size.width ?? (widget.isDesktop ? 560.0 : 320.0);

    return Positioned(
      top: 0,
      left: 0,
      child: CompositedTransformFollower(
        link: _searchBarLink,
        showWhenUnlinked: false,
        targetAnchor: Alignment.bottomLeft,
        followerAnchor: Alignment.topLeft,
        offset: const Offset(0, 6),
        child: TapRegion(
          groupId: _searchTapGroup,
          child: FocusScope(
            canRequestFocus: false,
            descendantsAreFocusable: false,
            child: ListenableBuilder(
              listenable: Listenable.merge(<Listenable>[
                widget.manager,
                _searchController,
              ]),
              builder: (context, _) {
                final items = _filteredHistory();
                if (items.isEmpty) return const SizedBox.shrink();
                return Material(
                  elevation: 8,
                  shadowColor: Colors.black.withValues(alpha: 0.14),
                  color: cs.surfaceContainerLowest,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(14),
                    side: BorderSide(
                      color: cs.outlineVariant.withValues(alpha: 0.8),
                    ),
                  ),
                  clipBehavior: Clip.antiAlias,
                  child: SizedBox(
                    width: width,
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: <Widget>[
                        Padding(
                          padding: const EdgeInsets.fromLTRB(14, 8, 8, 4),
                          child: Row(
                            children: <Widget>[
                              Text(
                                '最近搜索',
                                style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600,
                                  color: cs.onSurfaceVariant,
                                ),
                              ),
                              const Spacer(),
                              TextButton(
                                style: TextButton.styleFrom(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 8,
                                    vertical: 2,
                                  ),
                                  minimumSize: const Size(0, 26),
                                  tapTargetSize:
                                      MaterialTapTargetSize.shrinkWrap,
                                ),
                                onPressed: () {
                                  widget.manager.clearSearchHistory();
                                  _closeHistoryDropdown();
                                },
                                child: const Text(
                                  '清空',
                                  style: TextStyle(fontSize: 12),
                                ),
                              ),
                            ],
                          ),
                        ),
                        Divider(
                          height: 1,
                          color: cs.outlineVariant.withValues(alpha: 0.45),
                        ),
                        ConstrainedBox(
                          constraints: const BoxConstraints(maxHeight: 260),
                          child: ListView.builder(
                            padding: const EdgeInsets.symmetric(vertical: 4),
                            shrinkWrap: true,
                            itemCount: items.length,
                            itemBuilder: (context, index) {
                              final term = items[index];
                              return InkWell(
                                canRequestFocus: false,
                                onTap: () {
                                  _searchController.text = term;
                                  _searchController.selection =
                                      TextSelection.collapsed(
                                    offset: term.length,
                                  );
                                  _submitSearch(term);
                                },
                                child: Padding(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 14,
                                    vertical: 9,
                                  ),
                                  child: Row(
                                    children: <Widget>[
                                      Icon(
                                        Icons.history_rounded,
                                        size: 16,
                                        color: cs.onSurfaceVariant,
                                      ),
                                      const SizedBox(width: 10),
                                      Expanded(
                                        child: Text(
                                          term,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: TextStyle(
                                            fontSize: 14,
                                            color: cs.onSurface,
                                          ),
                                        ),
                                      ),
                                      IconButton(
                                        icon: Icon(
                                          Icons.close_rounded,
                                          size: 15,
                                          color: cs.onSurfaceVariant,
                                        ),
                                        padding: EdgeInsets.zero,
                                        constraints: const BoxConstraints(
                                          minWidth: 28,
                                          minHeight: 28,
                                        ),
                                        tooltip: '移除',
                                        onPressed: () {
                                          widget.manager
                                              .removeSearchHistoryItem(term);
                                          if (_filteredHistory().isEmpty) {
                                            _closeHistoryDropdown();
                                          }
                                        },
                                      ),
                                    ],
                                  ),
                                ),
                              );
                            },
                          ),
                        ),
                      ],
                    ),
                  ),
                );
              },
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildResultsPanel(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final manager = widget.manager;

    final header = Padding(
      padding: EdgeInsets.fromLTRB(
        widget.isDesktop ? 16 : 2,
        widget.isDesktop ? 14 : 2,
        widget.isDesktop ? 16 : 2,
        widget.isDesktop ? 10 : 8,
      ),
      child: Row(
        children: <Widget>[
          Text(
            '搜索结果',
            style: TextStyle(
              fontSize: 13.5,
              fontWeight: FontWeight.w700,
              color: cs.onSurface,
            ),
          ),
          const Spacer(),
          PillBadge(
            text: '${manager.searchResults.length} 条',
            backgroundColor: cs.surfaceContainerLow,
            foregroundColor: cs.onSurfaceVariant,
            isMono: true,
          ),
        ],
      ),
    );

    final listBody = manager.searchResults.isEmpty
        ? const EmptyStateView(
            icon: Icons.movie_creation_outlined,
            title: '探索与下载动漫',
            subtitle: '输入关键词即可在 4K 影视与 acgbibi 双源高速检索',
          )
        : ListView.separated(
            padding: EdgeInsets.all(widget.isDesktop ? 12 : 0),
            itemCount: manager.searchResults.length,
            separatorBuilder: (_, _) => const SizedBox(height: 8),
            itemBuilder: (context, index) {
              final cartoon = manager.searchResults[index];
              final isSelected = manager.selectedCartoon?.id == cartoon.id;
              final badgeColor = AppTheme.colorByTitle(cartoon.title);
              final initialChar = cartoon.title.isNotEmpty
                  ? cartoon.title.characters.first
                  : '?';
              return Material(
                color: isSelected
                    ? cs.primaryContainer.withValues(alpha: 0.5)
                    : cs.surfaceContainerLowest,
                borderRadius: BorderRadius.circular(14),
                child: InkWell(
                  borderRadius: BorderRadius.circular(14),
                  onTap: () => manager.selectCartoon(cartoon),
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 150),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 12,
                    ),
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(
                        color: isSelected
                            ? cs.primary
                            : cs.outlineVariant.withValues(alpha: 0.8),
                        width: isSelected ? 1.5 : 1,
                      ),
                    ),
                    child: Row(
                      children: <Widget>[
                        Container(
                          width: 40,
                          height: 40,
                          alignment: Alignment.center,
                          decoration: BoxDecoration(
                            gradient: LinearGradient(
                              colors: <Color>[
                                badgeColor,
                                badgeColor.withValues(alpha: 0.78),
                              ],
                              begin: Alignment.topLeft,
                              end: Alignment.bottomRight,
                            ),
                            borderRadius: BorderRadius.circular(11),
                          ),
                          child: Text(
                            initialChar,
                            style: const TextStyle(
                              color: Colors.white,
                              fontWeight: FontWeight.w800,
                              fontSize: 16,
                            ),
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: <Widget>[
                              Text(
                                cartoon.title,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 14.5,
                                  fontWeight: isSelected
                                      ? FontWeight.w700
                                      : FontWeight.w600,
                                  color: isSelected
                                      ? cs.onPrimaryContainer
                                      : cs.onSurface,
                                ),
                              ),
                              const SizedBox(height: 3),
                              Text(
                                cartoon.source.displayName,
                                style: TextStyle(
                                  fontSize: 11.5,
                                  color: cs.onSurfaceVariant,
                                ),
                              ),
                            ],
                          ),
                        ),
                        Icon(
                          Icons.chevron_right_rounded,
                          size: 20,
                          color: isSelected ? cs.primary : cs.onSurfaceVariant,
                        ),
                      ],
                    ),
                  ),
                ),
              );
            },
          );

    if (!widget.isDesktop) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          header,
          Expanded(child: listBody),
        ],
      );
    }

    return DashboardSurfaceCard(
      elevated: true,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          header,
          const Divider(),
          Expanded(child: listBody),
        ],
      ),
    );
  }

  Widget _buildDetailPanel(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final manager = widget.manager;
    final cartoon = manager.selectedCartoon;

    if (cartoon == null) {
      return const DashboardSurfaceCard(
        elevated: true,
        child: EmptyStateView(
          icon: Icons.video_collection_outlined,
          title: '选择一部动漫开始选集',
          subtitle: '在左侧检索结果中点击动漫，即可查看画质与剧集列表',
        ),
      );
    }

    final seasons = <String>[];
    for (final ep in manager.episodes) {
      if (!seasons.contains(ep.seasonTitle)) {
        seasons.add(ep.seasonTitle);
      }
    }
    final activeSeason = _selectedSeason.isEmpty
        ? (seasons.isNotEmpty ? seasons.first : '')
        : _selectedSeason;
    final seasonEps = manager.episodes
        .where((ep) => ep.seasonTitle == activeSeason)
        .toList();

    return DashboardSurfaceCard(
      elevated: true,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Padding(
            padding: widget.isDesktop
                ? const EdgeInsets.fromLTRB(24, 20, 24, 14)
                : const EdgeInsets.fromLTRB(16, 16, 16, 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  cartoon.title,
                  style: (widget.isDesktop
                          ? Theme.of(context).textTheme.headlineSmall
                          : Theme.of(context).textTheme.titleLarge)
                      ?.copyWith(
                    fontWeight: FontWeight.w800,
                    letterSpacing: -0.3,
                  ),
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: <Widget>[
                    PillBadge(
                      icon: Icons.dns_outlined,
                      text: cartoon.source.displayName,
                      backgroundColor: cs.surfaceContainerLow,
                      foregroundColor: cs.onSurfaceVariant,
                    ),
                    if (manager.isFetchingEpisodes) ...<Widget>[
                      const SizedBox(
                        width: 14,
                        height: 14,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      ),
                      Text(
                        '正在加载剧集...',
                        style: TextStyle(
                          fontSize: 12,
                          color: cs.onSurfaceVariant,
                        ),
                      ),
                    ] else ...<Widget>[
                      PillBadge(
                        icon: Icons.layers_outlined,
                        text: '共 ${manager.episodes.length} 集',
                        backgroundColor: cs.secondaryContainer,
                        foregroundColor: cs.onSecondaryContainer,
                      ),
                      if (manager.selectedEpisodes.isNotEmpty)
                        PillBadge(
                          icon: Icons.check_circle_outline_rounded,
                          text: '已选 ${manager.selectedEpisodes.length} 集',
                          backgroundColor: cs.primaryContainer,
                          foregroundColor: cs.onPrimaryContainer,
                        ),
                    ],
                  ],
                ),
              ],
            ),
          ),
          const Divider(),
          Expanded(
            child: SingleChildScrollView(
              padding: EdgeInsets.all(widget.isDesktop ? 20 : 16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Row(
                    children: <Widget>[
                      Icon(
                        Icons.hd_outlined,
                        size: 16,
                        color: cs.onSurfaceVariant,
                      ),
                      const SizedBox(width: 6),
                      Text(
                        '画质选择',
                        style: TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w700,
                          color: cs.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: <Widget>[
                      ChoiceChip(
                        label: const Text('最高画质 (默认)'),
                        selected: manager.selectedResolutionHeight == null,
                        visualDensity: VisualDensity.compact,
                        onSelected: (_) =>
                            manager.setSelectedResolutionHeight(null),
                      ),
                      if (manager.isFetchingResolutions)
                        Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 6,
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: <Widget>[
                              const SizedBox(
                                width: 12,
                                height: 12,
                                child: CircularProgressIndicator(
                                  strokeWidth: 1.8,
                                ),
                              ),
                              const SizedBox(width: 6),
                              Text(
                                '解析画质选项中...',
                                style: TextStyle(
                                  fontSize: 12,
                                  color: cs.onSurfaceVariant,
                                ),
                              ),
                            ],
                          ),
                        )
                      else
                        ...manager.resolutionOptions.map(
                          (opt) => ChoiceChip(
                            label: Text(opt.label),
                            selected:
                                manager.selectedResolutionHeight == opt.height,
                            visualDensity: VisualDensity.compact,
                            onSelected: (_) =>
                                manager.setSelectedResolutionHeight(
                              opt.height,
                            ),
                          ),
                        ),
                    ],
                  ),
                  const SizedBox(height: 18),
                  if (manager.episodes.isNotEmpty) ...<Widget>[
                    Row(
                      children: <Widget>[
                        Container(
                          padding: const EdgeInsets.all(3),
                          decoration: BoxDecoration(
                            color: cs.surfaceContainerLow,
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(
                              color: cs.outlineVariant.withValues(alpha: 0.7),
                            ),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: <Widget>[
                              _modeSegment(
                                context,
                                label: '单选',
                                selected: !_multiSelectMode,
                                onTap: () {
                                  setState(() => _multiSelectMode = false);
                                  if (manager.selectedEpisodes.length > 1) {
                                    final first =
                                        manager.selectedEpisodes.first;
                                    manager.deselectAllEpisodes();
                                    manager.toggleEpisodeSelection(first);
                                  }
                                },
                              ),
                              _modeSegment(
                                context,
                                label: '多选',
                                selected: _multiSelectMode,
                                onTap: () =>
                                    setState(() => _multiSelectMode = true),
                              ),
                            ],
                          ),
                        ),
                        const Spacer(),
                        TextButton(
                          style: TextButton.styleFrom(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 6,
                            ),
                            minimumSize: const Size(0, 34),
                            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                          ),
                          onPressed: () {
                            setState(() => _multiSelectMode = true);
                            manager.selectAllEpisodes(seasonEps);
                          },
                          child: const Text(
                            '全选',
                            style: TextStyle(fontWeight: FontWeight.w600),
                          ),
                        ),
                        const SizedBox(width: 2),
                        TextButton(
                          style: TextButton.styleFrom(
                            foregroundColor: cs.onSurfaceVariant,
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 6,
                            ),
                            minimumSize: const Size(0, 34),
                            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                          ),
                          onPressed: manager.deselectAllEpisodes,
                          child: const Text('清空'),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    if (seasons.length > 1) ...<Widget>[
                      SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        child: Row(
                          children: seasons.map((season) {
                            final clean = season.split('【').first;
                            final label = clean.isEmpty ? '正片' : clean;
                            final isCurrent = activeSeason == season;
                            return Padding(
                              padding: const EdgeInsets.only(right: 8),
                              child: ChoiceChip(
                                label: Text(label),
                                selected: isCurrent,
                                visualDensity: VisualDensity.compact,
                                onSelected: (_) {
                                  setState(() => _selectedSeason = season);
                                  manager.updateResolutionOptionsForSeason(
                                    season,
                                  );
                                },
                              ),
                            );
                          }).toList(),
                        ),
                      ),
                      const SizedBox(height: 12),
                    ],
                    LayoutBuilder(
                      builder: (context, epConstraints) {
                        const spacing = 8.0;
                        final itemWidth = widget.isDesktop
                            ? 60.0
                            : ((epConstraints.maxWidth - spacing * 4) / 5)
                                .clamp(52.0, 88.0);
                        return Wrap(
                          spacing: spacing,
                          runSpacing: spacing,
                          children: List<Widget>.generate(seasonEps.length, (i) {
                            final ep = seasonEps[i];
                            final selected =
                                manager.selectedEpisodes.contains(ep.epNum);
                            final displayNum = i + 1;
                            return Tooltip(
                              message: ep.title,
                              child: Material(
                                color: Colors.transparent,
                                child: InkWell(
                                  borderRadius: BorderRadius.circular(10),
                                  onTap: () {
                                    if (_multiSelectMode) {
                                      manager.toggleEpisodeSelection(ep.epNum);
                                    } else {
                                      final wasSelected = manager
                                          .selectedEpisodes
                                          .contains(ep.epNum);
                                      manager.deselectAllEpisodes();
                                      if (!wasSelected) {
                                        manager.toggleEpisodeSelection(
                                          ep.epNum,
                                        );
                                      }
                                    }
                                  },
                                  child: AnimatedContainer(
                                    duration: const Duration(milliseconds: 140),
                                    width: itemWidth,
                                    padding: const EdgeInsets.symmetric(
                                      vertical: 11,
                                    ),
                                    alignment: Alignment.center,
                                    decoration: BoxDecoration(
                                      color: selected
                                          ? cs.primary
                                          : cs.surfaceContainerLow,
                                      borderRadius: BorderRadius.circular(10),
                                      border: Border.all(
                                        color: selected
                                            ? cs.primary
                                            : cs.outlineVariant
                                                .withValues(alpha: 0.7),
                                      ),
                                      boxShadow: selected
                                          ? <BoxShadow>[
                                              BoxShadow(
                                                color: cs.primary
                                                    .withValues(alpha: 0.25),
                                                blurRadius: 8,
                                                offset: const Offset(0, 2),
                                              ),
                                            ]
                                          : null,
                                    ),
                                    child: Text(
                                      '$displayNum',
                                      style: TextStyle(
                                        fontSize: 13.5,
                                        fontFamily: 'monospace',
                                        fontWeight: selected
                                            ? FontWeight.w700
                                            : FontWeight.w600,
                                        color: selected
                                            ? cs.onPrimary
                                            : cs.onSurface,
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            );
                          }),
                        );
                      },
                    ),
                  ],
                ],
              ),
            ),
          ),
          if (manager.episodes.isNotEmpty) ...<Widget>[
            const Divider(),
            Padding(
              padding: EdgeInsets.symmetric(
                horizontal: widget.isDesktop ? 24 : 16,
                vertical: widget.isDesktop ? 12 : 10,
              ),
              child: Row(
                children: <Widget>[
                  Text(
                    '已选 ${manager.selectedEpisodes.length} 集',
                    style: TextStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w600,
                      color: cs.onSurfaceVariant,
                    ),
                  ),
                  const Spacer(),
                  FilledButton.icon(
                    onPressed: manager.selectedEpisodes.isEmpty
                        ? null
                        : () {
                            manager.startDownloads();
                            widget.onStartDownloadPressed();
                          },
                    icon: const Icon(Icons.download_rounded, size: 18),
                    label: Text(
                      '开始下载 (${manager.selectedEpisodes.length})',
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

  Widget _modeSegment(
    BuildContext context, {
    required String label,
    required bool selected,
    required VoidCallback onTap,
  }) {
    final cs = Theme.of(context).colorScheme;
    return Material(
      color: selected ? cs.surfaceContainerLowest : Colors.transparent,
      borderRadius: BorderRadius.circular(7),
      child: InkWell(
        borderRadius: BorderRadius.circular(7),
        onTap: onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 140),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(7),
            boxShadow: selected ? AppTheme.softShadow(context) : null,
          ),
          child: Text(
            label,
            style: TextStyle(
              fontSize: 12.5,
              fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
              color: selected ? cs.primary : cs.onSurfaceVariant,
            ),
          ),
        ),
      ),
    );
  }
}
