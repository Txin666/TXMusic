import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/constants/app_constants.dart';
import '../../../core/desktop/external_link.dart';
import '../../../core/storage/local_store.dart';
import '../data/update_api.dart';
import '../domain/app_release.dart';

/// 更新流程状态机。
enum UpdateStatus {
  /// 还没查过（或结果已被清掉）。
  idle,

  /// 正在请求版本信息。
  checking,

  /// 已是最新版本。
  upToDate,

  /// 有新版本可装。
  available,

  /// 正在下载安装包。
  downloading,

  /// 安装包已就绪。
  downloaded,

  /// 检查或下载失败。
  failed,
}

@immutable
class UpdateState {
  const UpdateState({
    this.status = UpdateStatus.idle,
    this.currentVersion = '',
    this.latest,
    this.message = '',
    this.progress = 0,
    this.downloadedPath = '',
    this.ignoredVersion = '',
    this.lastCheckedAt,
  });

  final UpdateStatus status;

  /// 当前应用版本（已归一化，`3.2.11`）。
  final String currentVersion;

  /// 远端最新发布；未查到为 null。
  final AppRelease? latest;

  /// 失败原因 / 阶段性提示。
  final String message;

  /// 下载进度 0~1。
  final double progress;

  /// 安装包落盘路径。
  final String downloadedPath;

  /// 用户选择「跳过此版本」的版本号。
  final String ignoredVersion;

  final DateTime? lastCheckedAt;

  bool get isBusy =>
      status == UpdateStatus.checking || status == UpdateStatus.downloading;

  /// 远端版本是否确实比本地新。
  bool get hasUpdate {
    final AppRelease? release = latest;
    if (release == null || release.version.isEmpty) {
      return false;
    }
    return compareVersions(release.version, currentVersion) > 0;
  }

  /// 有更新、且用户没跳过该版本 —— 用于启动时提示。
  bool get shouldNotify =>
      status == UpdateStatus.available &&
      hasUpdate &&
      latest?.version != ignoredVersion;

  UpdateState copyWith({
    UpdateStatus? status,
    String? currentVersion,
    AppRelease? latest,
    String? message,
    double? progress,
    String? downloadedPath,
    String? ignoredVersion,
    DateTime? lastCheckedAt,
  }) {
    return UpdateState(
      status: status ?? this.status,
      currentVersion: currentVersion ?? this.currentVersion,
      latest: latest ?? this.latest,
      message: message ?? this.message,
      progress: progress ?? this.progress,
      downloadedPath: downloadedPath ?? this.downloadedPath,
      ignoredVersion: ignoredVersion ?? this.ignoredVersion,
      lastCheckedAt: lastCheckedAt ?? this.lastCheckedAt,
    );
  }
}

/// 系统更新控制器：检查版本 → 下载安装包 → 拉起安装程序。
///
/// 数据源与落盘策略见 [UpdateApi]；本地只持久化「上次检查时间」与「跳过的版本」，
/// 版本信息每次实时拉取，避免缓存了一条过期发布。
class UpdateController extends Notifier<UpdateState> {
  static const String _stateFileName = 'update_state.json';

  final UpdateApi _api = const UpdateApi();

  @override
  UpdateState build() {
    unawaited(_restore());
    return UpdateState(currentVersion: normalizeVersion(AppConstants.appVersion));
  }

  Future<void> _restore() async {
    final Map<String, dynamic> raw = await LocalStore.readJson(_stateFileName);
    final String ignored = '${raw['ignoredVersion'] ?? ''}';
    final DateTime? checkedAt = DateTime.tryParse(
      '${raw['lastCheckedAt'] ?? ''}',
    );
    if (ignored.isEmpty && checkedAt == null) {
      return;
    }
    state = state.copyWith(
      ignoredVersion: ignored,
      lastCheckedAt: checkedAt,
    );
  }

  Future<void> _persist({String? ignoredVersion, DateTime? lastCheckedAt}) async {
    await LocalStore.writeJson(_stateFileName, <String, dynamic>{
      'ignoredVersion': ignoredVersion ?? state.ignoredVersion,
      'lastCheckedAt': (lastCheckedAt ?? state.lastCheckedAt)
              ?.toIso8601String() ??
          '',
    });
  }

