/* Pam Punk Studio RIFE bridge.
 * SPDX-License-Identifier: LGPL-2.1-or-later
 */
#ifndef PAM_RIFE_H
#define PAM_RIFE_H

#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef enum PamRifePreset {
    PAM_RIFE_BALANCED,
    PAM_RIFE_MAX_QUALITY,
} PamRifePreset;

/* One fixed size per handle. Each image is caller-owned RGB24, top to
 * bottom, with exactly width * 3 bytes per row. A nonzero process result
 * indicates failure. No pointer to an image survives the call. Pass NULL
 * for both inputs to sample the same pair again at a different time. */
typedef void *PamRifeOpen(int width, int height, PamRifePreset preset);
typedef int PamRifeProcess(void *handle, const uint8_t *rgb0, const uint8_t *rgb1,
                           float timestep, uint8_t *result);
typedef void PamRifeClose(void *handle);

#ifdef PAM_RIFE_BUILD
__declspec(dllexport) PamRifeOpen pam_rife_open_preset;
__declspec(dllexport) PamRifeProcess pam_rife_process;
__declspec(dllexport) PamRifeClose pam_rife_close;
#endif

#ifdef __cplusplus
}
#endif

#endif
