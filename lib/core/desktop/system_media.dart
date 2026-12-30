import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../../features/player/domain/playback_state.dart';
import '../../features/song/domain/song.dart';
import 'desktop_host.dart';

/// 系统媒体控件（SMTC / System Media Transport Controls）封装。
///
/// 接入后 Windows 的「正在播放」浮层、锁屏媒体卡、音量 OSD 与键盘媒体键
/// 都能读到当前曲目、歌手、专辑、封面、总时长与播放进度；这些系统组件上的
/// 播放 / 暂停 / 上一首 / 下一首 / 拖动进度会经通道回到 Dart，由统一的
/// [PlayerController] 执行，行为与托盘面板、任务栏缩略图按钮完全一致。
///
/// 原生实现见 `windows/runner/smtc_native.cpp`，通道名为 `txmusic/system_media`。
/// 注意：SMTC 协议本身只提供 标题 / 歌手 / 专辑 / 封面 / 时间轴，没有歌词字段，
/// 系统浮层不会、也无法显示歌词；歌词仍只在应用内呈现。
class SystemMedia {
  SystemMedia._();

  static const MethodChannel _channel = MethodChannel('txmusic/system_media');

  /// 原生侧是否接入成功。初始化失败（例如 SMTC 被策略禁用）时保持 false，
  /// 后续所有同步都直接跳过，不去打一条条无效的通道调用。
  static bool _available = false;
  static bool _initializing = false;

  /// 是否已经向系统发布会话（有曲目）。用于判断退出前 / 清空时是否需要通知。
  static bool _published = false;

  static VoidCallback? _onPlay;
  static VoidCallback? _onPause;
  static VoidCallback? _onPrevious;
  static VoidCallback? _onNext;
  static void Function(Duration position)? _onSeek;

  // 以下均为「已下发给原生」的镜像值，用来去重：播放进度每几百毫秒就会推一次，
  // 元数据和状态没变时不该反复跨通道；时间轴也只在跳变超过 1 秒时才补发。
  static String? _appliedTitle;
  static String? _appliedArtist;
  static String? _appliedAlbum;
  static String? _appliedCoverUrl;
  static String? _appliedStatus;
  static bool? _appliedCanNext;
  static bool? _appliedCanPrevious;
  static int _appliedPositionMs = -1;
  static int _appliedDurationMs = -1;

  static bool get isAvailable => _available;

  /// 主窗口初始化时调用一次。
  ///
  /// 回调由外层（`AppWindowFrame`）注入，指向同一个 PlayerController，
  /// 因此系统侧操作与 UI 侧操作不会出现两套状态。
  static Future<void> initialize({
    required VoidCallback onPlay,
    required VoidCallback onPause,
    required VoidCallback onPrevious,
    required VoidCallback onNext,
    required void Function(Duration position) onSeek,
  }) async {
    if (!DesktopHost.isSupported) {
      return;
    }
    _onPlay = onPlay;
    _onPause = onPause;
    _onPrevious = onPrevious;
    _onNext = onNext;
    _onSeek = onSeek;

    if (_initializing || _available) {
      return;
    }
    _initializing = true;
    try {
      _channel.setMethodCallHandler(_handleMethodCall);
      final bool ok =
          await _channel.invokeMethod<bool>('initialize') ?? false;
      _available = ok;
      if (!ok) {
        debugPrint('系统媒体控件接入失败：原生侧未就绪');
      }
    } on Object catch (error, stack) {
      _available = false;
      debugPrint('系统媒体控件接入失败：$error\n$stack');
    } finally {
      _initializing = false;
    }
  }

