#ifndef RUNNER_STUDIO_UPDATE_H_
#define RUNNER_STUDIO_UPDATE_H_

#include <flutter/method_channel.h>
#include <windows.h>

#include <memory>

class StudioUpdate {
 public:
  StudioUpdate(flutter::BinaryMessenger* messenger, HWND window);

 private:
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>> channel_;
};

#endif  // RUNNER_STUDIO_UPDATE_H_
