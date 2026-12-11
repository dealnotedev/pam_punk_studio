#ifndef RUNNER_IMAGE_CLIPBOARD_H_
#define RUNNER_IMAGE_CLIPBOARD_H_

#include <flutter/binary_messenger.h>
#include <windows.h>

void RegisterImageClipboard(flutter::BinaryMessenger* messenger, HWND window);

#endif  // RUNNER_IMAGE_CLIPBOARD_H_
