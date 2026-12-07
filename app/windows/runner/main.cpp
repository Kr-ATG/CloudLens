#include <flutter/dart_project.h>
#include <flutter/flutter_view_controller.h>
#include <windows.h>

#include <algorithm>
#include <vector>

#include "flutter_window.h"
#include "utils.h"

namespace {

// Only one CloudLens instance may run per login session. If both the legacy
// registry entry and the MSIX StartupTask fire at boot, the later autostart
// process exits silently; a manual launch brings the existing window forward.
constexpr wchar_t kSingleInstanceMutexName[] =
    L"Local\\CloudLens.SingleInstance";
constexpr wchar_t kFlutterWindowClass[] = L"FLUTTER_RUNNER_WIN32_WINDOW";
constexpr wchar_t kAppWindowTitle[] = L"CloudLens \u4E91\u955C";

// FindWindow can miss a hidden/still-initializing Flutter window, so walk all
// top-level windows and match our runner class + window title instead.
BOOL CALLBACK FindAppWindowProc(HWND hwnd, LPARAM result) {
  wchar_t class_name[128] = {};
  wchar_t title[128] = {};
  if (::GetClassNameW(hwnd, class_name,
                      static_cast<int>(std::size(class_name))) == 0) {
    return TRUE;
  }
  if (::lstrcmpW(class_name, kFlutterWindowClass) != 0) {
    return TRUE;
  }
  ::GetWindowTextW(hwnd, title, static_cast<int>(std::size(title)));
  if (::lstrcmpW(title, kAppWindowTitle) != 0) {
    return TRUE;
  }
  *reinterpret_cast<HWND*>(result) = hwnd;
  return FALSE;
}

void ActivateExistingInstance() {
  HWND hwnd = nullptr;
  // The startup entries may race; give the first instance time to create its window.
  for (int i = 0; i < 50; ++i) {
    hwnd = nullptr;
    ::EnumWindows(FindAppWindowProc, reinterpret_cast<LPARAM>(&hwnd));
    if (hwnd != nullptr) {
      break;
    }
    ::Sleep(100);
  }
  if (hwnd == nullptr) {
    return;
  }
  if (::IsIconic(hwnd)) {
    ::ShowWindow(hwnd, SW_RESTORE);
  } else {
    ::ShowWindow(hwnd, SW_SHOW);
  }
  ::SetForegroundWindow(hwnd);
}

}  // namespace

int APIENTRY wWinMain(_In_ HINSTANCE instance, _In_opt_ HINSTANCE prev,
                      _In_ wchar_t *command_line, _In_ int show_command) {
  // Attach to console when present (e.g., 'flutter run') or create a
  // new console when running with a debugger.
  if (!::AttachConsole(ATTACH_PARENT_PROCESS) && ::IsDebuggerPresent()) {
    CreateAndAttachConsole();
  }

  std::vector<std::string> command_line_arguments =
      GetCommandLineArguments();
  // Autostart launches (MSIX StartupTask / HKCU Run) pass --autostart: the
  // window is created but never shown, and the app stays in the tray.
  const bool autostart =
      std::find(command_line_arguments.begin(), command_line_arguments.end(),
                "--autostart") != command_line_arguments.end();

  HANDLE single_instance =
      ::CreateMutexW(nullptr, FALSE, kSingleInstanceMutexName);
  if (single_instance != nullptr && ::GetLastError() == ERROR_ALREADY_EXISTS) {
    // An autostart second instance exits silently instead of popping up the
    // window that may already be sitting in the tray; a manual launch still
    // brings the existing window to the foreground.
    if (!autostart) {
      ActivateExistingInstance();
    }
    ::CloseHandle(single_instance);
    return EXIT_SUCCESS;
  }

  // Initialize COM, so that it is available for use in the library and/or
  // plugins.
  ::CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED);

  flutter::DartProject project(L"data");

  project.set_dart_entrypoint_arguments(std::move(command_line_arguments));

  // With --autostart, skip the first-frame Show so the window stays hidden
  // until the user opens it from the tray.
  FlutterWindow window(project, !autostart);
  Win32Window::Point origin(10, 10);
  Win32Window::Size size(1280, 800);
  if (!window.Create(kAppWindowTitle, origin, size)) {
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
