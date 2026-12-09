#include "updater_host.h"

#include <dwmapi.h>
#include <flutter/standard_method_codec.h>
#include <shellapi.h>
#include <tlhelp32.h>

#include <stdexcept>
#include <string_view>
#include <vector>

#include "update_paths.h"

namespace {

using ScopedHandle = std::unique_ptr<void, decltype(&CloseHandle)>;

std::wstring Wide(const std::string& text) {
  const auto size = static_cast<int>(text.size());
  const int length =
      MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, text.data(), size,
                          nullptr, 0);
  if (length == 0) {
    throw std::runtime_error("Invalid launch text");
  }
  std::wstring result(length, L'\0');
  MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, text.data(), size,
                      result.data(), length);
  return result;
}

const flutter::EncodableMap* Options(
    const flutter::MethodCall<flutter::EncodableValue>& call) {
  return call.arguments() ? std::get_if<flutter::EncodableMap>(call.arguments())
                          : nullptr;
}

bool Flag(const flutter::EncodableMap* options, const char* name) {
  if (!options) {
    return false;
  }
  const auto found = options->find(flutter::EncodableValue(name));
  const auto* value =
      found == options->end() ? nullptr : std::get_if<bool>(&found->second);
  return value && *value;
}

std::string ReadVersion(const std::filesystem::path& executable) {
  const DWORD size = GetFileVersionInfoSizeW(executable.c_str(), nullptr);
  if (size == 0) {
    throw std::runtime_error("Cannot read the application version");
  }
  std::vector<BYTE> data(size);
  if (!GetFileVersionInfoW(executable.c_str(), 0, size, data.data())) {
    throw std::runtime_error("Cannot read version information");
  }
  void* value = nullptr;
  UINT length = 0;
  if (!VerQueryValueW(data.data(), L"\\StringFileInfo\\040904e4\\ProductName",
                      &value, &length) ||
      std::wstring_view(static_cast<const wchar_t*>(value)) != L"Pam Punk Studio") {
    throw std::runtime_error("The application is not Pam Punk Studio");
  }
  if (!VerQueryValueW(data.data(), L"\\", &value, &length) ||
      length < sizeof(VS_FIXEDFILEINFO)) {
    throw std::runtime_error("Invalid version information");
  }
  const auto* version = static_cast<const VS_FIXEDFILEINFO*>(value);
  return std::to_string(HIWORD(version->dwFileVersionMS)) + "." +
         std::to_string(LOWORD(version->dwFileVersionMS)) + "." +
         std::to_string(HIWORD(version->dwFileVersionLS)) + "+" +
         std::to_string(LOWORD(version->dwFileVersionLS));
}

BOOL CALLBACK RequestStudioClose(HWND window, LPARAM pid) {
  DWORD owner = 0;
  GetWindowThreadProcessId(window, &owner);
  if (owner == static_cast<DWORD>(pid)) {
    wchar_t class_name[64];
    if (GetClassNameW(window, class_name, static_cast<int>(std::size(class_name))) &&
        std::wstring_view(class_name) == L"FLUTTER_RUNNER_WIN32_WINDOW") {
      PostMessageW(window, WM_CLOSE, 0, 0);
    }
  }
  return TRUE;
}

}  // namespace

