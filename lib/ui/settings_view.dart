import 'package:file_selector/file_selector.dart';
import 'package:material_ui/material_ui.dart';

import '../services/download_manager.dart';
import 'widgets/common_widgets.dart';

class SettingsPane extends StatelessWidget {
  const SettingsPane({
    super.key,
    required this.manager,
    this.isDesktop = true,
  });

  final DownloadManager manager;
  final bool isDesktop;

  Future<void> _pickDirectory(BuildContext context) async {
    final path = await getDirectoryPath(
      initialDirectory: manager.downloadDirectoryPath,
    );
    if (path != null && path.isNotEmpty) {
      await manager.setDownloadDirectory(path);
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 960),
        child: ListView(
          padding: EdgeInsets.all(isDesktop ? 28 : 16),
          children: <Widget>[
            Text(
              '系统设置',
              style: (isDesktop
                      ? Theme.of(context).textTheme.headlineMedium
                      : Theme.of(context).textTheme.headlineSmall)
                  ?.copyWith(
                fontWeight: FontWeight.w800,
                letterSpacing: -0.5,
              ),
            ),
            SizedBox(height: isDesktop ? 20 : 14),
            DashboardSurfaceCard(
              elevated: true,
              padding: EdgeInsets.all(isDesktop ? 22 : 16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  _sectionHeader(
                    context,
                    icon: Icons.folder_rounded,
                    color: cs.primary,
                    title: '下载目录',
                  ),
                  const SizedBox(height: 12),
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 12,
                    ),
                    decoration: BoxDecoration(
                      color: cs.surfaceContainerLow,
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: isDesktop
                        ? Row(
                            children: <Widget>[
                              Icon(
                                Icons.folder_outlined,
                                size: 18,
                                color: cs.primary,
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Text(
                                  manager.downloadDirectoryPath.isEmpty
                                      ? '正在获取默认目录...'
                                      : manager.downloadDirectoryPath,
                                  style: TextStyle(
                                    fontFamily: 'monospace',
                                    fontSize: 12.5,
                                    color: cs.onSurface,
                                  ),
                                ),
                              ),
                              const SizedBox(width: 12),
                              FilledButton.tonalIcon(
                                onPressed: () => _pickDirectory(context),
                                icon: const Icon(
                                  Icons.folder_open_rounded,
                                  size: 16,
                                ),
                                label: const Text('更改目录'),
                              ),
                            ],
                          )
                        : Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: <Widget>[
                              Row(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: <Widget>[
                                  Padding(
                                    padding: const EdgeInsets.only(top: 2),
                                    child: Icon(
                                      Icons.folder_outlined,
                                      size: 17,
                                      color: cs.primary,
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  Expanded(
                                    child: Text(
                                      manager.downloadDirectoryPath.isEmpty
                                          ? '正在获取默认目录...'
                                          : manager.downloadDirectoryPath,
                                      style: TextStyle(
                                        fontFamily: 'monospace',
                                        fontSize: 12,
                                        height: 1.4,
                                        color: cs.onSurface,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 12),
                              SizedBox(
                                width: double.infinity,
                                child: FilledButton.tonalIcon(
                                  onPressed: () => _pickDirectory(context),
                                  icon: const Icon(
                                    Icons.folder_open_rounded,
                                    size: 16,
                                  ),
                                  label: const Text('更改目录'),
                                ),
                              ),
                            ],
                          ),
                  ),
                ],
              ),
            ),
            SizedBox(height: isDesktop ? 16 : 12),
            DashboardSurfaceCard(
              elevated: true,
              padding: EdgeInsets.all(isDesktop ? 22 : 16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  _sectionHeader(
                    context,
                    icon: Icons.bolt_rounded,
                    color: cs.tertiary,
                    title: '下载并发',
                  ),
                  const SizedBox(height: 16),
                  Row(
                    children: <Widget>[
                      const Text(
                        '单任务分片并发线程',
                        style: TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const Spacer(),
                      _monoPill(context, '${manager.maxWorkers} 线程'),
                    ],
                  ),
                  Slider(
                    value: manager.maxWorkers.toDouble(),
                    min: 1,
                    max: 64,
                    divisions: 63,
                    label: '${manager.maxWorkers}',
                    onChanged: (val) => manager.setMaxWorkers(val.round()),
                  ),
                  const SizedBox(height: 8),
                  Divider(color: cs.outlineVariant.withValues(alpha: 0.6)),
                  const SizedBox(height: 14),
                  Row(
                    children: <Widget>[
                      const Text(
                        '同时下载剧集任务数',
                        style: TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const Spacer(),
                      _monoPill(
                        context,
                        '${manager.maxConcurrentDownloads} 任务',
                      ),
                    ],
                  ),
                  Slider(
                    value: manager.maxConcurrentDownloads.toDouble(),
                    min: 1,
                    max: 8,
                    divisions: 7,
                    label: '${manager.maxConcurrentDownloads}',
                    onChanged: (val) =>
                        manager.setMaxConcurrentDownloads(val.round()),
                  ),
                ],
              ),
            ),
            SizedBox(height: isDesktop ? 16 : 12),
            DashboardSurfaceCard(
              elevated: true,
              padding: EdgeInsets.all(isDesktop ? 22 : 16),
              child: isDesktop
                  ? Row(
                      children: <Widget>[
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: <Widget>[
                              _sectionHeader(
                                context,
                                icon: Icons.palette_rounded,
                                color: cs.primary,
                                title: '主题外观',
                              ),
                              const SizedBox(height: 6),
                              Text(
                                '默认跟随系统，也可手动切换浅色或深色外观',
                                style: TextStyle(
                                  fontSize: 12.5,
                                  color: cs.onSurfaceVariant,
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 16),
                        _buildThemeSegmentedButton(),
                      ],
                    )
                  : Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        _sectionHeader(
                          context,
                          icon: Icons.palette_rounded,
                          color: cs.primary,
                          title: '主题外观',
                        ),
                        const SizedBox(height: 6),
                        Text(
                          '默认跟随系统，也可手动切换浅色或深色外观',
                          style: TextStyle(
                            fontSize: 12,
                            color: cs.onSurfaceVariant,
                          ),
                        ),
                        const SizedBox(height: 14),
                        SizedBox(
                          width: double.infinity,
                          child: _buildThemeSegmentedButton(),
                        ),
                      ],
                    ),
            ),
            SizedBox(height: isDesktop ? 16 : 12),
            DashboardSurfaceCard(
              padding: EdgeInsets.symmetric(
                horizontal: isDesktop ? 22 : 16,
                vertical: 14,
              ),
              child: Row(
                children: <Widget>[
                  Icon(
                    Icons.info_outline_rounded,
                    size: 18,
                    color: cs.onSurfaceVariant,
                  ),
                  const SizedBox(width: 10),
                  const Text(
                    'AnimeGet',
                    style: TextStyle(fontWeight: FontWeight.w600),
                  ),
                  const Spacer(),
                  PillBadge(
                    text: 'v1.0.1',
                    backgroundColor: cs.surfaceContainerLow,
                    foregroundColor: cs.onSurfaceVariant,
                    isMono: true,
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _sectionHeader(
    BuildContext context, {
    required IconData icon,
    required Color color,
    required String title,
  }) {
    return Row(
      children: <Widget>[
        Container(
          width: 30,
          height: 30,
          decoration: BoxDecoration(
            color: color.withValues(alpha: 0.12),
            borderRadius: BorderRadius.circular(8),
          ),
          child: Icon(icon, size: 17, color: color),
        ),
        const SizedBox(width: 10),
        Text(
          title,
          style: const TextStyle(
            fontSize: 15,
            fontWeight: FontWeight.w700,
          ),
        ),
      ],
    );
  }

  Widget _buildThemeSegmentedButton() {
    return SegmentedButton<ThemeMode>(
      showSelectedIcon: false,
      segments: const <ButtonSegment<ThemeMode>>[
        ButtonSegment<ThemeMode>(
          value: ThemeMode.system,
          icon: Icon(Icons.contrast_rounded, size: 16),
          label: Text('系统'),
        ),
        ButtonSegment<ThemeMode>(
          value: ThemeMode.light,
          icon: Icon(Icons.light_mode_rounded, size: 16),
          label: Text('浅色'),
        ),
        ButtonSegment<ThemeMode>(
          value: ThemeMode.dark,
          icon: Icon(Icons.dark_mode_rounded, size: 16),
          label: Text('深色'),
        ),
      ],
      selected: <ThemeMode>{manager.themeMode},
      onSelectionChanged: (selection) {
        if (selection.isNotEmpty) {
          manager.setThemeMode(selection.first);
        }
      },
    );
  }

  Widget _monoPill(BuildContext context, String text) {
    final cs = Theme.of(context).colorScheme;
    return PillBadge(
      text: text,
      backgroundColor: cs.primaryContainer,
      foregroundColor: cs.onPrimaryContainer,
      isMono: true,
    );
  }
}
