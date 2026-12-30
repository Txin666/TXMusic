#include "smtc_native.h"

#include <flutter/method_channel.h>
#include <flutter/plugin_registrar_windows.h>
#include <flutter/standard_method_codec.h>

#include <hstring.h>
#include <roapi.h>
#include <systemmediatransportcontrolsinterop.h>
#include <windows.foundation.h>
#include <windows.media.h>
#include <windows.storage.streams.h>
#include <wrl/client.h>
#include <wrl/event.h>
#include <wrl/implements.h>
#include <wrl/wrappers/corewrappers.h>

#include <cstdint>
#include <memory>
#include <string>
#include <vector>

namespace {

using Microsoft::WRL::Callback;
using Microsoft::WRL::ComPtr;
using Microsoft::WRL::Wrappers::HString;
using Microsoft::WRL::Wrappers::HStringReference;

namespace WFM = ABI::Windows::Foundation;
namespace WMedia = ABI::Windows::Media;
namespace WStreams = ABI::Windows::Storage::Streams;

constexpr char kChannelName[] = "txmusic/system_media";

/// SMTC 的时间单位是 100ns（WinRT TimeSpan），Dart 侧统一用毫秒。
constexpr int64_t kTicksPerMillisecond = 10000;

ComPtr<WMedia::ISystemMediaTransportControls> g_controls;
ComPtr<WMedia::ISystemMediaTransportControls2> g_controls2;
std::vector<EventRegistrationToken> g_tokens;
std::shared_ptr<flutter::MethodChannel<flutter::EncodableValue>> g_channel;
bool g_installed = false;

std::wstring Utf8ToWide(const std::string& input) {
  if (input.empty()) {
    return std::wstring();
  }
  const int size =
      ::MultiByteToWideChar(CP_UTF8, 0, input.c_str(),
                            static_cast<int>(input.size()), nullptr, 0);
  if (size <= 0) {
    return std::wstring();
  }
  std::wstring output(static_cast<size_t>(size), L'\0');
  ::MultiByteToWideChar(CP_UTF8, 0, input.c_str(),
                        static_cast<int>(input.size()), output.data(), size);
  return output;
}

const flutter::EncodableValue* FindValue(const flutter::EncodableMap& args,
                                         const char* key) {
  const auto iterator = args.find(flutter::EncodableValue(key));
  if (iterator == args.end()) {
    return nullptr;
  }
  return &iterator->second;
}

std::string ReadString(const flutter::EncodableMap& args, const char* key) {
  const flutter::EncodableValue* value = FindValue(args, key);
  if (value == nullptr) {
    return std::string();
  }
  const auto* text = std::get_if<std::string>(value);
  return text == nullptr ? std::string() : *text;
}

bool HasKey(const flutter::EncodableMap& args, const char* key) {
  return FindValue(args, key) != nullptr;
}

int64_t ReadInt(const flutter::EncodableMap& args, const char* key) {
  const flutter::EncodableValue* value = FindValue(args, key);
  if (value == nullptr) {
    return 0;
  }
  if (const auto* number = std::get_if<int32_t>(value)) {
    return static_cast<int64_t>(*number);
  }
  if (const auto* big = std::get_if<int64_t>(value)) {
    return *big;
  }
  if (const auto* real = std::get_if<double>(value)) {
    return static_cast<int64_t>(*real);
  }
  return 0;
}

bool ReadBool(const flutter::EncodableMap& args, const char* key,
              bool fallback) {
  const flutter::EncodableValue* value = FindValue(args, key);
  if (value == nullptr) {
    return fallback;
  }
  const auto* flag = std::get_if<bool>(value);
  return flag == nullptr ? fallback : *flag;
}

void EmitToDart(const char* method, flutter::EncodableMap args) {
  if (!g_channel) {
    return;
  }
  g_channel->InvokeMethod(method,
                          std::make_unique<flutter::EncodableValue>(args));
}

WFM::TimeSpan ToTimeSpan(int64_t milliseconds) {
  WFM::TimeSpan span{};
  span.Duration = milliseconds <= 0 ? 0 : milliseconds * kTicksPerMillisecond;
  return span;
}

/// 封面走 RandomAccessStreamReference.CreateFromUri：同步创建，不需要
/// IAsyncOperation，也就避开了在 UI 线程上等异步导致的面板卡顿。
/// 图片由系统按需拉取；拉不到时系统会退回显示 exe 自带图标。
ComPtr<WStreams::IRandomAccessStreamReference> CreateThumbnailReference(
    const std::wstring& url) {
  ComPtr<WStreams::IRandomAccessStreamReference> reference;
  if (url.empty()) {
    return reference;
  }
  HStringReference uri_class(RuntimeClass_Windows_Foundation_Uri);
  ComPtr<WFM::IUriRuntimeClassFactory> uri_factory;
  if (FAILED(::RoGetActivationFactory(
          uri_class.Get(), IID_PPV_ARGS(&uri_factory)))) {
    return reference;
  }
  HString location;
  if (FAILED(location.Set(url.c_str(), static_cast<UINT32>(url.size())))) {
    return reference;
  }
  ComPtr<WFM::IUriRuntimeClass> uri;
  if (FAILED(uri_factory->CreateUri(location.Get(), &uri)) || !uri) {
    return reference;
  }
  HStringReference reference_class(
      RuntimeClass_Windows_Storage_Streams_RandomAccessStreamReference);
  ComPtr<WStreams::IRandomAccessStreamReferenceStatics> statics;
  if (FAILED(::RoGetActivationFactory(reference_class.Get(),
                                      IID_PPV_ARGS(&statics)))) {
    return reference;
  }
  ComPtr<WStreams::IRandomAccessStreamReference> created;
  if (FAILED(statics->CreateFromUri(uri.Get(), &created))) {
    return reference;
  }
  return created;
}

void ApplyMetadata(const flutter::EncodableMap& args) {
  if (!g_controls) {
    return;
  }
  ComPtr<WMedia::ISystemMediaTransportControlsDisplayUpdater> updater;
  if (FAILED(g_controls->get_DisplayUpdater(&updater)) || !updater) {
    return;
  }
  updater->put_Type(WMedia::MediaPlaybackType_Music);

  ComPtr<WMedia::IMusicDisplayProperties> music;
  if (SUCCEEDED(updater->get_MusicProperties(&music)) && music) {
    const std::wstring title = Utf8ToWide(ReadString(args, "title"));
    const std::wstring artist = Utf8ToWide(ReadString(args, "artist"));
    const std::wstring album = Utf8ToWide(ReadString(args, "album"));
    if (title.empty()) {
      music->put_Title(nullptr);
    } else {
      HString value;
      value.Set(title.c_str(), static_cast<UINT32>(title.size()));
      music->put_Title(value.Get());
    }
    if (artist.empty()) {
      music->put_Artist(nullptr);
    } else {
      HString value;
      value.Set(artist.c_str(), static_cast<UINT32>(artist.size()));
      music->put_Artist(value.Get());
    }
    if (album.empty()) {
      music->put_AlbumArtist(nullptr);
    } else {
      // 专辑名在 MusicDisplayProperties 的 2 号接口上，需要单独 QI。
      ComPtr<WMedia::IMusicDisplayProperties2> music2;
      HString value;
      value.Set(album.c_str(), static_cast<UINT32>(album.size()));
      if (SUCCEEDED(music.As(&music2)) && music2) {
        music2->put_AlbumTitle(value.Get());
      } else {
        music->put_AlbumArtist(value.Get());
      }
    }
  }

  if (HasKey(args, "coverUrl")) {
    const std::wstring cover = Utf8ToWide(ReadString(args, "coverUrl"));
    ComPtr<WStreams::IRandomAccessStreamReference> reference =
        CreateThumbnailReference(cover);
    updater->put_Thumbnail(reference.Get());
  }

  updater->Update();
}

void ApplyPlaybackStatus(const flutter::EncodableMap& args) {
  if (!g_controls) {
    return;
  }
  const std::string status = ReadString(args, "status");
  WMedia::MediaPlaybackStatus playback_status =
      WMedia::MediaPlaybackStatus_Paused;
  if (status == "playing") {
    playback_status = WMedia::MediaPlaybackStatus_Playing;
  } else if (status == "stopped") {
    playback_status = WMedia::MediaPlaybackStatus_Stopped;
  } else if (status == "changing") {
    playback_status = WMedia::MediaPlaybackStatus_Changing;
  }
  g_controls->put_PlaybackStatus(playback_status);

  const bool can_next = ReadBool(args, "canNext", true);
  const bool can_previous = ReadBool(args, "canPrevious", true);
  g_controls->put_IsPlayEnabled(TRUE);
  g_controls->put_IsPauseEnabled(TRUE);
  g_controls->put_IsStopEnabled(TRUE);
  g_controls->put_IsNextEnabled(can_next ? TRUE : FALSE);
  g_controls->put_IsPreviousEnabled(can_previous ? TRUE : FALSE);
}

void ApplyTimeline(const flutter::EncodableMap& args) {
  if (!g_controls2) {
    return;
  }
  HStringReference timeline_class(
      RuntimeClass_Windows_Media_SystemMediaTransportControlsTimelineProperties);
  ComPtr<IInspectable> inspectable;
  if (FAILED(::RoActivateInstance(timeline_class.Get(), &inspectable)) ||
      !inspectable) {
    return;
  }
  ComPtr<WMedia::ISystemMediaTransportControlsTimelineProperties> timeline;
  if (FAILED(inspectable.As(&timeline)) || !timeline) {
    return;
  }
  const int64_t duration = ReadInt(args, "durationMs");
  const int64_t position = ReadInt(args, "positionMs");
  const int64_t clamped = duration > 0 && position > duration ? duration
                                                             : (position < 0 ? 0 : position);
  timeline->put_StartTime(ToTimeSpan(0));
  timeline->put_EndTime(ToTimeSpan(duration));
  timeline->put_MinSeekTime(ToTimeSpan(0));
  timeline->put_MaxSeekTime(ToTimeSpan(duration));
  timeline->put_Position(ToTimeSpan(clamped));
  g_controls2->UpdateTimelineProperties(timeline.Get());
}

HRESULT OnButtonPressed(
    WMedia::ISystemMediaTransportControls* /*sender*/,
    WMedia::ISystemMediaTransportControlsButtonPressedEventArgs* args) {
  if (args == nullptr) {
    return S_OK;
  }
  WMedia::SystemMediaTransportControlsButton button;
  if (FAILED(args->get_Button(&button))) {
    return S_OK;
  }
  const char* name = nullptr;
  switch (button) {
    case WMedia::SystemMediaTransportControlsButton_Play:
      name = "play";
      break;
    case WMedia::SystemMediaTransportControlsButton_Pause:
      name = "pause";
      break;
    case WMedia::SystemMediaTransportControlsButton_Stop:
      name = "stop";
      break;
    case WMedia::SystemMediaTransportControlsButton_Next:
      name = "next";
      break;
    case WMedia::SystemMediaTransportControlsButton_Previous:
      name = "previous";
      break;
    default:
      break;
  }
  if (name != nullptr) {
    EmitToDart("button",
               flutter::EncodableMap{
                   {flutter::EncodableValue("button"),
                    flutter::EncodableValue(std::string(name))}});
  }
  return S_OK;
}

HRESULT OnSeekRequested(
    WMedia::ISystemMediaTransportControls* /*sender*/,
    WMedia::IPlaybackPositionChangeRequestedEventArgs* args) {
  if (args == nullptr) {
    return S_OK;
  }
  WFM::TimeSpan requested{};
  if (FAILED(args->get_RequestedPlaybackPosition(&requested))) {
    return S_OK;
  }
  const int64_t milliseconds = requested.Duration / kTicksPerMillisecond;
  EmitToDart("seek",
             flutter::EncodableMap{
                 {flutter::EncodableValue("positionMs"),
                  flutter::EncodableValue(static_cast<int32_t>(
                      milliseconds < 0 ? 0 : milliseconds))}});
  return S_OK;
}

bool EnsureControls(HWND window) {
  if (g_controls) {
    return true;
  }
  if (window == nullptr) {
    return false;
  }
  HStringReference controls_class(
      RuntimeClass_Windows_Media_SystemMediaTransportControls);
  // ISystemMediaTransportControlsInterop 声明在全局命名空间（
  // systemmediatransportcontrolsinterop.h），不在 ABI::Windows::Media 下。
  ComPtr<ISystemMediaTransportControlsInterop> interop;
  if (FAILED(::RoGetActivationFactory(controls_class.Get(),
                                      IID_PPV_ARGS(&interop))) ||
      !interop) {
    return false;
  }
  ComPtr<WMedia::ISystemMediaTransportControls> controls;
  if (FAILED(interop->GetForWindow(window,
                                   IID_PPV_ARGS(&controls))) ||
      !controls) {
    return false;
  }
  g_controls = controls;
  g_controls2 = nullptr;
  controls.As(&g_controls2);

  g_controls->put_IsEnabled(TRUE);
  g_controls->put_IsPlayEnabled(TRUE);
  g_controls->put_IsPauseEnabled(TRUE);
  g_controls->put_IsStopEnabled(TRUE);
  g_controls->put_IsNextEnabled(TRUE);
  g_controls->put_IsPreviousEnabled(TRUE);
  g_controls->put_PlaybackStatus(WMedia::MediaPlaybackStatus_Closed);

  EventRegistrationToken token{};
  if (SUCCEEDED(g_controls->add_ButtonPressed(
          Callback<WFM::ITypedEventHandler<
              WMedia::SystemMediaTransportControls*,
              WMedia::SystemMediaTransportControlsButtonPressedEventArgs*>>(
              &OnButtonPressed)
              .Get(),
          &token))) {
    g_tokens.push_back(token);
  }
  if (g_controls2) {
    EventRegistrationToken seek_token{};
    if (SUCCEEDED(g_controls2->add_PlaybackPositionChangeRequested(
            Callback<WFM::ITypedEventHandler<
                WMedia::SystemMediaTransportControls*,
                WMedia::PlaybackPositionChangeRequestedEventArgs*>>(
                &OnSeekRequested)
                .Get(),
            &seek_token))) {
      g_tokens.push_back(seek_token);
    }
  }
  return true;
}

void ResetControls() {
  if (g_controls2) {
    for (const EventRegistrationToken& token : g_tokens) {
      // 一个 token 只属于一个事件；两个 remove 都试一次，失败的直接忽略。
      g_controls2->remove_PlaybackPositionChangeRequested(token);
    }
  }
  if (g_controls) {
    for (const EventRegistrationToken& token : g_tokens) {
      g_controls->remove_ButtonPressed(token);
    }
    g_controls->put_PlaybackStatus(WMedia::MediaPlaybackStatus_Closed);
    g_controls->put_IsEnabled(FALSE);
  }
  g_tokens.clear();
  g_controls2.Reset();
  g_controls.Reset();
}

void HandleMethodCall(
    const flutter::MethodCall<flutter::EncodableValue>& call,
    std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result) {
  const std::string& method = call.method_name();
  const auto* args = std::get_if<flutter::EncodableMap>(call.arguments());

  if (method == "initialize") {
    result->Success(flutter::EncodableValue(g_installed));
    return;
  }
  if (method == "update") {
    if (args != nullptr && g_installed) {
      if (HasKey(*args, "title")) {
        ApplyMetadata(*args);
      }
      if (HasKey(*args, "status")) {
        ApplyPlaybackStatus(*args);
      }
      if (HasKey(*args, "positionMs") || HasKey(*args, "durationMs")) {
        ApplyTimeline(*args);
      }
    }
    result->Success();
    return;
  }
  if (method == "clear") {
    ResetControls();
    result->Success();
    return;
  }
  result->NotImplemented();
}

}  // namespace

void SmtcNativeInstall(HWND window, flutter::FlutterEngine* engine) {
  if (engine == nullptr || g_installed) {
    return;
  }
  auto registrar_reference = engine->GetRegistrarForPlugin("SmtcNative");
  auto* registrar = flutter::PluginRegistrarManager::GetInstance()
                        ->GetRegistrar<flutter::PluginRegistrarWindows>(
                            registrar_reference);
  if (registrar == nullptr) {
    return;
  }
  if (!EnsureControls(window)) {
    return;
  }
  g_channel = std::make_shared<flutter::MethodChannel<flutter::EncodableValue>>(
      registrar->messenger(), kChannelName,
      &flutter::StandardMethodCodec::GetInstance());
  g_channel->SetMethodCallHandler(HandleMethodCall);
  g_installed = true;
}

void SmtcNativeShutdown() {
  if (g_channel) {
    g_channel->SetMethodCallHandler(nullptr);
    g_channel.reset();
  }
  ResetControls();
  g_installed = false;
}
