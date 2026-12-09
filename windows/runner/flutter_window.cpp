#include "flutter_window.h"

#include <windows.h>
#include <propkey.h>
#include <propvarutil.h>
#include <shellapi.h>
#include <shlobj.h>
#include <shobjidl.h>

#include <algorithm>
#include <cmath>
#include <cstdint>
#include <cwctype>
#include <optional>
#include <string>
#include <vector>

#include "flutter/generated_plugin_registrant.h"
#include "resource.h"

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

std::wstring ToLowerCopy(std::wstring value) {
  std::transform(value.begin(), value.end(), value.begin(),
                 [](wchar_t ch) { return static_cast<wchar_t>(::towlower(ch)); });
  return value;
}

std::wstring GetCurrentExePath() {
  std::wstring buf(MAX_PATH, L'\0');
  DWORD len = ::GetModuleFileNameW(nullptr, buf.data(),
                                   static_cast<DWORD>(buf.size()));
  while (len == buf.size() && ::GetLastError() == ERROR_INSUFFICIENT_BUFFER) {
    buf.resize(buf.size() * 2);
    len = ::GetModuleFileNameW(nullptr, buf.data(),
                               static_cast<DWORD>(buf.size()));
  }
  buf.resize(len);
  return buf;
}

UINT GetWindowDpiSafe(HWND hwnd) {
  using GetDpiForWindowFn = UINT(WINAPI*)(HWND);
  if (HMODULE user32 = ::GetModuleHandleW(L"user32.dll")) {
    auto fn = reinterpret_cast<GetDpiForWindowFn>(
        ::GetProcAddress(user32, "GetDpiForWindow"));
    if (fn != nullptr) {
      const UINT dpi = fn(hwnd);
      if (dpi >= 96) {
        return dpi;
      }
    }
  }
  return 96;
}

void SetPropString(IPropertyStore* store, REFPROPERTYKEY key,
                   const std::wstring& value) {
  PROPVARIANT pv;
  ::PropVariantInit(&pv);
  if (SUCCEEDED(::InitPropVariantFromString(value.c_str(), &pv))) {
    store->SetValue(key, pv);
    ::PropVariantClear(&pv);
  }
}

void UpdateWindowRelaunchIcon(HWND hwnd, const std::wstring& ico_path) {
  IPropertyStore* prop_store = nullptr;
  if (FAILED(::SHGetPropertyStoreForWindow(hwnd, IID_PPV_ARGS(&prop_store))) ||
      prop_store == nullptr) {
    return;
  }

  const std::wstring exe_path = GetCurrentExePath();
  const std::wstring icon_resource = ico_path + L",0";
  SetPropString(prop_store, PKEY_AppUserModel_ID, L"Theaver");
  SetPropString(prop_store, PKEY_AppUserModel_RelaunchIconResource,
                icon_resource);
  SetPropString(prop_store, PKEY_AppUserModel_RelaunchDisplayNameResource,
                L"Theaver");
  if (!exe_path.empty()) {
    SetPropString(prop_store, PKEY_AppUserModel_RelaunchCommand, exe_path);
  }
  prop_store->Commit();
  prop_store->Release();
}

std::wstring GetKnownFolderPathString(REFKNOWNFOLDERID rfid) {
  PWSTR raw = nullptr;
  std::wstring out;
  if (SUCCEEDED(::SHGetKnownFolderPath(rfid, 0, nullptr, &raw)) &&
      raw != nullptr) {
    out.assign(raw);
    ::CoTaskMemFree(raw);
  }
  return out;
}

