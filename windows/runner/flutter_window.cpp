#include "flutter_window.h"

#include <optional>
#include <string>

#include "flutter/generated_plugin_registrant.h"

namespace {

std::wstring Utf16FromUtf8Local(const std::string& utf8_string) {
  if (utf8_string.empty()) {
    return std::wstring();
  }
  const int target_length = ::MultiByteToWideChar(
      CP_UTF8, MB_ERR_INVALID_CHARS, utf8_string.data(),
      static_cast<int>(utf8_string.size()), nullptr, 0);
  if (target_length <= 0) {
    return std::wstring();
  }
  std::wstring utf16_string(static_cast<size_t>(target_length), L'\0');
  const int converted = ::MultiByteToWideChar(
      CP_UTF8, MB_ERR_INVALID_CHARS, utf8_string.data(),
      static_cast<int>(utf8_string.size()), utf16_string.data(), target_length);
  if (converted <= 0) {
    return std::wstring();
  }
  return utf16_string;
}

}  // namespace

FlutterWindow::FlutterWindow(const flutter::DartProject& project)
    : project_(project) {}

FlutterWindow::~FlutterWindow() {
  DestroyCustomIcons();
}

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
  SetupAppIconChannel();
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

void FlutterWindow::SetupAppIconChannel() {
  if (!flutter_controller_ || !flutter_controller_->engine()) {
    return;
  }
  app_icon_channel_ =
      std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
          flutter_controller_->engine()->messenger(),
          "app.theaver.messenger/app_icon",
          &flutter::StandardMethodCodec::GetInstance());
  app_icon_channel_->SetMethodCallHandler(
      [this](const flutter::MethodCall<flutter::EncodableValue>& call,
             std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>>
                 result) {
        if (call.method_name() == "setWindowIcon") {
          const auto* args =
              std::get_if<flutter::EncodableMap>(call.arguments());
          if (!args) {
            result->Success(flutter::EncodableValue(false));
            return;
          }
          auto it = args->find(flutter::EncodableValue("icoPath"));
          if (it == args->end()) {
            result->Success(flutter::EncodableValue(false));
            return;
          }
          const auto* path_str = std::get_if<std::string>(&it->second);
          if (!path_str || path_str->empty()) {
            result->Success(flutter::EncodableValue(false));
            return;
          }
          const std::wstring wide_path = Utf16FromUtf8Local(*path_str);
          if (wide_path.empty()) {
            result->Success(flutter::EncodableValue(false));
            return;
          }
          HWND hwnd = GetHandle();
          if (!hwnd) {
            result->Success(flutter::EncodableValue(false));
            return;
          }
          const int sm_w = ::GetSystemMetrics(SM_CXSMICON);
          const int sm_h = ::GetSystemMetrics(SM_CYSMICON);
          const int big_w = ::GetSystemMetrics(SM_CXICON);
          const int big_h = ::GetSystemMetrics(SM_CYICON);
          HICON next_small = static_cast<HICON>(::LoadImageW(
              nullptr, wide_path.c_str(), IMAGE_ICON, sm_w > 0 ? sm_w : 16,
              sm_h > 0 ? sm_h : 16, LR_LOADFROMFILE));
          HICON next_big = static_cast<HICON>(::LoadImageW(
              nullptr, wide_path.c_str(), IMAGE_ICON, big_w > 0 ? big_w : 32,
              big_h > 0 ? big_h : 32, LR_LOADFROMFILE));
          if (!next_small && !next_big) {
            result->Success(flutter::EncodableValue(false));
            return;
          }
          if (next_small) {
            ::SendMessage(hwnd, WM_SETICON, ICON_SMALL,
                          reinterpret_cast<LPARAM>(next_small));
            if (custom_small_icon_) {
              ::DestroyIcon(custom_small_icon_);
            }
            custom_small_icon_ = next_small;
          }
          if (next_big) {
            ::SendMessage(hwnd, WM_SETICON, ICON_BIG,
                          reinterpret_cast<LPARAM>(next_big));
            if (custom_big_icon_) {
              ::DestroyIcon(custom_big_icon_);
            }
            custom_big_icon_ = next_big;
          }
          result->Success(flutter::EncodableValue(true));
          return;
        }
        result->NotImplemented();
      });
}

void FlutterWindow::DestroyCustomIcons() {
  if (custom_small_icon_) {
    ::DestroyIcon(custom_small_icon_);
    custom_small_icon_ = nullptr;
  }
  if (custom_big_icon_) {
    ::DestroyIcon(custom_big_icon_);
    custom_big_icon_ = nullptr;
  }
}

void FlutterWindow::OnDestroy() {
  app_icon_channel_.reset();
  DestroyCustomIcons();
  if (flutter_controller_) {
    flutter_controller_ = nullptr;
  }

  Win32Window::OnDestroy();
}

LRESULT
FlutterWindow::MessageHandler(HWND hwnd, UINT const message,
                              WPARAM const wparam,
                              LPARAM const lparam) noexcept {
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
