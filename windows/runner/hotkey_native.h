#ifndef RUNNER_HOTKEY_NATIVE_H_
#define RUNNER_HOTKEY_NATIVE_H_

#include <windows.h>

#include <flutter/flutter_engine.h>

// 电脑全局快捷键的原生实现（Windows `RegisterHotKey`）。
//
// 与 SMTC 一致，通道由 runner 侧自己创建，不走插件注册表：
// 需要在 `FlutterWindow::OnCreate` 里传入主窗口句柄与 Flutter 引擎，
// 在 `OnDestroy` 里调用 Shutdown 注销全部热键。
void HotkeyNativeInstall(HWND window, flutter::FlutterEngine* engine);

// 注销全部热键并断开通道；重复调用安全。
void HotkeyNativeShutdown();

// 主窗口消息钩子：命中 `WM_HOTKEY` 时回调 Dart 并返回 true，
// 其它消息返回 false 交由 Flutter / 默认窗口过程处理。
bool HotkeyNativeHandleWindowMessage(UINT const message,
                                     WPARAM const wparam,
                                     LPARAM const lparam);

#endif  // RUNNER_HOTKEY_NATIVE_H_