bool UpdateShortcutFileIfMatches(const std::wstring& lnk_path,
                                 const std::wstring& lower_exe_path,
                                 const std::wstring& ico_path) {
  IShellLinkW* shell_link = nullptr;
  if (FAILED(::CoCreateInstance(CLSID_ShellLink, nullptr, CLSCTX_INPROC_SERVER,
                                IID_PPV_ARGS(&shell_link))) ||
      shell_link == nullptr) {
    return false;
  }

  bool updated = false;
  IPersistFile* persist_file = nullptr;
  if (SUCCEEDED(shell_link->QueryInterface(IID_PPV_ARGS(&persist_file))) &&
      persist_file != nullptr) {
    if (SUCCEEDED(persist_file->Load(lnk_path.c_str(), STGM_READWRITE))) {
      wchar_t target_buf[MAX_PATH] = {};
      if (SUCCEEDED(shell_link->GetPath(target_buf, MAX_PATH, nullptr,
                                        SLGP_RAWPATH))) {
        const std::wstring lower_target = ToLowerCopy(std::wstring(target_buf));
        const bool is_theaver =
            (!lower_exe_path.empty() && lower_target == lower_exe_path) ||
            (lower_target.size() >= 12 &&
             lower_target.compare(lower_target.size() - 12, 12,
                                  L"\\theaver.exe") == 0);
        if (is_theaver) {
          wchar_t current_icon[MAX_PATH] = {};
          int current_idx = -1;
          shell_link->GetIconLocation(current_icon, MAX_PATH, &current_idx);
          const bool already_same =
              current_idx == 0 &&
              ToLowerCopy(std::wstring(current_icon)) == ToLowerCopy(ico_path);
          if (!already_same) {
            if (SUCCEEDED(shell_link->SetIconLocation(ico_path.c_str(), 0)) &&
                SUCCEEDED(persist_file->Save(lnk_path.c_str(), TRUE))) {
              ::SHChangeNotify(SHCNE_UPDATEITEM,
                               SHCNF_PATHW | SHCNF_FLUSHNOWAIT,
                               lnk_path.c_str(), nullptr);
              updated = true;
            }
          }
        }
      }
    }
    persist_file->Release();
  }
  shell_link->Release();
  return updated;
}

void UpdateUserShortcutsIcon(const std::wstring& ico_path) {
  const std::wstring lower_exe = ToLowerCopy(GetCurrentExePath());
  std::vector<std::wstring> search_dirs;

  const std::wstring desktop = GetKnownFolderPathString(FOLDERID_Desktop);
  if (!desktop.empty()) {
    search_dirs.push_back(desktop);
  }
  const std::wstring programs = GetKnownFolderPathString(FOLDERID_Programs);
  if (!programs.empty()) {
    search_dirs.push_back(programs);
    search_dirs.push_back(programs + L"\\Theaver");
  }
  const std::wstring roaming =
      GetKnownFolderPathString(FOLDERID_RoamingAppData);
  if (!roaming.empty()) {
    search_dirs.push_back(
        roaming +
        L"\\Microsoft\\Internet Explorer\\Quick Launch\\User Pinned\\TaskBar");
  }

  bool any_updated = false;
  for (const auto& dir : search_dirs) {
    const std::wstring pattern = dir + L"\\*.lnk";
    WIN32_FIND_DATAW fd{};
    HANDLE hFind = ::FindFirstFileW(pattern.c_str(), &fd);
    if (hFind == INVALID_HANDLE_VALUE) {
      continue;
    }
    do {
      if ((fd.dwFileAttributes & FILE_ATTRIBUTE_DIRECTORY) != 0) {
        continue;
      }
      const std::wstring lnk_path = dir + L"\\" + fd.cFileName;
      if (UpdateShortcutFileIfMatches(lnk_path, lower_exe, ico_path)) {
        any_updated = true;
      }
    } while (::FindNextFileW(hFind, &fd));
    ::FindClose(hFind);
  }

  if (any_updated) {
    ::SHChangeNotify(SHCNE_ASSOCCHANGED, SHCNF_IDLIST | SHCNF_FLUSHNOWAIT,
                     nullptr, nullptr);
  }
}