  /// 播放状态变化时同步到系统媒体控件。
  ///
  /// 元数据 / 状态 / 时间轴三类字段各自去重，只有真正变化的字段才会下发。
  static Future<void> sync(PlaybackSnapshot snapshot) async {
    if (!_available) {
      return;
    }
    final Song? song = snapshot.currentSong;
    if (song == null) {
      if (_published) {
        await clear();
      }
      return;
    }

    final Map<String, Object?> args = <String, Object?>{};

    final String title = song.title;
    final String artist = song.artist;
    final String album = song.album;
    final String coverUrl = song.coverUrl ?? '';
    if (title != _appliedTitle ||
        artist != _appliedArtist ||
        album != _appliedAlbum ||
        coverUrl != _appliedCoverUrl) {
      args['title'] = title;
      args['artist'] = artist;
      args['album'] = album;
      args['coverUrl'] = coverUrl;
      _appliedTitle = title;
      _appliedArtist = artist;
      _appliedAlbum = album;
      _appliedCoverUrl = coverUrl;
    }

    final String status = _statusOf(snapshot);
    // 单曲队列 + 顺序播放时「上一首 / 下一首」点了没反应，系统面板上就不该亮。
    final bool canNext =
        snapshot.queue.length > 1 || snapshot.repeatMode != RepeatMode.none;
    final bool canPrevious = canNext;
    if (status != _appliedStatus ||
        canNext != _appliedCanNext ||
        canPrevious != _appliedCanPrevious) {
      args['status'] = status;
      args['canNext'] = canNext;
      args['canPrevious'] = canPrevious;
      _appliedStatus = status;
      _appliedCanNext = canNext;
      _appliedCanPrevious = canPrevious;
    }

    final int positionMs = snapshot.position.inMilliseconds;
    final int durationMs = snapshot.duration.inMilliseconds;
    // 进度回调很密，1 秒内的变化系统那边看不出来，直接略过；
    // 换了曲子（时长变化）或状态切换时则立即补一次准确位置。
    final bool timelineJumped =
        durationMs != _appliedDurationMs ||
        _appliedPositionMs < 0 ||
        (positionMs - _appliedPositionMs).abs() >= 1000 ||
        args.containsKey('status');
    if (timelineJumped) {
      args['positionMs'] = positionMs;
      args['durationMs'] = durationMs;
      _appliedPositionMs = positionMs;
      _appliedDurationMs = durationMs;
    }

    if (args.isEmpty) {
      return;
    }
    _published = true;
    try {
      await _channel.invokeMethod<void>('update', args);
    } on Object catch (error) {
      debugPrint('系统媒体控件同步失败：$error');
    }
  }

  /// 关闭系统媒体会话（清空当前曲目信息并禁用按钮）。
  static Future<void> clear() async {
    if (!_available) {
      return;
    }
    _published = false;
    _appliedTitle = null;
    _appliedArtist = null;
    _appliedAlbum = null;
    _appliedCoverUrl = null;
    _appliedStatus = null;
    _appliedCanNext = null;
    _appliedCanPrevious = null;
    _appliedPositionMs = -1;
    _appliedDurationMs = -1;
    try {
      await _channel.invokeMethod<void>('clear');
    } on Object catch (error) {
      debugPrint('系统媒体控件清空失败：$error');
    }
  }

  static String _statusOf(PlaybackSnapshot snapshot) {
    switch (snapshot.status) {
      case PlaybackStatus.playing:
        return 'playing';
      case PlaybackStatus.loadingUrl:
      case PlaybackStatus.buffering:
        return 'changing';
      case PlaybackStatus.idle:
        return 'stopped';
      case PlaybackStatus.paused:
      case PlaybackStatus.completed:
      case PlaybackStatus.error:
        return 'paused';
    }
  }

  static Future<Object?> _handleMethodCall(MethodCall call) async {
    final Object? arguments = call.arguments;
    final Map<Object?, Object?>? map = arguments is Map
        ? arguments.cast<Object?, Object?>()
        : null;
    switch (call.method) {
      case 'button':
        final Object? button = map?['button'];
        switch (button) {
          case 'play':
            _onPlay?.call();
          case 'pause':
          case 'stop':
            _onPause?.call();
          case 'next':
            _onNext?.call();
          case 'previous':
            _onPrevious?.call();
        }
      case 'seek':
        final Object? raw = map?['positionMs'];
        if (raw is num) {
          _onSeek?.call(Duration(milliseconds: raw.round()));
        }
    }
    return null;
  }
}
