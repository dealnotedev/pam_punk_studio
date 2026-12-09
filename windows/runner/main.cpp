#include <flutter/dart_project.h>
#include <flutter/flutter_view_controller.h>
#include <windows.h>

#include "flutter_window.h"
#include "update_paths.h"
#include "utils.h"

int APIENTRY wWinMain(_In_ HINSTANCE instance, _In_opt_ HINSTANCE prev,
                      _In_ wchar_t *command_line, _In_ int show_command) {
  const HANDLE update_mutex =
      OpenMutexW(SYNCHRONIZE, FALSE, studio_update::kInstallMutex);
  if (update_mutex) {
    CloseHandle(update_mutex);
    return EXIT_FAILURE;
  }
  // The updater can be interrupted after moving some of the installed files.
  const auto directory = studio_update::ExecutableDirectory();
  if (!directory.empty()) {
    const auto journal = directory / studio_update::kWorkDirectory /
                         studio_update::kJournalFilename;
    if (GetFileAttributesW(journal.c_str()) != INVALID_FILE_ATTRIBUTES) {
      MessageBoxW(nullptr,
                  L"Open the Pam Punk Studio Updater from the updater folder "
                  L"to recover the installation.",
                  L"Pam Punk Studio", MB_OK | MB_ICONWARNING);
      return EXIT_FAILURE;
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

  flutter::DartProject project(L"data");

  std::vector<std::string> command_line_arguments =
      GetCommandLineArguments();

  project.set_dart_entrypoint_arguments(std::move(command_line_arguments));

  FlutterWindow window(project);
  Win32Window::Point origin(10, 10);
  Win32Window::Size size(1280, 800);
  if (!window.Create(L"", origin, size)) {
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
