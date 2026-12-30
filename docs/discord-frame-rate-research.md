# Frame rate under the Discord export budget

December 14, 2026

## Export policy

The examples below use the default [Discord upload limit](../README.md#export-for-discord) of 20 MB. The planner normally budgets 95% of the selected limit (19 MB here) and checks that the finished MP4 stays below the limit.

Previously, the planner switched from a 1080p cap to a 720p cap as the video budget fell, while keeping the chosen output cadence. A 60 or 59.94 fps plan now falls to 30 or 29.97 fps if the budget for the 720p fit is below its estimated bitrate floor. Halving selects one frame per pair from steady 60 or 59.94 fps footage. Other input rates keep their existing output cadence. The FFmpeg `fps` filter applies the planned rate. [Original planner](https://github.com/dealnotedev/pam_punk_studio/blob/e86608f/lib/src/export/encoding_plan.dart#L174) · [Current planner](../lib/src/export/encoding_plan.dart) · [FFmpeg `fps` filter](https://ffmpeg.org/ffmpeg-filters.html#fps)

The nominal floor is 0.04 bits per pixel per frame, with the existing adjustment bounded to half to one and a half times that value when a usable source bitrate is known. For a 16:9, 60 fps capture with no source bitrate estimate, 128 kb/s audio and 24 kb/s reserved for the container, the transitions are at about 29.6 and 64.3 seconds. These durations follow from the budget and the fitted dimensions. [Export budget and bitrate estimate](../lib/src/export/encoding_plan.dart)

| Selection | Video budget | Automatic export |
| --- | ---: | --- |
| 25 seconds | 5.93 Mb/s | 1080p60 |
| 45 seconds | 3.23 Mb/s | 720p60 |
| 75 seconds | 1.87 Mb/s | 720p30 |

## The 1080p30 trade-off

At a fixed bitrate, 1080p30 offers more pixels per frame. It also uses 62.2 million pixels per second against 55.3 million for 720p60, leaving about 11% less bitrate per pixel per frame. The 720p60 option preserves twice as many motion samples. The default keeps 720p60 as long as its bitrate floor is met, which favors smooth camera turns and fast action. [Gaming quality study and bits-per-pixel model, §§3 and 6](https://zenodo.org/records/5175995/files/Quality_Estimation_Models_for_Gaming_Video_Streaming_Services_CRV.pdf)

The gaming study rated motion discontinuity separately from detail loss and compression artifacts. In a separate 1080p study at 5–15 Mb/s, moving-camera shots generally scored worse at 30 fps, while some fixed-camera material benefited at limited bitrates. Both studies used H.264. The HEVC bitrate floor remains an application heuristic. [Gaming quality study, §§3 and 6](https://zenodo.org/records/5175995/files/Quality_Estimation_Models_for_Gaming_Video_Streaming_Services_CRV.pdf) · [Frame-rate study, §§2–3](https://arxiv.org/abs/2601.19776)

## Local HEVC comparison

Encodes used bundled FFmpeg 9.1 and x265 `slow` in two-pass mode. The moving pattern used four seconds of `testsrc2=s=2560x1440:r=60:d=4`. For the screenshot pan, a `1408×756` crop of `editor.png` at `(742, 300)` was scaled to `2560×1440` and looped for four seconds at 60 fps. Both inputs used the animated filter `crop=1920:1080:320+300*sin(2.6*t):180+160*cos(1.8*t)`, then selected the output rate before Lanczos scaling. x265 reported the mean luma SSIM. [Source screenshot](images/editor.png) · [FFmpeg video sources](https://ffmpeg.org/ffmpeg-filters.html#Video-Sources) · [x265 multipass and metrics](https://x265.readthedocs.io/en/master/cli.html)

| Input | Output size | Target video bitrate | 60 fps SSIM | 30 fps SSIM |
| --- | --- | ---: | ---: | ---: |
| Moving pattern | 1080p | 1.537 Mb/s | 0.97010 | 0.97042 |
| Moving pattern | 1080p | 3.648 Mb/s | 0.97218 | 0.97739 |
| Moving pattern | 1080p | 5.000 Mb/s | 0.97471 | 0.98150 |
| Moving pattern | 720p | 1.537 Mb/s | 0.98615 | 0.98828 |
| Moving pattern | 720p | 2.212 Mb/s | 0.98731 | 0.99017 |
| Screenshot pan | 1080p | 5.000 Mb/s | 0.99934 | 0.99943 |

At 720p, halving the rate increased the retained frames' SSIM near the automatic transition. At 1080p, the gain varied by bitrate and input. The screenshot pan used only about 3.5 Mb/s at 60 fps and 3.4 Mb/s at 30 fps. These are diagnostic readings using the app's default tuning. x265 recommends its SSIM-specific tuning for metric comparisons. Each score uses that encode's filtered frames, which omit discarded moments and detail removed during downscaling. Evaluating playback smoothness or selecting between 720p60 and 1080p30 requires comparing both outputs at their intended playback rates. [x265 SSIM reporting](https://x265.readthedocs.io/en/master/cli.html#cmdoption-ssim) · [Evaluation of SSIM and perceived quality, §4](https://arxiv.org/abs/2601.19776)
