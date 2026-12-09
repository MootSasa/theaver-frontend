#include <flutter/dart_project.h>
#include <flutter/flutter_view_controller.h>
#include <windows.h>
#include <shobjidl.h>

#include <cctype>
#include <string>
#include <vector>

#include "flutter_window.h"
#include "utils.h"

namespace {

constexpr ULONG_PTR kDeepLinkCopyDataTag = 0x54485644;  // 'THVD'

std::string ExtractDeepLinkArgument(const std::vector<std::string>& args) {
  constexpr const char kPrefix[] = "theaver://";
  constexpr size_t kPrefixLen = sizeof(kPrefix) - 1;
  for (const auto& arg : args) {
    if (arg.size() < kPrefixLen) continue;
    bool matches = true;
    for (size_t i = 0; i < kPrefixLen; ++i) {
      if (std::tolower(static_cast<unsigned char>(arg[i])) != kPrefix[i]) {
        matches = false;
        break;
      }
    }
    if (matches) {
      return arg;
    }
  }
  return {};
}

void EnsureWindowsUrlProtocolRegistered() {
  std::wstring exe_path(MAX_PATH, L'\0');
  DWORD len = ::GetModuleFileNameW(nullptr, exe_path.data(),
                                   static_cast<DWORD>(exe_path.size()));
  while (len == exe_path.size() &&
         ::GetLastError() == ERROR_INSUFFICIENT_BUFFER) {
    exe_path.resize(exe_path.size() * 2);
    len = ::GetModuleFileNameW(nullptr, exe_path.data(),
                               static_cast<DWORD>(exe_path.size()));
  }
  exe_path.resize(len);
  if (exe_path.empty()) return;

  HKEY root_key = nullptr;
  if (::RegCreateKeyExW(HKEY_CURRENT_USER, L"Software\\Classes\\theaver", 0,
                        nullptr, REG_OPTION_NON_VOLATILE, KEY_WRITE, nullptr,
                        &root_key, nullptr) == ERROR_SUCCESS) {
    const std::wstring proto_desc = L"URL:Theaver Protocol";
    ::RegSetValueExW(root_key, nullptr, 0, REG_SZ,
                     reinterpret_cast<const BYTE*>(proto_desc.c_str()),
                     static_cast<DWORD>((proto_desc.size() + 1) *
                                        sizeof(wchar_t)));
    const std::wstring empty_str = L"";
    ::RegSetValueExW(root_key, L"URL Protocol", 0, REG_SZ,
                     reinterpret_cast<const BYTE*>(empty_str.c_str()),
                     static_cast<DWORD>(sizeof(wchar_t)));
    ::RegCloseKey(root_key);
  }

  HKEY icon_key = nullptr;
  if (::RegCreateKeyExW(HKEY_CURRENT_USER,
                        L"Software\\Classes\\theaver\\DefaultIcon", 0, nullptr,
                        REG_OPTION_NON_VOLATILE, KEY_WRITE, nullptr, &icon_key,
                        nullptr) == ERROR_SUCCESS) {
    const std::wstring icon_val = exe_path + L",0";
    ::RegSetValueExW(icon_key, nullptr, 0, REG_SZ,
                     reinterpret_cast<const BYTE*>(icon_val.c_str()),
                     static_cast<DWORD>((icon_val.size() + 1) *
                                        sizeof(wchar_t)));
    ::RegCloseKey(icon_key);
  }

  HKEY cmd_key = nullptr;
  if (::RegCreateKeyExW(HKEY_CURRENT_USER,
                        L"Software\\Classes\\theaver\\shell\\open\\command", 0,
                        nullptr, REG_OPTION_NON_VOLATILE, KEY_WRITE, nullptr,
                        &cmd_key, nullptr) == ERROR_SUCCESS) {
    const std::wstring cmd_val = L"\"" + exe_path + L"\" \"%1\"";
    ::RegSetValueExW(cmd_key, nullptr, 0, REG_SZ,
                     reinterpret_cast<const BYTE*>(cmd_val.c_str()),
                     static_cast<DWORD>((cmd_val.size() + 1) *
                                        sizeof(wchar_t)));
    ::RegCloseKey(cmd_key);
  }
}

}  // namespace

int APIENTRY wWinMain(_In_ HINSTANCE instance, _In_opt_ HINSTANCE prev,
                      _In_ wchar_t *command_line, _In_ int show_command) {
  // Explicitly set AppUserModelID for Windows Action Center / Toast notifications
  ::SetCurrentProcessExplicitAppUserModelID(L"Theaver");

  std::vector<std::string> command_line_arguments =
      GetCommandLineArguments();
  const std::string initial_deep_link =
      ExtractDeepLinkArgument(command_line_arguments);

  HANDLE single_instance_mutex = ::CreateMutexW(
      nullptr, FALSE, L"Local\\TheaverMessengerSingleInstance");
  if (single_instance_mutex != nullptr &&
      ::GetLastError() == ERROR_ALREADY_EXISTS) {
    HWND existing =
        ::FindWindowW(L"FLUTTER_RUNNER_WIN32_WINDOW", L"Theaver");
    if (existing != nullptr) {
      if (!::IsWindowVisible(existing)) {
        ::ShowWindow(existing, SW_SHOW);
      }
      if (::IsIconic(existing)) {
        ::ShowWindow(existing, SW_RESTORE);
      }
      ::SetForegroundWindow(existing);
      if (!initial_deep_link.empty()) {
        COPYDATASTRUCT cds{};
        cds.dwData = kDeepLinkCopyDataTag;
        cds.cbData = static_cast<DWORD>(initial_deep_link.size() + 1);
        cds.lpData = const_cast<char*>(initial_deep_link.c_str());
        ::SendMessageW(existing, WM_COPYDATA, 0,
                       reinterpret_cast<LPARAM>(&cds));
      }
      ::CloseHandle(single_instance_mutex);
      return EXIT_SUCCESS;
    }
  }

  // Attach to console when present (e.g., 'flutter run') or create a
  // new console when running with a debugger.
  if (!::AttachConsole(ATTACH_PARENT_PROCESS) && ::IsDebuggerPresent()) {
    CreateAndAttachConsole();
  }

  // Initialize COM, so that it is available for use in the library and/or
  // plugins.
  ::CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED);
  EnsureWindowsUrlProtocolRegistered();

  flutter::DartProject project(L"data");
  project.set_dart_entrypoint_arguments(std::move(command_line_arguments));

  FlutterWindow window(project);
  window.SetInitialDeepLink(initial_deep_link);
  Win32Window::Point origin(10, 10);
  Win32Window::Size size(1280, 720);
  if (!window.Create(L"Theaver", origin, size)) {
    if (single_instance_mutex != nullptr) {
      ::CloseHandle(single_instance_mutex);
    }
    ::CoUninitialize();
    return EXIT_FAILURE;
  }
  window.SetQuitOnClose(true);

  ::MSG msg;
  while (::GetMessage(&msg, nullptr, 0, 0)) {
    ::TranslateMessage(&msg);
    ::DispatchMessage(&msg);
  }

  if (single_instance_mutex != nullptr) {
    ::CloseHandle(single_instance_mutex);
  }
  ::CoUninitialize();
  return EXIT_SUCCESS;
}
