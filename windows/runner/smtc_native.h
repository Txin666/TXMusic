#ifndef RUNNER_SMTC_NATIVE_H_
#define RUNNER_SMTC_NATIVE_H_

#include <windows.h>

#include <flutter/flutter_engine.h>

// 把主窗口接入 Windows 系统媒体传输控件（SMTC）。
//
// 接入后，系统「正在播放」浮层、锁屏、音量 OSD 与媒体键都能读到当前曲目、
// 歌手、专辑、封面、总时长与播放进度，并把 播放/暂停/上一首/下一首/拖动进度
// 这些操作回传给 Dart 侧。
//
// 必须在窗口创建完成、COM 以 STA 初始化之后（FlutterWindow::OnCreate）调用。
void SmtcNativeInstall(HWND window, flutter::FlutterEngine* engine);

// 退出前调用：关闭 SMTC 会话并解绑事件，避免系统浮层残留一个已死的播放器。
void SmtcNativeShutdown();

#endif  // RUNNER_SMTC_NATIVE_H_