  /// 检查更新。[silent] 为 true 时（启动静默检查）不写失败提示到 UI 文案里。
  ///
  /// 返回值：查到新版本返回该发布，已最新 / 失败返回 null。
  Future<AppRelease?> check({bool silent = false}) async {
    if (state.status == UpdateStatus.checking) {
      return null;
    }
    state = state.copyWith(
      status: UpdateStatus.checking,
      message: silent ? '' : '正在检查更新…',
      progress: 0,
    );
    try {
      final AppRelease release = await _api.fetchLatest();
      final bool newer = compareVersions(release.version, state.currentVersion) > 0;
      final DateTime now = DateTime.now();
      state = state.copyWith(
        status: newer ? UpdateStatus.available : UpdateStatus.upToDate,
        latest: release,
        message: newer
            ? '发现新版本 ${release.version}'
            : '已是最新版本 ${state.currentVersion}',
        lastCheckedAt: now,
        downloadedPath: '',
      );
      await _persist(lastCheckedAt: now);
      return newer ? release : null;
    } on UpdateException catch (error) {
      state = state.copyWith(
        status: UpdateStatus.failed,
        message: error.message,
      );
      return null;
    } on Object catch (error) {
      state = state.copyWith(
        status: UpdateStatus.failed,
        message: '检查更新失败：$error',
      );
      return null;
    }
  }

  /// 下载安装包到本地数据目录的 `updates/` 下。
  Future<bool> download() async {
    final AppRelease? release = state.latest;
    if (release == null) {
      state = state.copyWith(
        status: UpdateStatus.failed,
        message: '还没有版本信息，请先检查更新',
      );
      return false;
    }
    if (state.status == UpdateStatus.downloading) {
      return false;
    }

    final Directory dir = Directory(
      '${LocalStore.fileOf(_stateFileName).parent.path}${Platform.pathSeparator}updates',
    );
    final String fileName = release.downloadName.isNotEmpty
        ? release.downloadName
        : 'TXMusic-Setup-v${release.version}-x64.exe';
    final File target = File('${dir.path}${Platform.pathSeparator}$fileName');

    state = state.copyWith(
      status: UpdateStatus.downloading,
      message: '正在下载 ${release.version}…',
      progress: 0,
    );
    try {
      if (target.existsSync()) {
        // 上次没下完的残包直接丢掉，避免体积对不上。
        try {
          target.deleteSync();
        } on Object catch (error) {
          debugPrint('[update] 清理旧安装包失败：$error');
        }
      }
      await _api.download(
        release,
        target,
        onProgress: (int received, int total) {
          if (total <= 0) {
            state = state.copyWith(progress: 0);
            return;
          }
          final double value = (received / total).clamp(0.0, 1.0);
          if ((value - state.progress).abs() >= 0.01 || value >= 1) {
            state = state.copyWith(progress: value);
          }
        },
      );
      state = state.copyWith(
        status: UpdateStatus.downloaded,
        progress: 1,
        downloadedPath: target.path,
        message: '安装包已下载完成',
      );
      return true;
    } on UpdateException catch (error) {
      state = state.copyWith(
        status: UpdateStatus.failed,
        message: error.message,
      );
      return false;
    } on Object catch (error) {
      state = state.copyWith(
        status: UpdateStatus.failed,
        message: '下载失败：$error',
      );
      return false;
    }
  }

  /// 拉起已下载的安装程序。
  Future<bool> installDownloaded() async {
    final String path = state.downloadedPath;
    if (path.isEmpty) {
      return false;
    }
    final bool ok = await launchLocalFile(path);
    if (!ok) {
      state = state.copyWith(
        status: UpdateStatus.failed,
        message: '启动安装程序失败，可在文件夹中手动打开',
      );
    }
    return ok;
  }

  /// 在资源管理器中定位安装包。
  Future<bool> revealDownloaded() async {
    final String path = state.downloadedPath;
    if (path.isEmpty) {
      return false;
    }
    return revealInExplorer(path);
  }

  /// 打开 GitHub 发布页（下载失败 / 想自己挑包时的兜底）。
  Future<bool> openReleasePage() {
    final String url = state.latest?.pageUrl ?? UpdateApi.releasesPageUrl;
    return openExternalUrl(url);
  }

  /// 跳过当前远端版本，之后的启动静默提示不再打扰。
  Future<void> ignoreCurrent() async {
    final String version = state.latest?.version ?? '';
    if (version.isEmpty) {
      return;
    }
    state = state.copyWith(ignoredVersion: version);
    await _persist(ignoredVersion: version);
  }

  /// 收掉一次提示，回到可再次检查的状态。
  void dismiss() {
    if (state.status == UpdateStatus.available) {
      return;
    }
    state = state.copyWith(status: UpdateStatus.idle, message: '');
  }
}

final updateControllerProvider =
    NotifierProvider<UpdateController, UpdateState>(UpdateController.new);
