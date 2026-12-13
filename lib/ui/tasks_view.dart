import 'dart:io';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../models/anime_models.dart';
import '../services/download_manager.dart';
import 'theme.dart';
import 'widgets/common_widgets.dart';

enum _TaskFilter {
  all('全部'),
  active('进行中'),
  completed('已完成'),
  attention('暂停/异常');

  const _TaskFilter(this.label);
  final String label;
}

class TasksPane extends StatefulWidget {
  const TasksPane({
    super.key,
    required this.manager,
    required this.isDesktop,
    this.showMobileDetail = false,
    this.onMobileDetailChanged,
  });

  final DownloadManager manager;
  final bool isDesktop;
  final bool showMobileDetail;
  final ValueChanged<bool>? onMobileDetailChanged;

  @override
  State<TasksPane> createState() => _TasksPaneState();
}

class _TasksPaneState extends State<TasksPane> {
  String? _selectedTaskId;
  bool _localShowMobileDetail = false;
  bool _isSelectionMode = false;
  final Set<String> _selectedIds = <String>{};
  _TaskFilter _filter = _TaskFilter.all;

  bool get _isShowingMobileDetail => widget.onMobileDetailChanged != null
      ? widget.showMobileDetail
      : _localShowMobileDetail;

  void _setMobileDetail(bool show) {
    if (widget.onMobileDetailChanged != null) {
      widget.onMobileDetailChanged!(show);
    } else {
      setState(() => _localShowMobileDetail = show);
    }
  }

  List<DownloadTask> _filteredTasks(List<DownloadTask> all) {
    switch (_filter) {
      case _TaskFilter.all:
        return all;
      case _TaskFilter.active:
        return all
            .where((t) => t.isActive || t.phase == DownloadPhase.queued)
            .toList();
      case _TaskFilter.completed:
        return all.where((t) => t.phase == DownloadPhase.completed).toList();
      case _TaskFilter.attention:
        return all
            .where(
              (t) =>
                  t.phase == DownloadPhase.paused ||
                  t.phase == DownloadPhase.failed,
            )
            .toList();
    }
  }