HICON CreateTaskbarBadgeIcon(int count) {
  if (count <= 0) {
    return nullptr;
  }
  constexpr int kSize = 32;
  const std::wstring label =
      count > 99 ? L"99+" : std::to_wstring(count);

  BITMAPINFO bmi{};
  bmi.bmiHeader.biSize = sizeof(BITMAPINFOHEADER);
  bmi.bmiHeader.biWidth = kSize;
  bmi.bmiHeader.biHeight = -kSize;  // top-down 32-bit BGRA
  bmi.bmiHeader.biPlanes = 1;
  bmi.bmiHeader.biBitCount = 32;
  bmi.bmiHeader.biCompression = BI_RGB;

  void* raw_bits = nullptr;
  HDC screen_dc = ::GetDC(nullptr);
  HDC mem_dc = ::CreateCompatibleDC(screen_dc);
  HBITMAP color_bmp =
      ::CreateDIBSection(screen_dc, &bmi, DIB_RGB_COLORS, &raw_bits, nullptr, 0);
  ::ReleaseDC(nullptr, screen_dc);
  if (!mem_dc || !color_bmp || !raw_bits) {
    if (color_bmp) ::DeleteObject(color_bmp);
    if (mem_dc) ::DeleteDC(mem_dc);
    return nullptr;
  }

  HGDIOBJ old_bmp = ::SelectObject(mem_dc, color_bmp);
  RECT rc{0, 0, kSize, kSize};
  HBRUSH bg_brush = ::CreateSolidBrush(RGB(239, 68, 68));
  ::FillRect(mem_dc, &rc, bg_brush);
  ::DeleteObject(bg_brush);

  const int font_px =
      label.size() >= 3 ? 13 : (label.size() == 2 ? 16 : 19);
  HFONT font = ::CreateFontW(
      -font_px, 0, 0, 0, FW_BOLD, FALSE, FALSE, FALSE, DEFAULT_CHARSET,
      OUT_DEFAULT_PRECIS, CLIP_DEFAULT_PRECIS, CLEARTYPE_QUALITY,
      DEFAULT_PITCH | FF_SWISS, L"Segoe UI");
  HGDIOBJ old_font = font ? ::SelectObject(mem_dc, font) : nullptr;
  ::SetBkMode(mem_dc, TRANSPARENT);
  ::SetTextColor(mem_dc, RGB(255, 255, 255));
  ::DrawTextW(mem_dc, label.c_str(), static_cast<int>(label.size()), &rc,
              DT_CENTER | DT_VCENTER | DT_SINGLELINE | DT_NOPREFIX);
  if (old_font) ::SelectObject(mem_dc, old_font);
  if (font) ::DeleteObject(font);
  ::GdiFlush();

  // Clip into a crisp anti-aliased circle with premultiplied alpha.
  auto* pixels = static_cast<uint8_t*>(raw_bits);
  constexpr double kCenter = (kSize - 1) * 0.5;
  constexpr double kInnerR = 14.2;
  constexpr double kOuterR = 15.6;
  for (int y = 0; y < kSize; ++y) {
    for (int x = 0; x < kSize; ++x) {
      const double dx = static_cast<double>(x) - kCenter;
      const double dy = static_cast<double>(y) - kCenter;
      const double dist = std::sqrt(dx * dx + dy * dy);
      uint8_t alpha = 0;
      if (dist <= kInnerR) {
        alpha = 255;
      } else if (dist < kOuterR) {
        const double t = (kOuterR - dist) / (kOuterR - kInnerR);
        alpha = static_cast<uint8_t>(std::clamp(t * 255.0, 0.0, 255.0));
      }
      uint8_t* px = pixels + (y * kSize + x) * 4;
      if (alpha == 0) {
        px[0] = px[1] = px[2] = px[3] = 0;
      } else if (alpha < 255) {
        px[0] = static_cast<uint8_t>((px[0] * alpha) / 255);
        px[1] = static_cast<uint8_t>((px[1] * alpha) / 255);
        px[2] = static_cast<uint8_t>((px[2] * alpha) / 255);
        px[3] = alpha;
      } else {
        px[3] = 255;
      }
    }
  }

  ::SelectObject(mem_dc, old_bmp);
  ::DeleteDC(mem_dc);

  uint8_t mask_bits[kSize * (kSize / 8)] = {};
  HBITMAP mask_bmp = ::CreateBitmap(kSize, kSize, 1, 1, mask_bits);
  ICONINFO ii{};
  ii.fIcon = TRUE;
  ii.hbmMask = mask_bmp;
  ii.hbmColor = color_bmp;
  HICON badge_icon = ::CreateIconIndirect(&ii);
  ::DeleteObject(color_bmp);
  if (mask_bmp) ::DeleteObject(mask_bmp);
  return badge_icon;
}

