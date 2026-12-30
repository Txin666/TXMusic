import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../theme/app_palette.dart';
import '../../../theme/app_spacing.dart';
import '../application/update_controller.dart';
import '../domain/app_release.dart';

/// 弹出「检查更新」对话框：版本对比 + 更新说明 + 下载 / 安装入口。
Future<void> showUpdateDialog(BuildContext context, WidgetRef ref) {
  return showDialog<void>(
    context: context,
    barrierDismissible: true,
    builder: (BuildContext dialogContext) => const _UpdateDialog(),
  );
}

class _UpdateDialog extends ConsumerWidget {
  const _UpdateDialog();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final UpdateState state = ref.watch(updateControllerProvider);
    final UpdateController controller = ref.read(
      updateControllerProvider.notifier,
    );
    final ThemeData theme = Theme.of(context);
    final AppRelease? release = state.latest;

    return AlertDialog(
      backgroundColor: context.palette.surface,
      titlePadding: const EdgeInsets.fromLTRB(
        AppSpacing.lg,
        AppSpacing.lg,
        AppSpacing.lg,
        0,
      ),
      contentPadding: const EdgeInsets.fromLTRB(
        AppSpacing.lg,
        AppSpacing.sm,
        AppSpacing.lg,
        0,
      ),
      title: Row(
        children: <Widget>[
          Icon(Icons.system_update_alt, color: context.palette.emphasized),
          const SizedBox(width: AppSpacing.sm),
          Expanded(
            child: Text(
              state.hasUpdate ? '发现新版本' : '检查更新',
              style: theme.textTheme.titleMedium,
            ),
          ),
        ],
      ),
      content: SizedBox(
        width: 460,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            _versionLine(context, state, theme),
            if (state.status == UpdateStatus.checking) ...<Widget>[
              const SizedBox(height: AppSpacing.md),
              const LinearProgressIndicator(minHeight: 4),
              const SizedBox(height: AppSpacing.sm),
              Text('正在获取最新版本…', style: theme.textTheme.bodySmall),
            ],
            if (state.status == UpdateStatus.failed) ...<Widget>[
              const SizedBox(height: AppSpacing.md),
              Text(
                state.message.isEmpty ? '检查更新失败' : state.message,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.error,
                ),
              ),
            ],
            if (release != null && state.hasUpdate) ...<Widget>[
              const SizedBox(height: AppSpacing.md),
              if (release.sizeLabel.isNotEmpty)
                Text(
                  '安装包 ${release.sizeLabel}${release.prerelease ? ' · 预发布' : ''}',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: context.palette.textSecondary,
                  ),
                ),
              if (release.noteLines.isNotEmpty) ...<Widget>[
                const SizedBox(height: AppSpacing.sm),
                Container(
                  constraints: const BoxConstraints(maxHeight: 200),
                  width: double.infinity,
                  padding: const EdgeInsets.all(AppSpacing.md),
                  decoration: BoxDecoration(
                    color: context.palette.background,
                    borderRadius: BorderRadius.circular(AppRadius.sm),
                  ),
                  child: SingleChildScrollView(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: release.noteLines
                          .map(
                            (String line) => Padding(
                              padding: const EdgeInsets.only(bottom: 4),
                              child: Text(line, style: theme.textTheme.bodySmall),
                            ),
                          )
                          .toList(growable: false),
                    ),
                  ),
                ),
              ],
            ],
            if (state.status == UpdateStatus.downloading) ...<Widget>[
              const SizedBox(height: AppSpacing.md),
              LinearProgressIndicator(
                value: state.progress > 0 ? state.progress : null,
                minHeight: 6,
              ),
              const SizedBox(height: AppSpacing.sm),
              Text(
                state.progress > 0
                    ? '正在下载 ${(state.progress * 100).toStringAsFixed(0)}%'
                    : '正在下载…',
                style: theme.textTheme.bodySmall,
              ),
            ],
            if (state.status == UpdateStatus.downloaded) ...<Widget>[
              const SizedBox(height: AppSpacing.md),
              Text(
                '安装包已就绪，启动后将覆盖安装当前版本。',
                style: theme.textTheme.bodySmall,
              ),
            ],
          ],
        ),
      ),
      actions: <Widget>[
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('稍后'),
        ),
        if (release != null &&
            state.hasUpdate &&
            state.status == UpdateStatus.available)
          TextButton(
            onPressed: () async {
              await controller.ignoreCurrent();
              if (context.mounted) {
                Navigator.of(context).pop();
              }
            },
            child: const Text('跳过此版本'),
          ),
        TextButton(
          onPressed: () => controller.openReleasePage(),
          child: const Text('打开发布页'),
        ),
        if (state.status == UpdateStatus.downloaded) ...<Widget>[
          TextButton(
            onPressed: () => controller.revealDownloaded(),
            child: const Text('打开所在文件夹'),
          ),
          FilledButton(
            onPressed: () => controller.installDownloaded(),
            child: const Text('启动安装程序'),
          ),
        ] else if (release != null &&
            state.hasUpdate &&
            state.status != UpdateStatus.downloading)
          FilledButton(
            onPressed: release.hasDownload
                ? () => controller.download()
                : () => controller.openReleasePage(),
            child: Text(release.hasDownload ? '立即下载' : '前往下载'),
          ),
      ],
    );
  }

  Widget _versionLine(BuildContext context, UpdateState state, ThemeData theme) {
    final String current = state.currentVersion;
    final String latest = state.latest?.version ?? '';
    return Row(
      children: <Widget>[
        Text(
          '当前 $current',
          style: theme.textTheme.bodyMedium?.copyWith(
            color: context.palette.textSecondary,
          ),
        ),
        if (latest.isNotEmpty) ...<Widget>[
          const Padding(
            padding: EdgeInsets.symmetric(horizontal: AppSpacing.sm),
            child: Icon(Icons.arrow_forward, size: 14),
          ),
          Text(
            '最新 $latest',
            style: theme.textTheme.bodyMedium?.copyWith(
              color: state.hasUpdate
                  ? context.palette.emphasized
                  : context.palette.textSecondary,
            ),
          ),
        ],
      ],
    );
  }
}
