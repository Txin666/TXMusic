#include "flutter_window.h"

#include <optional>

#include "flutter/generated_plugin_registrant.h"
#include "hotkey_native.h"
#include "smtc_native.h"
#include "tray_panel_native.h"

FlutterWindow::FlutterWindow(const flutter::DartProject& project)
    : project_(project) {}

FlutterWindow::~FlutterWindow() {}

bool FlutterWindow::OnCreate() {
  if (!Win32Window::OnCreate()) {
    return false;
  }

  RECT frame = GetClientArea();

  // The size here must match the window dimensions to avoid unnecessary surface
  // creation / destruction in the startup path.
  flutter_controller_ = std::make_unique<flutter::FlutterViewController>(
      frame.right - frame.left, frame.bottom - frame.top, project_);
  // Ensure that basic setup of the controller was successful.
  if (!flutter_controller_->engine() || !flutter_controller_->view()) {
    return false;
  }
  RegisterPlugins(flutter_controller_->engine());
  // 托盘面板是独立引擎窗口，window_manager 在子引擎里不可用（其窗口句柄是
  // 进程级单值），面板的窗口样式与显隐由 runner 侧的专用实现提供。
  TrayPanelNativeInstall();
  // 主窗口接入系统媒体控件：系统「正在播放」浮层 / 锁屏 / 媒体键都走这里。
  SmtcNativeInstall(GetHandle(), flutter_controller_->engine());
  // 电脑全局快捷键：RegisterHotKey 需要主窗口句柄，WM_HOTKEY 也由主窗口接收。
  HotkeyNativeInstall(GetHandle(), flutter_controller_->engine());
  SetChildContent(flutter_controller_->view()->GetNativeWindow());

  flutter_controller_->engine()->SetNextFrameCallback([&]() {
    this->Show();
  });

  // Flutter can complete the first frame before the "show window" callback is
  // registered. The following call ensures a frame is pending to ensure the
  // window is shown. It is a no-op if the first frame hasn't completed yet.
  flutter_controller_->ForceRedraw();

  return true;
}

void FlutterWindow::OnDestroy() {
  // 退出前注销全部全局热键，避免残留在系统里抢别的程序的组合键。
  HotkeyNativeShutdown();
  // 先关 SMTC 会话，否则系统浮层里会留一个已经退出的播放器。
  SmtcNativeShutdown();
  if (flutter_controller_) {
    flutter_controller_ = nullptr;
  }

  Win32Window::OnDestroy();
}

LRESULT
FlutterWindow::MessageHandler(HWND hwnd, UINT const message,
                              WPARAM const wparam,
                              LPARAM const lparam) noexcept {
  // 全局热键先拦：WM_HOTKEY 是 RegisterHotKey 直接投递到主窗口的消息，
  // 命中时回调 Dart 执行动作，不再往下传。
  if (HotkeyNativeHandleWindowMessage(message, wparam, lparam)) {
    return 0;
  }

  // Give Flutter, including plugins, an opportunity to handle window messages.
  if (flutter_controller_) {
    std::optional<LRESULT> result =
        flutter_controller_->HandleTopLevelWindowProc(hwnd, message, wparam,
                                                      lparam);
    if (result) {
      return *result;
    }
  }

  switch (message) {
    case WM_FONTCHANGE:
      flutter_controller_->engine()->ReloadSystemFonts();
      break;
  }

  return Win32Window::MessageHandler(hwnd, message, wparam, lparam);
}
