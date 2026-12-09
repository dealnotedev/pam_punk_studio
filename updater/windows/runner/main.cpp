#include <flutter/dart_project.h>
#include <flutter/flutter_view_controller.h>
#include <windows.h>
#include <memory>

#include "flutter_window.h"
#include "update_paths.h"
#include "utils.h"

int APIENTRY wWinMain(_In_ HINSTANCE instance, _In_opt_ HINSTANCE prev,
                      _In_ wchar_t *command_line, _In_ int show_command) {
  const HANDLE mutex = CreateMutexW(nullptr, FALSE, studio_update::kUpdaterMutex);
  const bool already_running = GetLastError() == ERROR_ALREADY_EXISTS;
  const std::unique_ptr<void, decltype(&CloseHandle)> single_instance(
      mutex, CloseHandle);
  if (!single_instance) {
    return EXIT_FAILURE;
  }
  if (already_running) {
    const HWND existing =
        FindWindowW(L"FLUTTER_RUNNER_WIN32_WINDOW", studio_update::kUpdaterTitle);
    if (existing) {
      ShowWindow(existing, SW_RESTORE);
      SetForegroundWindow(existing);
    }
    return EXIT_SUCCESS;
  }

  // Attach to console when present (e.g., 'flutter run') or create a
  // new console when running with a debugger.
  if (!::AttachConsole(ATTACH_PARENT_PROCESS) && ::IsDebuggerPresent()) {
    CreateAndAttachConsole();
  }

  // Initialize COM, so that it is available for use in the library and/or
  // plugins.
  ::CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED);

  const auto directory = studio_update::ExecutableDirectory();
  if (directory.empty()) {
    return EXIT_FAILURE;
  }
  flutter::DartProject project((directory / L"data").wstring());
  project.set_impeller_switch(flutter::ImpellerSwitch::Disabled);

  std::vector<std::string> command_line_arguments =
      GetCommandLineArguments();

  project.set_dart_entrypoint_arguments(std::move(command_line_arguments));

  FlutterWindow window(project);
  Win32Window::Point origin(100, 80);
  Win32Window::Size size(720, 680);
  if (!window.Create(studio_update::kUpdaterTitle, origin, size)) {
    ::CoUninitialize();
    return EXIT_FAILURE;
  }
  window.SetQuitOnClose(true);

  ::MSG msg;
  while (::GetMessage(&msg, nullptr, 0, 0) > 0) {
    ::TranslateMessage(&msg);
    ::DispatchMessage(&msg);
  }

  ::CoUninitialize();
  return EXIT_SUCCESS;
}
