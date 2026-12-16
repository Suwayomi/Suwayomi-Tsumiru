#include <flutter/dart_project.h>
#include <flutter/flutter_view_controller.h>
#include <windows.h>

#include <cstring>

#include "flutter_window.h"
#include "update_finisher.h"
#include "utils.h"
#include "app_links/app_links_plugin_c_api.h"

static void RegisterTsumiruScheme() {
  wchar_t exe_path[MAX_PATH];
  DWORD length = ::GetModuleFileNameW(nullptr, exe_path, MAX_PATH);
  if (length == 0 || length >= MAX_PATH) {
    return;
  }
  std::wstring command = L"\"";
  command += exe_path;
  command += L"\" \"%1\"";
  HKEY key = nullptr;
  if (::RegCreateKeyExW(HKEY_CURRENT_USER, L"Software\\Classes\\tsumiru",
                        0, nullptr, 0, KEY_SET_VALUE, nullptr, &key,
                        nullptr) == ERROR_SUCCESS) {
    const wchar_t* value = L"URL:Tsumiru";
    ::RegSetValueExW(key, nullptr, 0, REG_SZ,
                     reinterpret_cast<const BYTE*>(value),
                     static_cast<DWORD>((wcslen(value) + 1) * sizeof(wchar_t)));
    const wchar_t empty = L'\0';
    ::RegSetValueExW(key, L"URL Protocol", 0, REG_SZ,
                     reinterpret_cast<const BYTE*>(&empty), sizeof(wchar_t));
    ::RegCloseKey(key);
  }
  if (::RegCreateKeyExW(HKEY_CURRENT_USER,
                        L"Software\\Classes\\tsumiru\\shell\\open\\command",
                        0, nullptr, 0, KEY_SET_VALUE, nullptr, &key,
                        nullptr) == ERROR_SUCCESS) {
    ::RegSetValueExW(key, nullptr, 0, REG_SZ,
                     reinterpret_cast<const BYTE*>(command.c_str()),
                     static_cast<DWORD>((command.size() + 1) * sizeof(wchar_t)));
    ::RegCloseKey(key);
  }
}

int APIENTRY wWinMain(_In_ HINSTANCE instance, _In_opt_ HINSTANCE prev,
                      _In_ wchar_t *command_line, _In_ int show_command) {
  int finisher_exit = 0;
  if (MaybeRunUpdateFinisher(&finisher_exit)) {
    return finisher_exit;
  }
  // AcquireInstanceOrExit only focuses the old window, so forward links first.
  bool has_tsumiru_link = false;
  for (const std::string& argument : GetCommandLineArguments()) {
    if (_strnicmp(argument.c_str(), "tsumiru:", 8) == 0) {
      has_tsumiru_link = true;
      break;
    }
  }
  if (has_tsumiru_link && SendAppLinkToInstance()) {
    return EXIT_SUCCESS;
  }
  if (!AcquireInstanceOrExit()) {
    return 1;
  }
  switch (MaybeRecoverInterruptedUpdate()) {
    case RecoveryResult::kNone:
      break;
    case RecoveryResult::kRelaunched:
      return 0;
    case RecoveryResult::kFailed:
      return 3;
  }
  RegisterTsumiruScheme();

  // Attach to console when present (e.g., 'flutter run') or create a
  // new console when running with a debugger.
  if (!::AttachConsole(ATTACH_PARENT_PROCESS) && ::IsDebuggerPresent()) {
    CreateAndAttachConsole();
  }

  // Initialize COM, so that it is available for use in the library and/or
  // plugins.
  ::CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED);

  flutter::DartProject project(L"data");

  std::vector<std::string> command_line_arguments =
      GetCommandLineArguments();

  project.set_dart_entrypoint_arguments(std::move(command_line_arguments));

  FlutterWindow window(project);
  Win32Window::Point origin(10, 10);
  Win32Window::Size size(1280, 900);
  if (!window.CreateAndShow(L"Tsumiru", origin, size)) {
    return EXIT_FAILURE;
  }
  window.SetQuitOnClose(true);

  ::MSG msg;
  while (::GetMessage(&msg, nullptr, 0, 0)) {
    ::TranslateMessage(&msg);
    ::DispatchMessage(&msg);
  }

  ::CoUninitialize();
  return EXIT_SUCCESS;
}