bool SetWindowTaskbarBadge(HWND hwnd, int count, HICON* cached_icon) {
  if (!hwnd || !cached_icon) {
    return false;
  }
  ITaskbarList3* taskbar = nullptr;
  HRESULT hr = ::CoCreateInstance(CLSID_TaskbarList, nullptr,
                                  CLSCTX_INPROC_SERVER, IID_PPV_ARGS(&taskbar));
  if (FAILED(hr) || !taskbar) {
    return false;
  }
  bool ok = false;
  if (SUCCEEDED(taskbar->HrInit())) {
    HICON next_icon = count > 0 ? CreateTaskbarBadgeIcon(count) : nullptr;
    const std::wstring desc =
        count > 0 ? (std::to_wstring(count) + L" unread") : L"";
    if (SUCCEEDED(taskbar->SetOverlayIcon(
            hwnd, next_icon, count > 0 ? desc.c_str() : nullptr))) {
      ok = true;
    }
    if (*cached_icon) {
      ::DestroyIcon(*cached_icon);
    }
    *cached_icon = next_icon;
  }
  taskbar->Release();
  return ok;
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
  taskbar_button_created_msg_ =
      ::RegisterWindowMessageW(L"TaskbarButtonCreated");
  SetupAppIconChannel();
  SetupDeepLinksChannel();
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
          std::wstring wide_path = Utf16FromUtf8Local(*path_str);
          if (wide_path.empty()) {
            result->Success(flutter::EncodableValue(false));
            return;
          }
          std::replace(wide_path.begin(), wide_path.end(), L'/', L'\\');
          HWND hwnd = GetHandle();
          if (!hwnd) {
            result->Success(flutter::EncodableValue(false));
            return;
          }

          bool update_shortcuts = true;
          auto shortcuts_it =
              args->find(flutter::EncodableValue("updateShortcuts"));
          if (shortcuts_it != args->end()) {
            if (const auto* flag = std::get_if<bool>(&shortcuts_it->second)) {
              update_shortcuts = *flag;
            }
          }

          const UINT dpi = GetWindowDpiSafe(hwnd);
          const int sm_size =
              std::max(16, ::MulDiv(16, static_cast<int>(dpi), 96));
          const int big_size =
              std::max(32, ::MulDiv(32, static_cast<int>(dpi), 96));

          HICON next_small = static_cast<HICON>(::LoadImageW(
              nullptr, wide_path.c_str(), IMAGE_ICON, sm_size, sm_size,
              LR_LOADFROMFILE));
          HICON next_big = static_cast<HICON>(::LoadImageW(
              nullptr, wide_path.c_str(), IMAGE_ICON, big_size, big_size,
              LR_LOADFROMFILE));

          if (!next_small || !next_big) {
            HICON ext_big = nullptr;
            HICON ext_small = nullptr;
            if (::ExtractIconExW(wide_path.c_str(), 0, &ext_big, &ext_small,
                                 1) > 0) {
              if (!next_big && ext_big) {
                next_big = ext_big;
              } else if (ext_big) {
                ::DestroyIcon(ext_big);
              }
              if (!next_small && ext_small) {
                next_small = ext_small;
              } else if (ext_small) {
                ::DestroyIcon(ext_small);
              }
            }
          }

          if (!next_small && !next_big) {
            result->Success(flutter::EncodableValue(false));
            return;
          }

          if (next_small) {
            ::SendMessageW(hwnd, WM_SETICON, ICON_SMALL,
                           reinterpret_cast<LPARAM>(next_small));
            ::SendMessageW(hwnd, WM_SETICON, ICON_SMALL2,
                           reinterpret_cast<LPARAM>(next_small));
            ::SetClassLongPtrW(hwnd, GCLP_HICONSM,
                               reinterpret_cast<LONG_PTR>(next_small));
            if (custom_small_icon_) {
              ::DestroyIcon(custom_small_icon_);
            }
            custom_small_icon_ = next_small;
          }
          if (next_big) {
            ::SendMessageW(hwnd, WM_SETICON, ICON_BIG,
                           reinterpret_cast<LPARAM>(next_big));
            ::SetClassLongPtrW(hwnd, GCLP_HICON,
                               reinterpret_cast<LONG_PTR>(next_big));
            if (custom_big_icon_) {
              ::DestroyIcon(custom_big_icon_);
            }
            custom_big_icon_ = next_big;
          }

          UpdateWindowRelaunchIcon(hwnd, wide_path);
          if (update_shortcuts) {
            UpdateUserShortcutsIcon(wide_path);
          }

          ::SetWindowPos(hwnd, nullptr, 0, 0, 0, 0,
                         SWP_NOMOVE | SWP_NOSIZE | SWP_NOZORDER |
                             SWP_NOACTIVATE | SWP_FRAMECHANGED);
          ::RedrawWindow(hwnd, nullptr, nullptr, RDW_FRAME | RDW_INVALIDATE);

          result->Success(flutter::EncodableValue(true));
          return;
        }
        if (call.method_name() == "setTaskbarBadge") {
          int count = 0;
          if (const auto* args =
                  std::get_if<flutter::EncodableMap>(call.arguments())) {
            auto it = args->find(flutter::EncodableValue("count"));
            if (it != args->end()) {
              if (const auto* v32 = std::get_if<int32_t>(&it->second)) {
                count = *v32;
              } else if (const auto* v64 = std::get_if<int64_t>(&it->second)) {
                count = static_cast<int>(*v64);
              }
            }
          }
          last_badge_count_ = count > 0 ? count : 0;
          HWND hwnd = GetHandle();
          const bool ok =
              hwnd ? SetWindowTaskbarBadge(hwnd, last_badge_count_,
                                           &taskbar_badge_icon_)
                   : false;
          result->Success(flutter::EncodableValue(ok));
          return;
        }
        result->NotImplemented();
      });
}

