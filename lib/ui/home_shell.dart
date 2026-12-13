import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../models/anime_models.dart';
import '../services/download_manager.dart';
import 'search_view.dart';
import 'settings_view.dart';
import 'tasks_view.dart';
import 'theme.dart';

class HomeShell extends StatefulWidget {
  const HomeShell({super.key, required this.manager});

  final DownloadManager manager;

  @override
  State<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends State<HomeShell> {
  int _selectedIndex = 0;
  bool _showMobileTaskDetail = false;
  DateTime? _lastBackPressedAt;

  void _handleBackNavigation(BuildContext context, bool isDesktop) {
    final manager = widget.manager;

    if (!isDesktop && _selectedIndex == 0 && manager.selectedCartoon != null) {
      manager.clearSelectedCartoon();
      return;
    }

    if (!isDesktop && _selectedIndex == 1 && _showMobileTaskDetail) {
      setState(() => _showMobileTaskDetail = false);
      return;
    }

    if (_selectedIndex != 0) {
      setState(() {
        _selectedIndex = 0;
        _showMobileTaskDetail = false;
      });
      return;
    }

    final now = DateTime.now();
    if (_lastBackPressedAt == null ||
        now.difference(_lastBackPressedAt!) > const Duration(seconds: 2)) {
      _lastBackPressedAt = now;
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          const SnackBar(
            content: Text('再按一次返回桌面'),
            duration: Duration(seconds: 2),
            behavior: SnackBarBehavior.floating,
          ),
        );
      return;
    }

    SystemNavigator.pop();
  }