  @override
  Widget build(BuildContext context) {
    final allTasks = widget.manager.downloadTasks;
    final tasks = _filteredTasks(allTasks);
    final selectedTask =
        tasks.where((t) => t.id == _selectedTaskId).firstOrNull ??
            (tasks.isNotEmpty ? tasks.first : null);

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
          child: widget.isDesktop
              ? Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: <Widget>[
                    SizedBox(
                      width: 390,
                      child: _buildTaskList(
                        context,
                        allTasks,
                        tasks,
                        selectedTask,
                      ),
                    ),
                    const SizedBox(width: 18),
                    Expanded(child: _buildTaskDetail(context, selectedTask)),
                  ],
                )
              : (_isShowingMobileDetail && selectedTask != null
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
                            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                          ),
                          onPressed: () => _setMobileDetail(false),
                          icon: const Icon(
                            Icons.arrow_back_ios_new_rounded,
                            size: 15,
                          ),
                          label: const Text(
                            '返回任务列表',
                            style: TextStyle(fontWeight: FontWeight.w600),
                          ),
                        ),
                        const SizedBox(height: 8),
                        Expanded(child: _buildTaskDetail(context, selectedTask)),
                      ],
                    )
                  : _buildTaskList(context, allTasks, tasks, selectedTask)),
        ),
      ),
    );
  }

  Widget _buildTaskList(
    BuildContext context,
    List<DownloadTask> allTasks,
    List<DownloadTask> tasks,
    DownloadTask? selectedTask,
  ) {
    final cs = Theme.of(context).colorScheme;
    final success = AppTheme.successColor(context);
    final manager = widget.manager;
    final hasActive = allTasks.any(
      (t) => t.isActive || t.phase == DownloadPhase.queued,
    );
    final hasCompleted = allTasks.any(
      (t) => t.phase == DownloadPhase.completed,
    );

    int countForFilter(_TaskFilter f) {
      return switch (f) {
        _TaskFilter.all => allTasks.length,
        _TaskFilter.active => allTasks
            .where((t) => t.isActive || t.phase == DownloadPhase.queued)
            .length,
        _TaskFilter.completed =>
          allTasks.where((t) => t.phase == DownloadPhase.completed).length,
        _TaskFilter.attention => allTasks
            .where(
              (t) =>
                  t.phase == DownloadPhase.paused ||
                  t.phase == DownloadPhase.failed,
            )
            .length,
      };
    }

    final compactBtnStyle = TextButton.styleFrom(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      minimumSize: const Size(0, 32),
      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
    );

    final listContent = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Padding(
          padding: EdgeInsets.fromLTRB(
            widget.isDesktop ? 16 : 2,
            widget.isDesktop ? 14 : 2,
            widget.isDesktop ? 10 : 0,
            8,
          ),
          child: _isSelectionMode
              ? Row(
                  children: <Widget>[
                    Text(
                      '已选 ${_selectedIds.length} 项',
                      style: Theme.of(context)
                          .textTheme
                          .titleMedium
                          ?.copyWith(fontWeight: FontWeight.w800),
                    ),
                    const Spacer(),
                    TextButton(
                      style: compactBtnStyle,
                      onPressed: () {
                        setState(() {
                          final visibleIds = tasks.map((t) => t.id).toSet();
                          final allSelected = visibleIds.isNotEmpty &&
                              visibleIds.every(_selectedIds.contains);
                          if (allSelected) {
                            _selectedIds.removeAll(visibleIds);
                          } else {
                            _selectedIds.addAll(visibleIds);
                          }
                        });
                      },
                      child: Text(
                        tasks.isNotEmpty &&
                                tasks.every((t) => _selectedIds.contains(t.id))
                            ? '取消全选'
                            : '全选',
                      ),
                    ),
                    TextButton.icon(
                      style: compactBtnStyle.copyWith(
                        foregroundColor: WidgetStatePropertyAll<Color>(
                          _selectedIds.isEmpty
                              ? cs.onSurfaceVariant.withValues(alpha: 0.4)
                              : cs.error,
                        ),
                      ),
                      onPressed: _selectedIds.isEmpty
                          ? null
                          : () {
                              final selectedTasks = allTasks
                                  .where((t) => _selectedIds.contains(t.id))
                                  .toList();
                              _confirmDeleteTasks(context, selectedTasks);
                            },
                      icon: const Icon(Icons.delete_outline_rounded, size: 17),
                      label: Text('删除 (${_selectedIds.length})'),
                    ),
                    TextButton(
                      style: compactBtnStyle,
                      onPressed: () => setState(() {
                        _isSelectionMode = false;
                        _selectedIds.clear();
                      }),
                      child: const Text('完成'),
                    ),
                  ],
                )
              : Row(
                  children: <Widget>[
                    Text(
                      '下载队列',
                      style: Theme.of(context)
                          .textTheme
                          .titleMedium
                          ?.copyWith(fontWeight: FontWeight.w800),
                    ),
                    const SizedBox(width: 8),
                    PillBadge(
                      text: '${allTasks.length}',
                      backgroundColor: cs.surfaceContainerLow,
                      foregroundColor: cs.onSurfaceVariant,
                      isMono: true,
                    ),
                    const Spacer(),
                    if (allTasks.isNotEmpty)
                      IconButton(
                        tooltip: '多选删除',
                        icon: const Icon(Icons.checklist_rounded, size: 20),
                        onPressed: () => setState(() {
                          _isSelectionMode = true;
                          _selectedIds.clear();
                        }),
                      ),
                    if (hasActive)
                      IconButton(
                        tooltip: '全部暂停',
                        icon: const Icon(
                          Icons.pause_circle_outline_rounded,
                          size: 20,
                        ),
                        onPressed: manager.pauseAllTasks,
                      ),
                    if (allTasks.any((t) => t.phase == DownloadPhase.paused))
                      IconButton(
                        tooltip: '全部继续',
                        icon: const Icon(
                          Icons.play_circle_outline_rounded,
                          size: 20,
                        ),
                        onPressed: manager.resumeAllTasks,
                      ),
                    if (hasCompleted)
                      IconButton(
                        tooltip: '清除已完成',
                        icon: const Icon(
                          Icons.cleaning_services_outlined,
                          size: 19,
                        ),
                        onPressed: () => _confirmClearCompleted(context),
                      ),
                  ],
                ),
        ),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          padding: EdgeInsets.fromLTRB(
            widget.isDesktop ? 16 : 2,
            0,
            widget.isDesktop ? 16 : 2,
            10,
          ),
          child: Row(
            children: _TaskFilter.values.map((f) {
              final count = countForFilter(f);
              final labelText = count > 0 ? '${f.label} $count' : f.label;
              return Padding(
                padding: const EdgeInsets.only(right: 6),
                child: FilterChip(
                  label: Text(
                    labelText,
                    style: TextStyle(fontSize: widget.isDesktop ? 13 : 12),
                  ),
                  labelPadding: EdgeInsets.symmetric(
                    horizontal: widget.isDesktop ? 6 : 2,
                  ),
                  padding: EdgeInsets.symmetric(
                    horizontal: widget.isDesktop ? 8 : 4,
                  ),
                  selected: _filter == f,
                  onSelected: (_) => setState(() => _filter = f),
                  visualDensity: VisualDensity.compact,
                ),
              );
            }).toList(),
          ),
        ),
        if (widget.isDesktop) const Divider(),
        Expanded(
          child: tasks.isEmpty
              ? EmptyStateView(
                  icon: Icons.download_for_offline_outlined,
                  title: allTasks.isEmpty ? '暂无下载任务' : '当前筛选下无任务',
                  subtitle: allTasks.isEmpty ? '在「搜索」页选择剧集即可加入高速队列' : null,
                )
              : ListView.separated(
                  padding: EdgeInsets.all(widget.isDesktop ? 12 : 0),
                  itemCount: tasks.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 10),
                  itemBuilder: (context, index) {
                    final task = tasks[index];
                    return ListenableBuilder(
                      listenable: task,
                      builder: (context, _) {
                        final isChecked =
                            _isSelectionMode && _selectedIds.contains(task.id);
                        final isSelected = isChecked ||
                            (!_isSelectionMode &&
                                widget.isDesktop &&
                                selectedTask?.id == task.id);
                        final progressColor = switch (task.phase) {
                          DownloadPhase.completed => success,
                          DownloadPhase.failed => cs.error,
                          DownloadPhase.paused => cs.outline,
                          _ => cs.primary,
                        };
                        final subtitleText =
                            task.phase == DownloadPhase.completed
                                ? '已完成 · ${task.source.displayName}'
                                : task.statusDescription;

                        return Material(
                          color: isSelected
                              ? cs.primaryContainer.withValues(alpha: 0.48)
                              : cs.surfaceContainerLowest,
                          borderRadius: BorderRadius.circular(16),
                          child: InkWell(
                            borderRadius: BorderRadius.circular(16),
                            onLongPress: () {
                              HapticFeedback.selectionClick();
                              setState(() {
                                _isSelectionMode = true;
                                _selectedIds.add(task.id);
                              });
                            },
                            onTap: () {
                              if (_isSelectionMode) {
                                setState(() {
                                  if (_selectedIds.contains(task.id)) {
                                    _selectedIds.remove(task.id);
                                  } else {
                                    _selectedIds.add(task.id);
                                  }
                                });
                                return;
                              }
                              setState(() {
                                _selectedTaskId = task.id;
                              });
                              if (!widget.isDesktop) {
                                _setMobileDetail(true);
                              }
                            },
                            child: AnimatedContainer(
                              duration: const Duration(milliseconds: 150),
                              padding: const EdgeInsets.fromLTRB(
                                14,
                                12,
                                10,
                                10,
                              ),
                              decoration: BoxDecoration(
                                borderRadius: BorderRadius.circular(16),
                                border: Border.all(
                                  color: isSelected
                                      ? cs.primary
                                      : cs.outlineVariant
                                          .withValues(alpha: 0.8),
                                  width: isSelected ? 1.6 : 1,
                                ),
                                boxShadow: isSelected || widget.isDesktop
                                    ? null
                                    : AppTheme.softShadow(context),
                              ),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: <Widget>[
                                  Row(
                                    children: <Widget>[
                                      Expanded(
                                        child: Text(
                                          '${task.cartoonTitle} - ${task.episodeTitle}',
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: const TextStyle(
                                            fontSize: 14,
                                            fontWeight: FontWeight.w700,
                                          ),
                                        ),
                                      ),
                                      if (task.activeConnections > 0) ...<Widget>[
                                        const SizedBox(width: 6),
                                        Container(
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 7,
                                            vertical: 2.5,
                                          ),
                                          decoration: BoxDecoration(
                                            color: cs.secondaryContainer,
                                            borderRadius:
                                                BorderRadius.circular(999),
                                          ),
                                          child: Row(
                                            mainAxisSize: MainAxisSize.min,
                                            children: <Widget>[
                                              Icon(
                                                Icons.hub_outlined,
                                                size: 11,
                                                color: cs.onSecondaryContainer,
                                              ),
                                              const SizedBox(width: 3),
                                              Text(
                                                '${task.activeConnections}',
                                                style: TextStyle(
                                                  fontSize: 10.5,
                                                  fontFamily: 'monospace',
                                                  color:
                                                      cs.onSecondaryContainer,
                                                  fontWeight: FontWeight.w700,
                                                ),
                                              ),
                                            ],
                                          ),
                                        ),
                                      ],
                                      if (task.downloadSpeed.isNotEmpty) ...<Widget>[
                                        const SizedBox(width: 6),
                                        Container(
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 7,
                                            vertical: 2.5,
                                          ),
                                          decoration: BoxDecoration(
                                            color: cs.primaryContainer,
                                            borderRadius:
                                                BorderRadius.circular(999),
                                          ),
                                          child: Text(
                                            task.downloadSpeed,
                                            style: TextStyle(
                                              fontSize: 10.5,
                                              fontFamily: 'monospace',
                                              color: cs.onPrimaryContainer,
                                              fontWeight: FontWeight.w700,
                                            ),
                                          ),
                                        ),
                                      ],
                                    ],
                                  ),
                                  const SizedBox(height: 10),
                                  ClipRRect(
                                    borderRadius: BorderRadius.circular(999),
                                    child: LinearProgressIndicator(
                                      value: task.progress,
                                      minHeight: 5,
                                      color: progressColor,
                                      backgroundColor: cs.surfaceContainer,
                                    ),
                                  ),
                                  const SizedBox(height: 6),
                                  Row(
                                    children: <Widget>[
                                      Expanded(
                                        child: Text(
                                          subtitleText,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: TextStyle(
                                            fontSize: 12,
                                            color: task.phase ==
                                                    DownloadPhase.failed
                                                ? cs.error
                                                : cs.onSurfaceVariant,
                                          ),
                                        ),
                                      ),
                                      _taskActionButtons(context, task),
                                    ],
                                  ),
                                ],
                              ),
                            ),
                          ),
                        );
                      },
                    );
                  },
                ),
        ),
      ],
    );

    if (!widget.isDesktop) {
      return listContent;
    }

    return DashboardSurfaceCard(elevated: true, child: listContent);
  }

  Widget _taskActionButtons(BuildContext context, DownloadTask task) {
    final cs = Theme.of(context).colorScheme;
    final manager = widget.manager;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        if (task.phase == DownloadPhase.downloading ||
            task.phase == DownloadPhase.parsing)
          IconButton(
            icon: const Icon(Icons.pause_rounded, size: 19),
            tooltip: '暂停',
            visualDensity: VisualDensity.compact,
            onPressed: () => manager.pauseTask(task),
          ),
        if (task.phase == DownloadPhase.paused)
          IconButton(
            icon: const Icon(Icons.play_arrow_rounded, size: 20),
            tooltip: '继续',
            visualDensity: VisualDensity.compact,
            onPressed: () => manager.resumeTask(task),
          ),
        if (task.phase == DownloadPhase.failed)
          IconButton(
            icon: const Icon(Icons.refresh_rounded, size: 19),
            tooltip: '重试',
            visualDensity: VisualDensity.compact,
            onPressed: () => manager.retryTask(task),
          ),
        if (task.phase == DownloadPhase.completed) ...<Widget>[
          IconButton(
            icon: Icon(
              Icons.play_circle_outline_rounded,
              size: 20,
              color: cs.primary,
            ),
            tooltip: '播放视频',
            visualDensity: VisualDensity.compact,
            onPressed: () => manager.openVideoFile(task.outputPath),
          ),
          IconButton(
            icon: const Icon(Icons.folder_open_rounded, size: 19),
            tooltip: '打开所在目录',
            visualDensity: VisualDensity.compact,
            onPressed: () => manager.openInFileManager(task.outputPath),
          ),
        ],
        IconButton(
          icon: Icon(
            Icons.delete_outline_rounded,
            size: 19,
            color: cs.onSurfaceVariant,
          ),
          tooltip: '删除',
          visualDensity: VisualDensity.compact,
          onPressed: () => _confirmDeleteTask(context, task),
        ),
      ],
    );
  }

  Widget _buildTaskDetail(BuildContext context, DownloadTask? task) {
    final cs = Theme.of(context).colorScheme;
    final success = AppTheme.successColor(context);

    if (task == null) {
      return const DashboardSurfaceCard(
        elevated: true,
        child: EmptyStateView(
          icon: Icons.analytics_outlined,
          title: '选择任务查看详情',
          subtitle: '点击左侧队列中的任务即可查看实时连接、直链地址与分片网格',
        ),
      );
    }

    return ListenableBuilder(
      listenable: task,
      builder: (context, _) {
        final progressColor = switch (task.phase) {
          DownloadPhase.completed => success,
          DownloadPhase.failed => cs.error,
          DownloadPhase.paused => cs.outline,
          _ => cs.primary,
        };
        final pctText = '${(task.progress * 100).toStringAsFixed(0)}%';

        return DashboardSurfaceCard(
          elevated: true,
          padding: EdgeInsets.all(widget.isDesktop ? 24 : 16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Text(
                '${task.cartoonTitle} — ${task.episodeTitle}',
                style: (widget.isDesktop
                        ? Theme.of(context).textTheme.headlineSmall
                        : Theme.of(context).textTheme.titleLarge)
                    ?.copyWith(
                  fontWeight: FontWeight.w800,
                  letterSpacing: -0.3,
                ),
              ),
              const SizedBox(height: 10),
              _buildTaskMetaBadges(context, task),
              const SizedBox(height: 12),
              _buildTaskStatusRow(context, task),
              if (task.phase == DownloadPhase.completed) ...<Widget>[
                const SizedBox(height: 12),
                Wrap(
                  spacing: 10,
                  runSpacing: 8,
                  children: <Widget>[
                    FilledButton.icon(
                      onPressed: () =>
                          widget.manager.openVideoFile(task.outputPath),
                      icon: const Icon(Icons.play_arrow_rounded, size: 18),
                      label: const Text('播放视频'),
                    ),
                    FilledButton.tonalIcon(
                      onPressed: () =>
                          widget.manager.openInFileManager(task.outputPath),
                      icon: const Icon(Icons.folder_open_rounded, size: 18),
                      label: const Text('打开所在目录'),
                    ),
                  ],
                ),
              ],
              const SizedBox(height: 16),
              Row(
                children: <Widget>[
                  Expanded(
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(999),
                      child: LinearProgressIndicator(
                        value: task.progress,
                        minHeight: 7,
                        color: progressColor,
                        backgroundColor: cs.surfaceContainer,
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Text(
                    pctText,
                    style: TextStyle(
                      fontSize: 12,
                      fontFamily: 'monospace',
                      fontWeight: FontWeight.w700,
                      color: progressColor,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              Expanded(
                child: SingleChildScrollView(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      if (task.resolvedUrl != null) ...<Widget>[
                        Row(
                          children: <Widget>[
                            Text(
                              '直链地址',
                              style: TextStyle(
                                fontSize: 12.5,
                                fontWeight: FontWeight.w700,
                                color: cs.onSurfaceVariant,
                              ),
                            ),
                            const Spacer(),
                            TextButton.icon(
                              style: TextButton.styleFrom(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 8,
                                  vertical: 2,
                                ),
                                minimumSize: const Size(0, 28),
                                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                              ),
                              onPressed: () {
                                Clipboard.setData(
                                  ClipboardData(text: task.resolvedUrl!),
                                );
                                ScaffoldMessenger.of(context)
                                  ..hideCurrentSnackBar()
                                  ..showSnackBar(
                                    const SnackBar(
                                      content: Text('已复制直链地址'),
                                      duration: Duration(seconds: 2),
                                    ),
                                  );
                              },
                              icon: const Icon(Icons.copy_rounded, size: 14),
                              label: const Text(
                                '复制',
                                style: TextStyle(fontSize: 12),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 6),
                        Container(
                          width: double.infinity,
                          padding: const EdgeInsets.all(12),
                          decoration: BoxDecoration(
                            color: cs.surfaceContainerLow,
                            borderRadius: BorderRadius.circular(12),
                          ),
                          child: SelectableText(
                            task.resolvedUrl!,
                            style: const TextStyle(
                              fontSize: 11.5,
                              height: 1.4,
                              fontFamily: 'monospace',
                            ),
                          ),
                        ),
                        const SizedBox(height: 18),
                      ],
                      if (task.segmentsStatus.isNotEmpty) ...<Widget>[
                        Row(
                          children: <Widget>[
                            Text(
                              '分片状态 (${task.completedCount}/${task.totalCount})',
                              style: TextStyle(
                                fontSize: 12.5,
                                fontWeight: FontWeight.w700,
                                color: cs.onSurface,
                              ),
                            ),
                            const Spacer(),
                            _legendDot(context, success, '完成'),
                            const SizedBox(width: 8),
                            _legendDot(context, cs.surfaceContainerHigh, '待下'),
                            const SizedBox(width: 8),
                            _legendDot(context, cs.error, '失败'),
                          ],
                        ),
                        const SizedBox(height: 10),
                        Wrap(
                          spacing: 4,
                          runSpacing: 4,
                          children: task.segmentsStatus.map((state) {
                            final Color color;
                            switch (state) {
                              case SegmentState.downloaded:
                                color = success;
                              case SegmentState.failed:
                                color = cs.error;
                              case SegmentState.pending:
                                color = cs.surfaceContainerHigh;
                            }
                            return Container(
                              width: 11,
                              height: 11,
                              decoration: BoxDecoration(
                                color: color,
                                borderRadius: BorderRadius.circular(3),
                              ),
                            );
                          }).toList(),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _legendDot(BuildContext context, Color color, String label) {
    final cs = Theme.of(context).colorScheme;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        Container(
          width: 8,
          height: 8,
          decoration: BoxDecoration(
            color: color,
            borderRadius: BorderRadius.circular(2),
          ),
        ),
        const SizedBox(width: 4),
        Text(
          label,
          style: TextStyle(fontSize: 11, color: cs.onSurfaceVariant),
        ),
      ],
    );
  }

  Widget _buildTaskMetaBadges(BuildContext context, DownloadTask task) {
    final cs = Theme.of(context).colorScheme;
    final success = AppTheme.successColor(context);
    final (IconData phaseIcon, String phaseLabel, Color bg, Color fg) =
        switch (task.phase) {
      DownloadPhase.completed => (
          Icons.check_circle_outline_rounded,
          '下载成功',
          success.withValues(alpha: 0.14),
          success,
        ),
      DownloadPhase.failed => (
          Icons.error_outline_rounded,
          '下载失败',
          cs.errorContainer,
          cs.onErrorContainer,
        ),
      DownloadPhase.paused => (
          Icons.pause_circle_outline_rounded,
          '已暂停',
          cs.surfaceContainer,
          cs.onSurfaceVariant,
        ),
      DownloadPhase.downloading => (
          Icons.downloading_rounded,
          '下载中',
          cs.primaryContainer,
          cs.onPrimaryContainer,
        ),
      DownloadPhase.merging || DownloadPhase.remuxing => (
          Icons.movie_creation_outlined,
          task.phase == DownloadPhase.merging ? '合并中' : '转码中',
          cs.tertiaryContainer,
          cs.onTertiaryContainer,
        ),
      DownloadPhase.parsing => (
          Icons.manage_search_rounded,
          '解析中',
          cs.secondaryContainer,
          cs.onSecondaryContainer,
        ),
      DownloadPhase.queued => (
          Icons.schedule_rounded,
          '等待中',
          cs.surfaceContainer,
          cs.onSurfaceVariant,
        ),
    };

    return Wrap(
      spacing: 8,
      runSpacing: 6,
      children: <Widget>[
        PillBadge(
          icon: Icons.dns_outlined,
          text: task.source.displayName,
          backgroundColor: cs.surfaceContainerLow,
          foregroundColor: cs.onSurfaceVariant,
          borderColor: cs.outlineVariant.withValues(alpha: 0.8),
        ),
        PillBadge(
          icon: phaseIcon,
          text: phaseLabel,
          backgroundColor: bg,
          foregroundColor: fg,
        ),
        if (task.isActive || task.activeConnections > 0)
          PillBadge(
            icon: Icons.hub_outlined,
            text: '${task.activeConnections}',
            backgroundColor: cs.secondaryContainer,
            foregroundColor: cs.onSecondaryContainer,
            isMono: true,
          ),
        if (task.downloadSpeed.isNotEmpty)
          PillBadge(
            icon: Icons.speed_rounded,
            text: task.downloadSpeed,
            backgroundColor: cs.primaryContainer,
            foregroundColor: cs.onPrimaryContainer,
            isMono: true,
          ),
      ],
    );
  }

  Future<void> _confirmDeleteTask(
    BuildContext context,
    DownloadTask task,
  ) {
    return _confirmDeleteTasks(context, <DownloadTask>[task]);
  }

  Future<void> _confirmDeleteTasks(
    BuildContext context,
    List<DownloadTask> tasks,
  ) async {
    if (tasks.isEmpty) return;
    final hasLocalFile = tasks.any(
      (t) =>
          t.outputPath != null &&
          t.outputPath!.isNotEmpty &&
          File(t.outputPath!).existsSync(),
    );
    var deleteLocalFile = false;
    final message = tasks.length == 1
        ? '确定要删除「${tasks.first.cartoonTitle} - ${tasks.first.episodeTitle}」吗？'
        : '确定要删除选中的 ${tasks.length} 个任务吗？';

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) {
        return StatefulBuilder(
          builder: (context, setDialogState) {
            return AlertDialog(
              title: const Text('确认删除任务'),
              content: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text(message),
                  if (hasLocalFile) ...<Widget>[
                    const SizedBox(height: 12),
                    CheckboxListTile(
                      contentPadding: EdgeInsets.zero,
                      controlAffinity: ListTileControlAffinity.leading,
                      title: const Text('同时删除本地视频文件'),
                      value: deleteLocalFile,
                      onChanged: (val) => setDialogState(
                        () => deleteLocalFile = val ?? false,
                      ),
                    ),
                  ],
                ],
              ),
              actions: <Widget>[
                TextButton(
                  onPressed: () => Navigator.of(dialogContext).pop(false),
                  child: const Text('取消'),
                ),
                FilledButton(
                  onPressed: () => Navigator.of(dialogContext).pop(true),
                  child: const Text('删除'),
                ),
              ],
            );
          },
        );
      },
    );

    if (confirmed == true) {
      widget.manager.deleteTasks(tasks, deleteFile: deleteLocalFile);
      if (mounted) {
        setState(() {
          for (final t in tasks) {
            _selectedIds.remove(t.id);
          }
          if (_selectedIds.isEmpty) {
            _isSelectionMode = false;
          }
        });
      }
    }
  }

  Future<void> _confirmClearCompleted(BuildContext context) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('清除已完成任务'),
        content: const Text('确定要清除所有已完成的任务记录吗？（不会删除本地视频文件）'),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('清除'),
          ),
        ],
      ),
    );
    if (confirmed == true) {
      widget.manager.clearCompletedTasks();
    }
  }

  Widget _buildTaskStatusRow(BuildContext context, DownloadTask task) {
    final cs = Theme.of(context).colorScheme;
    if (task.phase == DownloadPhase.completed &&
        task.outputPath != null &&
        task.outputPath!.isNotEmpty) {
      return Container(
        width: double.infinity,
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        decoration: BoxDecoration(
          color: cs.surfaceContainerLow,
          borderRadius: BorderRadius.circular(12),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Padding(
              padding: const EdgeInsets.only(top: 1),
              child: Icon(
                Icons.folder_outlined,
                size: 16,
                color: cs.primary,
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: SelectableText(
                task.outputPath!,
                style: TextStyle(
                  fontSize: 12,
                  height: 1.4,
                  fontFamily: 'monospace',
                  color: cs.onSurface,
                ),
              ),
            ),
          ],
        ),
      );
    }

    final isError = task.phase == DownloadPhase.failed;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Padding(
          padding: const EdgeInsets.only(top: 2),
          child: Icon(
            isError ? Icons.error_outline_rounded : Icons.info_outline_rounded,
            size: 16,
            color: isError ? cs.error : cs.onSurfaceVariant,
          ),
        ),
        const SizedBox(width: 6),
        Expanded(
          child: Text(
            task.statusDescription,
            style: TextStyle(
              fontSize: 13,
              color: isError ? cs.error : cs.onSurfaceVariant,
            ),
          ),
        ),
      ],
    );
  }
}
