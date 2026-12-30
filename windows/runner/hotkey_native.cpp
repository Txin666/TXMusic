#include "hotkey_native.h"

#include <flutter/encodable_value.h>
#include <flutter/method_channel.h>
#include <flutter/plugin_registrar_windows.h>
#include <flutter/standard_method_codec.h>

#include <map>
#include <memory>
#include <string>
#include <variant>

namespace {

// Dart 侧 `lib/core/desktop/global_hotkeys.dart` 使用同名通道。
constexpr char kChannelName[] = "txmusic/global_hotkeys";

#ifndef MOD_NOREPEAT
// Windows 7 之前的 SDK 头里没有这个修饰位；按住不放时系统会按系统设置重复
// 投递 WM_HOTKEY，这里显式补上定义以保证「长按不重复触发」。
constexpr UINT MOD_NOREPEAT = 0x4000;
#endif

HWND g_window = nullptr;
bool g_installed = false;
std::shared_ptr<flutter::MethodChannel<flutter::EncodableValue>> g_channel;

// 已注册的热键：Dart 侧传入的 id -> 虚拟键码（用于重复注册时覆盖）。
std::map<int, int> g_registered;

const flutter::EncodableValue* FindValue(const flutter::EncodableMap& map,
                                         const char* key) {
  const auto iterator = map.find(flutter::EncodableValue(key));
  if (iterator == map.end()) {
    return nullptr;
  }
  return &iterator->second;
}

bool ReadInt(const flutter::EncodableMap& map, const char* key, int* out) {
  const flutter::EncodableValue* value = FindValue(map, key);
  if (value == nullptr) {
    return false;
  }
  if (const int32_t* int32_value = std::get_if<int32_t>(value)) {
    *out = *int32_value;
    return true;
  }
  // Dart 侧用 `int` 传参，标准编解码可能还原成 int32 或 int64，两种都接受。
  if (const int64_t* int64_value = std::get_if<int64_t>(value)) {
    *out = static_cast<int>(*int64_value);
    return true;
  }
  return false;
}

bool ReadBool(const flutter::EncodableMap& map, const char* key) {
  const flutter::EncodableValue* value = FindValue(map, key);
  if (value == nullptr || !std::holds_alternative<bool>(*value)) {
    return false;
  }
  return std::get<bool>(*value);
}

void EmitToDart(const char* method, flutter::EncodableMap arguments) {
  if (!g_channel) {
    return;
  }
  g_channel->InvokeMethod(method, std::make_unique<flutter::EncodableValue>(
                                      std::move(arguments)));
}

// 把 Dart 侧的修饰键布尔值翻译成 `RegisterHotKey` 的 MOD_* 位。
UINT BuildModifiers(const flutter::EncodableMap& arguments) {
  UINT modifiers = MOD_NOREPEAT;
  if (ReadBool(arguments, "ctrl")) {
    modifiers |= MOD_CONTROL;
  }
  if (ReadBool(arguments, "alt")) {
    modifiers |= MOD_ALT;
  }
  if (ReadBool(arguments, "shift")) {
    modifiers |= MOD_SHIFT;
  }
  if (ReadBool(arguments, "win")) {
    modifiers |= MOD_WIN;
  }
  return modifiers;
}

void UnregisterAll() {
  if (g_window == nullptr) {
    g_registered.clear();
    return;
  }
  for (const auto& entry : g_registered) {
    ::UnregisterHotKey(g_window, entry.first);
  }
  g_registered.clear();
}

void RegisterHotkey(const flutter::MethodCall<flutter::EncodableValue>& call,
                    std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>>
                        result) {
  const auto* arguments = std::get_if<flutter::EncodableMap>(call.arguments());
  int id = 0;
  int virtual_key = 0;
  if (arguments == nullptr || !ReadInt(*arguments, "id", &id) ||
      !ReadInt(*arguments, "virtualKey", &virtual_key) || id <= 0 ||
      virtual_key <= 0 || g_window == nullptr) {
    result->Success(flutter::EncodableValue(false));
    return;
  }

  // 幂等：同一个 id 先注销再注册，改键位不会残留旧组合键。
  ::UnregisterHotKey(g_window, id);
  g_registered.erase(id);

  const UINT modifiers = BuildModifiers(*arguments);
  const BOOL registered = ::RegisterHotKey(g_window, id, modifiers,
                                           static_cast<UINT>(virtual_key));
  if (registered) {
    g_registered[id] = virtual_key;
  }
  result->Success(flutter::EncodableValue(registered != FALSE));
}

void UnregisterOne(
    const flutter::MethodCall<flutter::EncodableValue>& call,
    std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result) {
  const auto* arguments = std::get_if<flutter::EncodableMap>(call.arguments());
  int id = 0;
  if (arguments != nullptr && ReadInt(*arguments, "id", &id) && id > 0 &&
      g_window != nullptr) {
    ::UnregisterHotKey(g_window, id);
    g_registered.erase(id);
  }
  result->Success();
}

void HandleMethodCall(
    const flutter::MethodCall<flutter::EncodableValue>& call,
    std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result) {
  const std::string& method = call.method_name();
  if (method == "initialize") {
    // 窗口句柄就绪才算可用，Dart 侧据此提示「不支持全局快捷键」。
    result->Success(flutter::EncodableValue(g_window != nullptr));
    return;
  }
  if (method == "register") {
    RegisterHotkey(call, std::move(result));
    return;
  }
  if (method == "unregister") {
    UnregisterOne(call, std::move(result));
    return;
  }
  if (method == "unregisterAll") {
    UnregisterAll();
    result->Success();
    return;
  }
  result->NotImplemented();
}

}  // namespace

void HotkeyNativeInstall(HWND window, flutter::FlutterEngine* engine) {
  if (g_installed || window == nullptr || engine == nullptr) {
    return;
  }
  g_window = window;

  auto registrar_reference = engine->GetRegistrarForPlugin("HotkeyNative");
  auto* registrar = flutter::PluginRegistrarManager::GetInstance()
                        ->GetRegistrar<flutter::PluginRegistrarWindows>(
                            registrar_reference);
  if (registrar == nullptr) {
    // 拿不到 registrar 时不阻断启动：Dart 侧 initialize 会返回 false。
    g_window = nullptr;
    return;
  }

  g_channel = std::make_shared<
      flutter::MethodChannel<flutter::EncodableValue>>(
      registrar->messenger(), kChannelName,
      &flutter::StandardMethodCodec::GetInstance());
  g_channel->SetMethodCallHandler(HandleMethodCall);
  g_installed = true;
}

void HotkeyNativeShutdown() {
  if (!g_installed && g_registered.empty()) {
    return;
  }
  UnregisterAll();
  if (g_channel) {
    g_channel->SetMethodCallHandler(nullptr);
    g_channel.reset();
  }
  g_installed = false;
  g_window = nullptr;
}

bool HotkeyNativeHandleWindowMessage(UINT const message,
                                     WPARAM const wparam,
                                     LPARAM const lparam) {
  if (message != WM_HOTKEY) {
    return false;
  }
  const int id = static_cast<int>(wparam);
  if (g_registered.find(id) == g_registered.end()) {
    // 不是自己注册的热键（例如子窗口注册的），继续往下传。
    return false;
  }
  flutter::EncodableMap payload;
  payload[flutter::EncodableValue("id")] = flutter::EncodableValue(id);
  EmitToDart("trigger", std::move(payload));
  return true;
}
