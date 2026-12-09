#ifndef RUNNER_UPDATE_PATHS_H_
#define RUNNER_UPDATE_PATHS_H_

#include <windows.h>

#include <filesystem>
#include <iterator>

namespace studio_update {

inline constexpr wchar_t kStudioExecutable[] = L"pam_punk_studio.exe";
inline constexpr wchar_t kUpdaterExecutable[] =
    L"updater\\pam_punk_studio_updater.exe";
inline constexpr wchar_t kWorkDirectory[] = L".pam-punk-update";
inline constexpr wchar_t kJournalFilename[] = L"transaction.json";
inline constexpr wchar_t kInstallMutex[] =
    L"Global\\PamPunkStudio.UpdateInProgress";
inline constexpr wchar_t kUpdaterMutex[] = L"Global\\PamPunkStudio.Updater";
inline constexpr wchar_t kUpdaterTitle[] = L"Pam Punk Studio Updater";

inline std::filesystem::path ExecutableDirectory() {
  wchar_t path[32768];
  const DWORD capacity = static_cast<DWORD>(std::size(path));
  const DWORD length = GetModuleFileNameW(nullptr, path, capacity);
  if (length == 0 || length >= capacity) {
    return {};
  }
  return std::filesystem::path(path, path + length).parent_path();
}

}  // namespace studio_update

#endif  // RUNNER_UPDATE_PATHS_H_
