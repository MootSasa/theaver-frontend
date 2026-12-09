#ifndef RUNNER_FLUTTER_WINDOW_H_
#define RUNNER_FLUTTER_WINDOW_H_

#include <flutter/dart_project.h>
#include <flutter/flutter_view_controller.h>
#include <flutter/method_channel.h>
#include <flutter/standard_method_codec.h>

#include <memory>
#include <string>

#include "win32_window.h"

// A window that does nothing but host a Flutter view.
class FlutterWindow : public Win32Window {
 public:
  // Creates a new FlutterWindow hosting a Flutter view running |project|.
  explicit FlutterWindow(const flutter::DartProject& project);
  virtual ~FlutterWindow();

  void SetInitialDeepLink(const std::string& link) { initial_deep_link_ = link; }

 protected:
  // Win32Window:
  bool OnCreate() override;
  void OnDestroy() override;
  LRESULT MessageHandler(HWND window, UINT const message, WPARAM const wparam,
                         LPARAM const lparam) noexcept override;

 private:
  void SetupAppIconChannel();
  void SetupDeepLinksChannel();
  void DestroyCustomIcons();

  // The project to run.
  flutter::DartProject project_;

  // The Flutter instance hosted by this window.
  std::unique_ptr<flutter::FlutterViewController> flutter_controller_;

  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>>
      app_icon_channel_;
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>>
      deep_links_channel_;
  std::string initial_deep_link_;
  HICON custom_small_icon_ = nullptr;
  HICON custom_big_icon_ = nullptr;
  HICON taskbar_badge_icon_ = nullptr;
  int last_badge_count_ = 0;
  UINT taskbar_button_created_msg_ = 0;
};

#endif  // RUNNER_FLUTTER_WINDOW_H_
