#include "studio_update.h"

#include <flutter/standard_method_codec.h>
#include <shellapi.h>

#include "update_paths.h"

StudioUpdate::StudioUpdate(flutter::BinaryMessenger* messenger, HWND window) {
  channel_ = std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
      messenger, "pam_punk_studio/update",
      &flutter::StandardMethodCodec::GetInstance());
  channel_->SetMethodCallHandler(
      [window](const flutter::MethodCall<flutter::EncodableValue>& call,
               std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>>
                   result) {
        const auto& method = call.method_name();
        if (method != "getAppVersion" && method != "openUpdater") {
          result->NotImplemented();
          return;
        }

        const auto directory = studio_update::ExecutableDirectory();
        const auto updater = directory / studio_update::kUpdaterExecutable;
        const DWORD attributes = GetFileAttributesW(updater.c_str());
        const bool updater_exists =
            !directory.empty() && attributes != INVALID_FILE_ATTRIBUTES &&
            !(attributes & FILE_ATTRIBUTE_DIRECTORY);
        if (method == "getAppVersion") {
          if (updater_exists) {
            result->Success(flutter::EncodableValue(FLUTTER_VERSION));
          } else {
            result->Success();
          }
          return;
        }
        if (!updater_exists) {
          result->Error("UPDATER_PATH", "Cannot locate the updater");
          return;
        }

        const auto* options = call.arguments()
                                  ? std::get_if<flutter::EncodableMap>(
                                        call.arguments())
                                  : nullptr;
        const std::string* theme = nullptr;
        if (options) {
          const auto option = options->find(flutter::EncodableValue("theme"));
          if (option != options->end()) {
            theme = std::get_if<std::string>(&option->second);
          }
        }
        const std::wstring arguments =
            L"--install-dir \"" + directory.wstring() +
            L"\" --theme " +
            (theme && *theme == "light" ? L"light" : L"dark");
        const auto launched = reinterpret_cast<INT_PTR>(
            ShellExecuteW(window, L"open", updater.c_str(), arguments.c_str(),
                          updater.parent_path().c_str(), SW_SHOWNORMAL));
        if (launched <= 32) {
          result->Error("UPDATER_LAUNCH", "Cannot launch the updater");
          return;
        }
        result->Success();
      });
}