UpdaterHost::UpdaterHost(flutter::BinaryMessenger* messenger, HWND window)
    : window_(window) {
  channel_ = std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
      messenger, "updater/host", &flutter::StandardMethodCodec::GetInstance());
  channel_->SetMethodCallHandler(
      [this](const flutter::MethodCall<flutter::EncodableValue>& call,
             std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>>
                 result) {
        try {
          const auto& method = call.method_name();
          const auto* options = Options(call);
          if (method == "initialize") {
            if (!options) {
              throw std::runtime_error("Expected launch options");
            }
            const auto& directory = std::get<std::string>(
                options->at(flutter::EncodableValue("directory")));
            const auto& title =
                std::get<std::string>(options->at(flutter::EncodableValue("title")));
            installation_ =
                std::filesystem::absolute(Wide(directory)).lexically_normal();
            SetWindowTextW(window_, Wide(title).c_str());
            const BOOL dark = Flag(options, "dark");
            DwmSetWindowAttribute(window_, 20, &dark, sizeof(dark));
            result->Success();
            return;
          }
          if (installation_.empty()) {
            throw std::runtime_error("Updater host is not initialized");
          }
          const auto executable = installation_ / studio_update::kStudioExecutable;
          if (method == "readVersion") {
            const auto path = Flag(options, "staged")
                                  ? installation_ / studio_update::kWorkDirectory /
                                        L"stage" / studio_update::kStudioExecutable
                                  : executable;
            result->Success(flutter::EncodableValue(ReadVersion(path)));
          } else if (method == "beginInstall") {
            if (update_mutex_) {
              throw std::runtime_error("An installation is already in progress");
            }
            const HANDLE gate =
                CreateMutexW(nullptr, FALSE, studio_update::kInstallMutex);
            if (!gate) {
              throw std::runtime_error("Cannot create the update lock");
            }
            const DWORD acquired = WaitForSingleObject(gate, 0);
            if (acquired != WAIT_OBJECT_0 && acquired != WAIT_ABANDONED) {
              CloseHandle(gate);
              result->Success(flutter::EncodableValue(false));
              return;
            }
            update_mutex_ = gate;
            result->Success(flutter::EncodableValue(true));
          } else if (method == "endInstall") {
            ReleaseUpdateLock();
            result->Success();
          } else if (method == "terminateStudio") {
            StudioRunning(true);
            result->Success();
          } else if (method == "isStudioRunning") {
            result->Success(flutter::EncodableValue(StudioRunning(false)));
          } else if (method == "startStudio") {
            const auto launched = reinterpret_cast<INT_PTR>(ShellExecuteW(
                window_, L"open", executable.c_str(), nullptr,
                installation_.c_str(), SW_SHOWNORMAL));
            if (launched <= 32) {
              throw std::runtime_error("Cannot start Pam Punk Studio");
            }
            result->Success();
          } else if (method == "close") {
            result->Success();
            PostMessageW(window_, WM_CLOSE, 0, 0);
          } else {
            result->NotImplemented();
          }
        } catch (const std::exception& error) {
          result->Error("UPDATER_HOST", error.what());
        }
      });
}

UpdaterHost::~UpdaterHost() { ReleaseUpdateLock(); }

void UpdaterHost::ReleaseUpdateLock() {
  if (update_mutex_) {
    ReleaseMutex(update_mutex_);
    CloseHandle(update_mutex_);
    update_mutex_ = nullptr;
  }
}

bool UpdaterHost::StudioRunning(bool request_exit) {
  const HANDLE handle = CreateToolhelp32Snapshot(TH32CS_SNAPPROCESS, 0);
  if (handle == INVALID_HANDLE_VALUE) {
    throw std::runtime_error("Cannot inspect running applications");
  }
  const ScopedHandle snapshot(handle, CloseHandle);
  PROCESSENTRY32W entry{};
  entry.dwSize = sizeof(entry);
  const auto executable = installation_ / studio_update::kStudioExecutable;
  bool running = false;
  if (Process32FirstW(snapshot.get(), &entry)) {
    do {
      if (_wcsicmp(entry.szExeFile, studio_update::kStudioExecutable) != 0) {
        continue;
      }
      const ScopedHandle process(
          OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION | SYNCHRONIZE, FALSE,
                      entry.th32ProcessID),
          CloseHandle);
      if (!process || WaitForSingleObject(process.get(), 0) != WAIT_TIMEOUT) {
        continue;
      }
      wchar_t path[32768];
      DWORD length = static_cast<DWORD>(std::size(path));
      if (!QueryFullProcessImageNameW(process.get(), 0, path, &length)) {
        continue;
      }
      std::error_code error;
      if (_wcsicmp(path, executable.c_str()) != 0 &&
          !std::filesystem::equivalent(path, executable, error)) {
        continue;
      }
      running = true;
      if (request_exit) {
        EnumWindows(RequestStudioClose, static_cast<LPARAM>(entry.th32ProcessID));
      }
    } while (Process32NextW(snapshot.get(), &entry));
  }
  return running;
}
