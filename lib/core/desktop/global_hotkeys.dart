import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'desktop_host.dart';

/// 系统级全局快捷键通道（对应 `windows/runner/hotkey_native.cpp`）。
///
/// 原生侧用 `RegisterHotKey` 把组合键挂到主窗口，收到 `WM_HOTKEY` 后通过
/// [MethodChannel] 回调 `trigger`，由 Dart 侧按 id 派发到对应动作。
///
/// 所有调用都以 [DesktopHost.isSupported] 为门禁：非 Windows 桌面
/// （或测试环境）直接跳过，不会因为缺少原生实现而抛异常。
class GlobalHotkeys {
  GlobalHotkeys._();

  static const MethodChannel _channel = MethodChannel('txmusic/global_hotkeys');

  static bool _available = false;
  static bool _initialized = false;
  static void Function(int id)? _onTrigger;

  /// 原生侧是否就绪（未就绪时注册必定失败，用于设置页提示）。
  static bool get isAvailable => _available;

  /// 建立通道并绑定回调；重复调用幂等。
  static Future<void> initialize({
    required void Function(int id) onTrigger,
  }) async {
    _onTrigger = onTrigger;
    if (_initialized || !DesktopHost.isSupported) {
      return;
    }
    _initialized = true;
    try {
      _channel.setMethodCallHandler(_handleMethodCall);
      _available = await _channel.invokeMethod<bool>('initialize') ?? false;
    } on Object catch (error) {
      _available = false;
      debugPrint('全局快捷键通道初始化失败：$error');
    }
  }

  /// 注册一个动作的全局快捷键，返回是否成功（被其它程序占用时为 false）。
  static Future<bool> register({
    required int id,
    required int virtualKey,
    bool ctrl = false,
    bool alt = false,
    bool shift = false,
    bool win = false,
  }) async {
    if (!DesktopHost.isSupported) {
      // 非 Windows 桌面：没有系统级注册概念，视为无需处理。
      return true;
    }
    if (!_available) {
      return false;
    }
    try {
      final bool? registered = await _channel.invokeMethod<bool>(
        'register',
        <String, Object?>{
          'id': id,
          'virtualKey': virtualKey,
          'ctrl': ctrl,
          'alt': alt,
          'shift': shift,
          'win': win,
        },
      );
      return registered ?? false;
    } on Object catch (error) {
      debugPrint('注册全局快捷键失败(id=$id)：$error');
      return false;
    }
  }

  /// 注销单个动作的全局快捷键（未注册时静默忽略）。
  static Future<void> unregister(int id) async {
    if (!DesktopHost.isSupported || !_available) {
      return;
    }
    try {
      await _channel.invokeMethod<void>('unregister', <String, Object?>{
        'id': id,
      });
    } on Object catch (error) {
      debugPrint('注销全局快捷键失败(id=$id)：$error');
    }
  }

  /// 一次性注销全部全局快捷键（改键位前、退出前调用）。
  static Future<void> unregisterAll() async {
    if (!DesktopHost.isSupported || !_available) {
      return;
    }
    try {
      await _channel.invokeMethod<void>('unregisterAll');
    } on Object catch (error) {
      debugPrint('注销全部全局快捷键失败：$error');
    }
  }

  static Future<void> _handleMethodCall(MethodCall call) async {
    if (call.method != 'trigger') {
      return;
    }
    final Object? arguments = call.arguments;
    if (arguments is! Map) {
      return;
    }
    final Object? id = arguments['id'];
    if (id is num) {
      _onTrigger?.call(id.toInt());
    }
  }
}