void FlutterWindow::SetupDeepLinksChannel() {
  if (!flutter_controller_ || !flutter_controller_->engine()) {
    return;
  }
  deep_links_channel_ =
      std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
          flutter_controller_->engine()->messenger(),
          "app.theaver.messenger/deep_links",
          &flutter::StandardMethodCodec::GetInstance());
  deep_links_channel_->SetMethodCallHandler(
      [this](const flutter::MethodCall<flutter::EncodableValue>& call,
             std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>>
                 result) {
        if (call.method_name() == "getInitialLink") {
          if (initial_deep_link_.empty()) {
            result->Success(flutter::EncodableValue());
          } else {
            const std::string link = std::move(initial_deep_link_);
            initial_deep_link_.clear();
            result->Success(flutter::EncodableValue(link));
          }
          return;
        }
        result->NotImplemented();
      });
}

void FlutterWindow::DestroyCustomIcons() {
  HWND hwnd = GetHandle();
  if (hwnd && (custom_small_icon_ || custom_big_icon_)) {
    HICON default_icon = ::LoadIconW(::GetModuleHandleW(nullptr),
                                     MAKEINTRESOURCEW(IDI_APP_ICON));
    ::SetClassLongPtrW(hwnd, GCLP_HICON,
                       reinterpret_cast<LONG_PTR>(default_icon));
    ::SetClassLongPtrW(hwnd, GCLP_HICONSM,
                       reinterpret_cast<LONG_PTR>(default_icon));
  }
  if (custom_small_icon_) {
    ::DestroyIcon(custom_small_icon_);
    custom_small_icon_ = nullptr;
  }
  if (custom_big_icon_) {
    ::DestroyIcon(custom_big_icon_);
    custom_big_icon_ = nullptr;
  }
  if (taskbar_badge_icon_) {
    ::DestroyIcon(taskbar_badge_icon_);
    taskbar_badge_icon_ = nullptr;
  }
}

void FlutterWindow::OnDestroy() {
  app_icon_channel_.reset();
  deep_links_channel_.reset();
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

  if (taskbar_button_created_msg_ != 0 &&
      message == taskbar_button_created_msg_) {
    if (last_badge_count_ > 0) {
      SetWindowTaskbarBadge(hwnd, last_badge_count_, &taskbar_badge_icon_);
    }
  }

  switch (message) {
    case WM_COPYDATA: {
      const auto* cds = reinterpret_cast<const COPYDATASTRUCT*>(lparam);
      constexpr ULONG_PTR kDeepLinkCopyDataTag = 0x54485644;
      if (cds != nullptr && cds->dwData == kDeepLinkCopyDataTag &&
          cds->lpData != nullptr && cds->cbData > 0) {
        const char* raw = static_cast<const char*>(cds->lpData);
        size_t len = 0;
        while (len < cds->cbData && raw[len] != '\0') {
          ++len;
        }
        std::string link(raw, len);
        if (!::IsWindowVisible(hwnd)) {
          ::ShowWindow(hwnd, SW_SHOW);
        }
        if (::IsIconic(hwnd)) {
          ::ShowWindow(hwnd, SW_RESTORE);
        }
        ::SetForegroundWindow(hwnd);
        if (!link.empty()) {
          if (deep_links_channel_) {
            deep_links_channel_->InvokeMethod(
                "onDeepLink",
                std::make_unique<flutter::EncodableValue>(link));
          } else {
            initial_deep_link_ = std::move(link);
          }
        }
        return TRUE;
      }
      break;
    }
    case WM_SHOWWINDOW:
      if (wparam == TRUE && last_badge_count_ > 0) {
        SetWindowTaskbarBadge(hwnd, last_badge_count_, &taskbar_badge_icon_);
      }
      break;
    case WM_FONTCHANGE:
      flutter_controller_->engine()->ReloadSystemFonts();
      break;
  }

  return Win32Window::MessageHandler(hwnd, message, wparam, lparam);
}