  void _jumpToTasks() {
    setState(() {
      _selectedIndex = 1;
      _showMobileTaskDetail = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final manager = widget.manager;
    final activeOrQueuedCount = manager.downloadTasks
        .where((t) => t.isActive || t.phase == DownloadPhase.queued)
        .length;

    return LayoutBuilder(
      builder: (context, constraints) {
        final isDesktop = constraints.maxWidth >= 900;

        final bodyContent = AnimatedSwitcher(
          duration: const Duration(milliseconds: 220),
          switchInCurve: Curves.easeOutCubic,
          switchOutCurve: Curves.easeInCubic,
          transitionBuilder: (child, animation) {
            return FadeTransition(
              opacity: animation,
              child: SlideTransition(
                position: Tween<Offset>(
                  begin: const Offset(0, 0.015),
                  end: Offset.zero,
                ).animate(animation),
                child: child,
              ),
            );
          },
          child: KeyedSubtree(
            key: ValueKey<int>(_selectedIndex),
            child: switch (_selectedIndex) {
              0 => SearchPane(
                  manager: manager,
                  isDesktop: isDesktop,
                  onStartDownloadPressed: _jumpToTasks,
                ),
              1 => TasksPane(
                  manager: manager,
                  isDesktop: isDesktop,
                  showMobileDetail: _showMobileTaskDetail,
                  onMobileDetailChanged: (show) =>
                      setState(() => _showMobileTaskDetail = show),
                ),
              _ => SettingsPane(
                  manager: manager,
                  isDesktop: isDesktop,
                ),
            },
          ),
        );

        final scaffold = isDesktop
            ? Scaffold(
                body: Column(
                  children: <Widget>[
                    _buildDesktopTopBar(context, activeOrQueuedCount),
                    Expanded(child: bodyContent),
                  ],
                ),
              )
            : Scaffold(
                appBar: AppBar(
                  backgroundColor: cs.surface,
                  elevation: 0,
                  scrolledUnderElevation: 0,
                  toolbarHeight: 58,
                  shape: Border(
                    bottom: BorderSide(
                      color: cs.outlineVariant.withValues(alpha: 0.7),
                    ),
                  ),
                  title: Row(
                    children: <Widget>[
                      _brandIcon(context, size: 32),
                      const SizedBox(width: 10),
                      Text(
                        'AnimeGet',
                        style: TextStyle(
                          fontSize: 19,
                          fontWeight: FontWeight.w800,
                          letterSpacing: -0.5,
                          color: cs.onSurface,
                        ),
                      ),
                    ],
                  ),
                  actions: <Widget>[
                    if (activeOrQueuedCount > 0)
                      Padding(
                        padding: const EdgeInsets.only(right: 4),
                        child: _buildSpeedCapsule(
                          context,
                          isActive: true,
                          compact: true,
                          onTap: _jumpToTasks,
                        ),
                      ),
                    IconButton(
                      icon: Icon(
                        _themeModeIcon(manager.themeMode),
                        size: 21,
                        color: cs.onSurfaceVariant,
                      ),
                      tooltip: _themeModeTooltip(manager.themeMode),
                      onPressed: manager.cycleThemeMode,
                    ),
                    const SizedBox(width: 4),
                  ],
                ),
                body: bodyContent,
                bottomNavigationBar: DecoratedBox(
                  decoration: BoxDecoration(
                    border: Border(
                      top: BorderSide(
                        color: cs.outlineVariant.withValues(alpha: 0.8),
                      ),
                    ),
                  ),
                  child: NavigationBar(
                    selectedIndex: _selectedIndex,
                    onDestinationSelected: (idx) => setState(() {
                      _selectedIndex = idx;
                      if (idx != 1) {
                        _showMobileTaskDetail = false;
                      }
                    }),
                    destinations: <NavigationDestination>[
                      const NavigationDestination(
                        icon: Icon(Icons.search_rounded),
                        selectedIcon: Icon(Icons.search_rounded),
                        label: '搜索',
                      ),
                      NavigationDestination(
                        icon: activeOrQueuedCount > 0
                            ? Badge.count(
                                count: activeOrQueuedCount,
                                child: const Icon(Icons.downloading_rounded),
                              )
                            : const Icon(Icons.downloading_rounded),
                        selectedIcon: activeOrQueuedCount > 0
                            ? Badge.count(
                                count: activeOrQueuedCount,
                                child: const Icon(Icons.download_done_rounded),
                              )
                            : const Icon(Icons.download_done_rounded),
                        label: '任务',
                      ),
                      const NavigationDestination(
                        icon: Icon(Icons.tune_rounded),
                        selectedIcon: Icon(Icons.tune_rounded),
                        label: '设置',
                      ),
                    ],
                  ),
                ),
              );

        return PopScope(
          canPop: false,
          onPopInvokedWithResult: (didPop, _) {
            if (didPop) return;
            _handleBackNavigation(context, isDesktop);
          },
          child: scaffold,
        );
      },
    );
  }

  Widget _brandIcon(BuildContext context, {double size = 36}) {
    return SizedBox(
      width: size,
      height: size,
      child: Image.asset(
        'assets/icon/app_icon.png',
        width: size,
        height: size,
        fit: BoxFit.contain,
        filterQuality: FilterQuality.medium,
      ),
    );
  }

  Widget _buildSpeedCapsule(
    BuildContext context, {
    required bool isActive,
    required bool compact,
    required VoidCallback onTap,
  }) {
    final cs = Theme.of(context).colorScheme;
    final success = AppTheme.successColor(context);
    return Material(
      color: isActive
          ? cs.primaryContainer.withValues(alpha: 0.65)
          : cs.surfaceContainerLow,
      borderRadius: BorderRadius.circular(999),
      child: InkWell(
        borderRadius: BorderRadius.circular(999),
        onTap: onTap,
        child: Container(
          height: compact ? 32 : 36,
          constraints: BoxConstraints(minWidth: compact ? 84 : 122),
          padding: EdgeInsets.symmetric(horizontal: compact ? 10 : 12),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(999),
            border: Border.all(
              color: isActive
                  ? cs.primary.withValues(alpha: 0.35)
                  : cs.outlineVariant.withValues(alpha: 0.8),
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Container(
                width: 6,
                height: 6,
                decoration: BoxDecoration(
                  color: isActive ? success : cs.outline,
                  shape: BoxShape.circle,
                ),
              ),
              const SizedBox(width: 6),
              Icon(
                Icons.arrow_downward_rounded,
                size: compact ? 12 : 13,
                color: isActive ? cs.primary : cs.onSurfaceVariant,
              ),
              const SizedBox(width: 4),
              Text(
                widget.manager.currentDownloadSpeedString,
                maxLines: 1,
                overflow: TextOverflow.clip,
                style: TextStyle(
                  fontSize: compact ? 11 : 12,
                  fontFamily: 'monospace',
                  fontFeatures: const <FontFeature>[
                    FontFeature.tabularFigures(),
                  ],
                  fontWeight: FontWeight.w700,
                  color: isActive ? cs.onPrimaryContainer : cs.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildDesktopTopBar(BuildContext context, int activeOrQueuedCount) {
    final cs = Theme.of(context).colorScheme;
    final manager = widget.manager;

    return Container(
      height: 64,
      padding: const EdgeInsets.symmetric(horizontal: 24),
      decoration: BoxDecoration(
        color: cs.surfaceContainerLowest,
        border: Border(
          bottom: BorderSide(color: cs.outlineVariant.withValues(alpha: 0.85)),
        ),
      ),
      child: Row(
        children: <Widget>[
          _brandIcon(context, size: 36),
          const SizedBox(width: 12),
          Text(
            'AnimeGet',
            style: TextStyle(
              fontSize: 19,
              fontWeight: FontWeight.w800,
              letterSpacing: -0.5,
              color: cs.onSurface,
            ),
          ),
          const Spacer(),
          Container(
            padding: const EdgeInsets.all(4),
            decoration: BoxDecoration(
              color: cs.surfaceContainerLow,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(
                color: cs.outlineVariant.withValues(alpha: 0.7),
              ),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                _navSegment(
                  context,
                  index: 0,
                  icon: Icons.search_rounded,
                  label: '搜索与选集',
                ),
                const SizedBox(width: 2),
                _navSegment(
                  context,
                  index: 1,
                  icon: Icons.downloading_rounded,
                  label: '下载任务',
                  badgeCount: activeOrQueuedCount,
                ),
                const SizedBox(width: 2),
                _navSegment(
                  context,
                  index: 2,
                  icon: Icons.tune_rounded,
                  label: '系统设置',
                ),
              ],
            ),
          ),
          const Spacer(),
          _buildSpeedCapsule(
            context,
            isActive: activeOrQueuedCount > 0,
            compact: false,
            onTap: _jumpToTasks,
          ),
          const SizedBox(width: 10),
          Container(
            width: 36,
            height: 36,
            decoration: BoxDecoration(
              color: cs.surfaceContainerLow,
              shape: BoxShape.circle,
              border: Border.all(
                color: cs.outlineVariant.withValues(alpha: 0.8),
              ),
            ),
            child: IconButton(
              padding: EdgeInsets.zero,
              tooltip: _themeModeTooltip(manager.themeMode),
              icon: Icon(
                _themeModeIcon(manager.themeMode),
                size: 18,
                color: cs.onSurfaceVariant,
              ),
              onPressed: manager.cycleThemeMode,
            ),
          ),
        ],
      ),
    );
  }

  IconData _themeModeIcon(ThemeMode mode) {
    return switch (mode) {
      ThemeMode.system => Icons.contrast_rounded,
      ThemeMode.light => Icons.light_mode_rounded,
      ThemeMode.dark => Icons.dark_mode_rounded,
    };
  }

  String _themeModeTooltip(ThemeMode mode) {
    return switch (mode) {
      ThemeMode.system => '主题：跟随系统 (点击切换)',
      ThemeMode.light => '主题：浅色模式 (点击切换)',
      ThemeMode.dark => '主题：深色模式 (点击切换)',
    };
  }

  Widget _navSegment(
    BuildContext context, {
    required int index,
    required IconData icon,
    required String label,
    int badgeCount = 0,
  }) {
    final cs = Theme.of(context).colorScheme;
    final selected = _selectedIndex == index;
    return Material(
      color: selected ? cs.surfaceContainerLowest : Colors.transparent,
      borderRadius: BorderRadius.circular(10),
      child: InkWell(
        borderRadius: BorderRadius.circular(10),
        onTap: () => setState(() => _selectedIndex = index),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 160),
          height: 34,
          padding: const EdgeInsets.symmetric(horizontal: 14),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(10),
            boxShadow: selected ? AppTheme.softShadow(context) : null,
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Icon(
                icon,
                size: 16,
                color: selected ? cs.primary : cs.onSurfaceVariant,
              ),
              const SizedBox(width: 6),
              Text(
                label,
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                  color: selected ? cs.onSurface : cs.onSurfaceVariant,
                ),
              ),
              if (badgeCount > 0) ...<Widget>[
                const SizedBox(width: 6),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 6,
                    vertical: 1,
                  ),
                  decoration: BoxDecoration(
                    color: cs.primary,
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Text(
                    '$badgeCount',
                    style: TextStyle(
                      fontSize: 10.5,
                      fontFamily: 'monospace',
                      fontWeight: FontWeight.bold,
                      color: cs.onPrimary,
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
