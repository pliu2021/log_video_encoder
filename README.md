# Log Video Encoder

**[中文](#中文) · [English](#english) · [Français](#français)**

macOS 15+ · Intel x86_64 · SwiftUI + AppKit · FFmpeg + x265 · [MIT](LICENSE)

## 中文

**轻量的原生 Mac 批量转码工具。** 导入一批 Log 视频，用样帧检查曝光和肤色，套用 3D LUT，再把每条素材单独导出为 SDR Rec.709 的 HEVC MP4。适合拍摄后快速看样、统一同场景镜头的色调，或给客户和剪辑师发送体积更小的审片文件。素材、预览和编码都留在本机。

[下载 v1.5 Intel DMG（457 KB）](https://github.com/pliu2021/log_video_encoder/releases/download/v1.5/Log-Video-Encoder-1.5-macOS-x86_64.dmg) · [安装](#安装与环境检查) · [快速上手](#第一次批量导出) · [编码设置](#编码与画质) · [常见问题](#常见问题) · [源码构建](#从源码构建)

### 前端为什么轻量

界面只处理队列、参数、当前样帧和进度。导出 4K 素材时，原始视频帧从解码器经过滤镜直接进入编码器，SwiftUI 无需逐帧接收或绘制画面。

| 设计 | 实际效果 |
| --- | --- |
| **原生 Swift 代码** | SwiftUI 和 AppKit 提供窗口、列表、拖放、文件选择和 Finder 集成。使用 `swiftc -O` 编译，无需随应用打包浏览器或 JavaScript 运行时。 |
| **小体积** | v1.5 Intel 版 DMG 约 **457 KB**，展开后的应用约 **2.5 MB**，已含约 970 KB 的默认 LUT。FFmpeg 和 FFprobe 单独安装。 |
| **按需预览** | 只为选中的片段取帧。先显示当前时间点，再依次预取其余样帧。预览保持宽高比，限制在 **1200 × 720** 以内。 |
| **有上限的缓存** | 在临时目录缓存最多 5 个预设时间点和 1 个自选时间点的 16 位 RGB 样帧。反复调色可复用同一帧，切换片段会换掉缓存。 |
| **合并连续操作** | 拖动滑块时取消过期请求，等待 **130 毫秒**再开始新预览。开始导出时暂停预览工作，FFmpeg 约每 0.5 秒报告一次进度。 |
| **减少重复计算** | 将 LUT 前调色和目标 LUT 合成一张 3D 表。连续片段的 LUT、调色和色域相同时复用已生成的表。全程无需生成整段中间视频。 |

按预览尺寸上限估算，6 张 1200 × 720 的 16 位 RGB 样帧共含约 **31 MB** 的像素数据（6 × 1200 × 720 × 3 × 2 字节）。这是样帧的磁盘数据量，未计入文件头、LUT 和其他临时文件。

**轻量指的是界面和预览开销。** 实际导出由 FFmpeg 调用 CPU 上的 `libx265` 软件编码器。4K、长片和慢预设仍可能占用大量 CPU 和内存。队列一次只编码一条，可调低工作线程数，为其他应用留出资源。

### 安装与环境检查

需要 **Intel Mac、macOS 15 或更新版本**，以及位于同一目录的 `ffmpeg` 和 `ffprobe`。当前安装包和构建脚本都面向 x86_64。应用界面为简体中文。

1. 已有可用的 FFmpeg 可跳过安装命令。使用 Homebrew 时运行以下命令，确认 `Supported pixel formats` 包含 `yuv420p`。

   ```bash
   brew install ffmpeg
   ffmpeg -hide_banner -h encoder=libx265
   ffprobe -version
   ```

2. 打开 [v1.5 发布页](https://github.com/pliu2021/log_video_encoder/releases/tag/v1.5)中的 DMG，将 `Log Video Encoder.app` 拖到「应用程序」，再从那里启动。此版本使用本地临时签名，尚未经过 Apple 公证。
3. 应用启动时依次检查 `~/ffmpeg`、应用进程的 `PATH`、`/usr/local/bin`、`/opt/homebrew/bin`、`/opt/local/bin`，采用第一组可执行的工具。安装或替换工具后请重启应用。

### 第一次批量导出

1. **添加视频**（⌘O）。多选文件或拖入左侧队列。常见容器包括 MOV、MP4、MXF、MKV 和 M4V。应用跳过重复路径，依次读取分辨率、帧率、时长和颜色标记。
2. **选输出目录和效果。** 在「目标与 LUT」中，S-Cinetone 默认使用随附的模拟 LUT。选择 Rec.709 时，需自行加载匹配的 3D `.cube` 文件。两种效果都可以更换 LUT。
3. **选有代表性的画面。** 点击片长约 10%、30%、50%、70%、90% 处的样帧，或拖动时间滑块查看特定瞬间。极短视频的重复时间点会合并。
4. **对比调色。** 在「LUT 前调色」中修改参数，切换「仅 LUT」和「应用调色」检查差异。两种预览都套用了 LUT。「仅 LUT」只影响预览，导出仍采用保存的调色值。要去掉调色请点「重置」。
5. **同步同场景素材。** 选好代表镜头，点击「应用调色到全部」，再单独微调逆光或曝光异常的镜头。后来加入的视频也会继承最近一次批量应用的调色。
6. **检查文件名，开始导出**（⌘E）。底栏显示当前文件、进度和速度。完成后点击「查看导出文件」，或右键队列条目，在 Finder 中定位原片或成片。

**哪些设置会一起改变？** 每条视频单独保存调色、素材色域、输入范围和文件名。「应用调色到全部」只复制七项调色值。输出目录、当前效果、对应 LUT 和编码设置由整批共用。不同相机需要不同 LUT 时，请分批导出。退出应用后，队列和设置不会作为项目保存。

### LUT 与素材颜色

- **先匹配输入。** 内置的 [S-Cinetone 模拟 LUT](SONY_SCinetone_Emulation.cube) 是一张 33³ 的 S-Log3 转 Rec.709 表。两个效果都输出 SDR Rec.709，实际风格由 LUT 决定。切换效果不会自动识别相机曲线。
- **自选 LUT。** 接受每轴 2–128 个格点的纯 3D `.cube`，不支持内含 1D shaper 的组合表。仓库的 [luts/](luts/) 另有 BURANO、Chess、Reversal 和 Rich Edwardian 等选择，需手动加载。请核对 LUT 说明中的输入曲线、色域和输出范围。
- **素材颜色。** Sony S-Log3 可选 `S-Gamut3.Cine`（默认）或 `S-Gamut3`。输入范围设为「自动」时，`tv` 标记按视频范围处理，其他情况（含缺失标记）按全范围处理。每条视频都能手动覆盖。
- **其他 Log 曲线。** 使用针对相应曲线和色域、输出为 SDR Rec.709 的 LUT，并将前置调色保留在中性值。内置调色运算采用 Sony S-Log3 的线性光模型。

| LUT 前调色 | 范围和中性值 | 建议观察 |
| --- | --- | --- |
| 曝光 | −3 至 +3 EV，默认 0 | 对照人脸或中灰，先调全局亮度 |
| 色温、色调 | 2500–12000 K，默认 6500 K。色调 −50 至 +50，默认 0 | 看中性区域。色调负值偏绿，正值偏洋红 |
| 阴影、高光 | 各 −2 至 +2 EV，默认 0 | 分别查看暗部纹理和亮部细节 |
| 饱和度、自然饱和度 | 各 −100% 至 +100%，默认 0% | 前者整体调整，后者对低饱和度颜色影响更大 |

中性调色且 LUT 定义域为 0–1 时，应用保留原始网格。其他情况会生成 65³ 的合成表。预览和导出都采用四面体插值，在 16 位 RGB 流程中应用 LUT。样帧适合检查色彩和曝光，最终压缩细节和运动表现请用短片实测。

### 编码与画质

| 设置 | 默认值与行为 |
| --- | --- |
| 视频 | MP4，HEVC Main，8 位 4:2:0（`yuv420p`），`hvc1`，启用 `faststart` |
| 尺寸与时间 | 取第一条非封面视频流，保留源尺寸，透传帧时间戳，不强制固定帧率 |
| 色彩 | SDR Rec.709，视频范围，写入 BT.709 原色、传递特性和矩阵标记 |
| CRF | **30**，可选 0–51。降低通常能保留更多细节，也会增加体积 |
| x265 预设 | **`slower`**，共 10 档，从 `ultrafast` 到 `placebo` |
| 工作线程 | 默认最多 **4**，可选 1 至可用逻辑核心数，上限 16。选 1 会关闭 x265 工作线程池 |
| 高频降噪 | 默认轻度，可关闭或选轻、中、强。单帧只显示空间降噪，导出还会利用相邻帧做时域降噪 |
| 心理视觉优化 | 默认开启自适应量化，`medium` 及更慢预设启用 `psy-rd`，`slow` 及更慢预设再启用 `psy-rdoq` |
| 音频 | 每条音轨转为 AAC，默认每轨 **192 kbps**，可选 96、128、160、192、256、320 kbps。无音轨也可导出 |

**怎样选参数？** 先用一条短片试跑。赶时间可先换成 `fast` 或 `medium`。想保留更多纹理，可将 CRF 从 30 降到 26，比对头发、树叶和暗部，再决定整批设置。要保留颗粒感，可关闭降噪。CRF 控制画质，无法保证固定文件大小。

**资源限制。** x265 使用单个帧编码线程，`slow` 及更慢预设的前瞻为 24 帧。导出时解码和滤镜各配置最多两个线程。工作线程选项仅控制 x265 线程池，整个进程仍会使用其他线程。

**交付范围。** 输出包含第一条视频流和所有音轨，字幕、附件、数据流及其他视频流不会随片导出。成片为 8 位 SDR，请保留原始 Log 文件，供后续精调或制作 HDR 母版。

### 文件保护与队列恢复

- 默认将 `A001.MOV` 导出为 `A001_SCinetone.mp4` 或 `A001_Rec709.mp4`。自定义名称可省略 `.mp4`，留空恢复默认。请勿输入路径、`/`、`:` 或控制字符。
- 应用会检查目录和队列里的重名，提前显示 `_2`、`_3` 等后缀。编码时先写隐藏的 `.partial.mp4`，成功后以独占重命名方式保存。即使中途出现同名文件，也会另选可用名称。
- 「停止队列」会清理当前未完成文件并保留已完成文件。某条导出失败时，其余条目继续执行。再次开始会从头处理已取消、导出失败和待导出的片段。只改了全局设置时，请对已完成的条目点「重新排队」。
- 「占原片」等于成片大小除以原片大小。显示 25% 代表成片为原片的四分之一。平均码率按成片总字节数 × 8 ÷ 时长（秒）计算，包含音频和封装开销。

### 常见问题

| 现象 | 检查方法 |
| --- | --- |
| 终端能用 FFmpeg，应用却找不到 | 确认两个程序都可执行且在同一目录。检查 `~/ffmpeg` 是否有优先命中的旧版本，重启应用。 |
| 「读取失败」或「开始导出」不可用 | 确认本机能解码素材，视频宽高均为偶数且时长可读。等待导入结束，检查 LUT、输出目录写入权限、文件名及待导出数量。 |
| 黑位偏灰、暗部压死或颜色异常 | 先对比全范围与视频范围，再核对 LUT 的输入曲线和色域。可切到「仅 LUT」排除额外调色的影响。 |
| 最后一帧无法预览或预览与成片有差异 | 将时间点稍向前移。样帧经过缩放，不包含完整时域降噪和 HEVC 压缩效果。 |

### 从源码构建

准备 Xcode Swift 工具链和 macOS 15 或更新版本的 SDK。在终端运行以下命令。

```bash
git clone https://github.com/pliu2021/log_video_encoder.git
cd log_video_encoder
./build.sh
open "Log Video Encoder.app"
```

[构建脚本](build.sh) 以 Swift 5 语言模式编译 Intel 目标，复制默认 LUT、许可证和应用信息，随后进行临时签名和验证。运行时仍需 FFmpeg 与 FFprobe。

[界面](Sources/App.swift) · [队列与预览缓存](Sources/Workspace.swift) · [颜色与 LUT](Sources/Color.swift) · [媒体处理](Sources/Media.swift) · [文件命名](Sources/OutputNames.swift)

作者 **Pengfei**。项目代码采用 [MIT 许可证](LICENSE)。第三方工具和 LUT 请参阅各自的授权条款。

[返回语言选择](#log-video-encoder)

---

## English

**A lightweight, native Mac app for batch transcoding Log footage.** Check exposure and skin tones on sample frames, apply a 3D LUT, and export each clip as an SDR Rec.709 HEVC MP4. Use it to review a shoot, match clips from the same scene, or send smaller review copies to a client or editor. Previewing, grading, and encoding all happen on your Mac.

[Download v1.5 for Intel (457 KB DMG)](https://github.com/pliu2021/log_video_encoder/releases/download/v1.5/Log-Video-Encoder-1.5-macOS-x86_64.dmg) · [Install](#installation-and-requirements) · [Quick start](#your-first-batch) · [Encoding](#encoding-and-image-quality) · [Troubleshooting](#troubleshooting) · [Build](#build-from-source)

### What keeps the interface lightweight

The interface manages the queue, controls, current still, and progress. During a 4K export, full-resolution frames travel directly through FFmpeg’s decoder, filters, and encoder. SwiftUI never has to receive or draw each frame.

| Design choice | What it saves |
| --- | --- |
| **Native Swift code** | SwiftUI and AppKit handle windows, lists, drag and drop, file pickers, and Finder integration. The app compiles with `swiftc -O` and ships without a browser engine or JavaScript runtime. |
| **Small download** | The v1.5 Intel DMG is about **457 KB**. The app expands to about **2.5 MB**, including the 970 KB default LUT. Install FFmpeg and FFprobe separately from the app. |
| **On-demand previews** | Only the selected clip is sampled. The current frame appears first, then the remaining samples load one at a time. Previews fit within **1200 × 720** and keep the original aspect ratio. |
| **Bounded disk cache** | The app caches 16-bit RGB stills at up to five preset positions and one custom position. Repeated adjustments reuse the same frame. Selecting another clip replaces the cache. |
| **Fewer redundant updates** | Moving a slider cancels stale requests. The app waits **130 ms** before starting a new preview and suspends preview work during export. FFmpeg reports progress roughly every half second. |
| **One combined LUT** | The app folds the pre-LUT grade into the selected 3D LUT. Consecutive clips with the same LUT, grade, and gamut reuse the prepared table. No full-length intermediate video is needed. |

At the maximum preview dimensions, six 16-bit RGB stills contain about **31 MB** of pixel data (6 × 1200 × 720 × 3 × 2 bytes). This disk estimate excludes file headers, LUTs, and other temporary files.

**The savings apply to the interface and preview pipeline.** FFmpeg uses the CPU-based `libx265` software encoder. Long clips, 4K footage, and slow presets can still demand substantial CPU time and memory. The queue encodes one clip at a time. Reduce the worker count to leave more resources for other apps.

### Installation and requirements

Use an **Intel Mac running macOS 15 or later**. Both the DMG and the build script target x86_64. Place `ffmpeg` and `ffprobe` in the same directory. The interface is in Simplified Chinese, so the steps below include the labels you will see on screen.

1. If you already have FFmpeg, skip the first command. Otherwise, install it with Homebrew. Check that `Supported pixel formats` includes `yuv420p`.

   ```bash
   brew install ffmpeg
   ffmpeg -hide_banner -h encoder=libx265
   ffprobe -version
   ```

2. Open the DMG from the [v1.5 release](https://github.com/pliu2021/log_video_encoder/releases/tag/v1.5), drag `Log Video Encoder.app` into Applications, and launch it there. This build has an ad hoc signature and has not been notarized by Apple.
3. At launch, the app looks for the first executable pair in `~/ffmpeg`, the app’s `PATH`, `/usr/local/bin`, `/opt/homebrew/bin`, then `/opt/local/bin`. Relaunch the app after installing or replacing either tool.

### Your first batch

1. **Add videos** (添加视频, ⌘O). Select multiple files or drop them into the queue on the left. Common containers include MOV, MP4, MXF, MKV, and M4V. The app skips duplicate paths and reads each clip’s dimensions, frame rate, duration, and color tags in turn.
2. **Choose a destination** (输出目录) **and look** (目标与 LUT). S-Cinetone starts with the bundled emulation LUT. For Rec.709, load a matching 3D `.cube` file with 选择 LUT. You can replace the LUT for either look.
3. **Check representative frames.** Jump to about 10%, 30%, 50%, 70%, or 90% of the clip, or scrub to a specific moment. Very short clips may have fewer distinct sample points.
4. **Compare your grade.** Adjust the controls under LUT 前调色. Switch between LUT only (仅 LUT) and graded (应用调色). Both views include the LUT. The comparison affects only the preview. Export uses the saved grade, so choose Reset (重置) to remove your adjustments.
5. **Match a scene.** Grade a representative shot and choose Apply grade to all (应用调色到全部). Then fine-tune individual shots, such as a backlit close-up. New imports inherit the last grade you applied to all.
6. **Check filenames and start export** (开始导出, ⌘E). The status bar shows the current file, progress, and speed. When finished, choose 查看导出文件 or right-click a queue item to reveal the source or output in Finder.

**Which settings are shared?** Each clip has its own grade, source gamut, input range, and filename. Apply grade to all copies only the seven grading controls. The destination, active look, corresponding LUT, and encoding settings apply to the whole batch. Run separate batches for cameras that need different LUTs. The queue and adjustments last for the current session only.

### LUTs and source color

- **Match the input first.** The bundled [S-Cinetone emulation LUT](SONY_SCinetone_Emulation.cube) is a 33³ table from S-Log3 to Rec.709. Both looks produce SDR Rec.709. The LUT determines the rendering. Choosing a look does not detect the camera’s Log curve.
- **Bring your own LUT.** Use a pure 3D `.cube` file with 2–128 points per axis. Combined files with a 1D shaper are unsupported. The repository’s [luts/](luts/) folder includes BURANO, Chess, Reversal, and Rich Edwardian options to load manually. Check the expected input curve, gamut, and output range for each LUT.
- **Source color** (素材颜色). For Sony S-Log3, select `S-Gamut3.Cine` (default) or `S-Gamut3`. Automatic range (自动) reads a `tv` tag as limited range and otherwise assumes full range, including for untagged clips. Override this per clip with Full (全范围) or Limited (视频范围).
- **Other Log curves.** Choose a LUT designed for your camera’s curve and gamut with SDR Rec.709 output. Keep the pre-LUT controls neutral because the built-in grading math uses linear light derived from Sony S-Log3.

| Pre-LUT control | Range and neutral value | What to check |
| --- | --- | --- |
| Exposure (曝光) | −3 to +3 EV, default 0 | Start with faces or a middle-gray reference |
| Temperature and tint (色温、色调) | 2500–12000 K, default 6500 K. Tint −50 to +50, default 0 | Check neutral areas. Negative tint shifts toward green, positive toward magenta |
| Shadows and highlights (阴影、高光) | Each −2 to +2 EV, default 0 | Inspect dark textures and bright details separately |
| Saturation and vibrance (饱和度、自然饱和度) | Each −100% to +100%, default 0% | Saturation acts globally. Vibrance favors less saturated colors |

With a neutral grade and a 0–1 LUT domain, the app keeps the original grid. Otherwise it builds a combined 65³ table. Preview and export both use tetrahedral interpolation in a 16-bit RGB pipeline. Use stills to judge color and exposure, then export a short clip to evaluate motion and compression.

### Encoding and image quality

| Setting | Default and behavior |
| --- | --- |
| Video | MP4, HEVC Main, 8-bit 4:2:0 (`yuv420p`), `hvc1`, `faststart` enabled |
| Dimensions and timing | Uses the first video stream excluding cover art, keeps source dimensions, and passes frame timestamps through without forcing a constant frame rate |
| Color | SDR Rec.709, limited range, BT.709 primaries, transfer, and matrix tags |
| CRF | **30**, adjustable from 0 to 51. Lower values usually preserve more detail and produce larger files |
| x265 preset | **`slower`**, with ten choices from `ultrafast` to `placebo` |
| Workers | Up to **4** by default. Choose 1 to the number of active logical CPUs, capped at 16. Selecting 1 disables the x265 worker pool |
| Denoising | Light by default. Choose off, light, medium, or strong. Stills show spatial filtering. Export adds temporal filtering across frames |
| Psychovisual optimization | On by default with adaptive quantization. Enables `psy-rd` at `medium` and slower, adding `psy-rdoq` at `slow` and slower |
| Audio | Each audio track becomes AAC at **192 kbps** by default. Choices are 96, 128, 160, 192, 256, and 320 kbps per track. Silent clips work too |

**Choosing settings.** Start with a short clip. For a faster turnaround, try `fast` or `medium`. For more texture, try dropping CRF from 30 to 26 and compare hair, foliage, and shadows before committing the whole batch. Turn denoising off to keep grain. CRF targets quality, so final file size varies with the footage.

**Resource limits.** x265 uses one frame thread and a 24-frame lookahead at `slow` and slower. During export, decoding and filtering are each configured for up to two threads. The worker control applies only to the x265 pool. Other threads still run.

**Delivery format.** The output includes the first video stream and all audio tracks. Subtitles, attachments, data streams, and additional video streams are omitted. Keep the original Log files for future grading or HDR mastering. The review copies are 8-bit SDR.

### Filenames, recovery, and results

- `A001.MOV` becomes `A001_SCinetone.mp4` or `A001_Rec709.mp4`. In 输出文件名, omit `.mp4` if you like or leave the field blank for the default. Avoid paths, `/`, `:`, and control characters.
- The app checks the folder and queue for conflicts and previews suffixes such as `_2` and `_3`. It writes a hidden `.partial.mp4` and uses an exclusive rename on success. If a file appears under the planned name during encoding, the app picks another available name.
- Stop queue (停止队列) removes the unfinished output and keeps completed files. A failed export does not block later clips. Start again to process pending clips and retry canceled or failed exports from the beginning. After changing only global settings, choose Requeue (重新排队) for completed items you want to export again.
- The size percentage (占原片) is output size divided by source size. A reading of 25% means the export is one quarter of the original. Average bitrate is total output bytes × 8 ÷ duration in seconds, including audio and container overhead.

### Troubleshooting

| Symptom | What to check |
| --- | --- |
| FFmpeg works in Terminal but the app cannot find it | Both tools must be executable and in the same directory. Look for an older pair in `~/ffmpeg` that takes precedence, then relaunch. |
| Import fails or Start export is disabled | Check that FFmpeg can decode the clip, both dimensions are even, and duration is readable. Wait for import to finish. Check the LUT, writable destination, valid filenames, and pending count. |
| Blacks look gray or crushed, or colors look wrong | Compare full and limited range first, then check the LUT’s input curve and gamut. Use LUT only to isolate the effect of your grade. |
| The last frame is unavailable or the export looks different | Scrub slightly earlier. The scaled preview omits full temporal filtering and HEVC compression. |

### Build from source

Install an Xcode Swift toolchain with the macOS 15 SDK or later, then run the following in Terminal.

```bash
git clone https://github.com/pliu2021/log_video_encoder.git
cd log_video_encoder
./build.sh
open "Log Video Encoder.app"
```

The [build script](build.sh) compiles for Intel in Swift 5 language mode, copies the default LUT, license, and app metadata, then applies and verifies an ad hoc signature. FFmpeg and FFprobe are still required at runtime.

[Interface](Sources/App.swift) · [Queue and preview cache](Sources/Workspace.swift) · [Color and LUTs](Sources/Color.swift) · [Media pipeline](Sources/Media.swift) · [Output naming](Sources/OutputNames.swift)

Written by **Pengfei**. The project code is available under the [MIT License](LICENSE). Third-party tools and LUTs have their own licensing terms.

[Back to language selection](#log-video-encoder)

---

## Français

**Une application Mac native et légère pour transcoder des vidéos Log par lots.** Vérifiez l’exposition et les tons chair sur quelques images, appliquez une LUT 3D et exportez chaque plan dans un fichier MP4 HEVC en SDR Rec.709. Vous pouvez ainsi visionner les rushes après un tournage, harmoniser les plans d’une scène ou envoyer des copies plus légères à un client ou à l’équipe de montage. L’aperçu, l’étalonnage et l’encodage se font sur votre Mac.

[Télécharger la v1.5 pour Intel (DMG de 457 ko)](https://github.com/pliu2021/log_video_encoder/releases/download/v1.5/Log-Video-Encoder-1.5-macOS-x86_64.dmg) · [Installation](#installation-et-prérequis) · [Prise en main](#premier-export-par-lots) · [Encodage](#encodage-et-qualité) · [Dépannage](#dépannage) · [Compilation](#compilation-depuis-les-sources)

### Pourquoi l’interface reste légère

L’interface gère la file d’attente, les réglages, l’image affichée et la progression. Lors d’un export 4K, les images en pleine résolution passent directement du décodeur aux filtres puis à l’encodeur dans FFmpeg. SwiftUI évite ainsi de recevoir et de dessiner chaque image du film.

| Choix technique | Avantage pratique |
| --- | --- |
| **Code Swift natif** | SwiftUI et AppKit gèrent les fenêtres, les listes, le glisser-déposer, la sélection de fichiers et l’intégration au Finder. L’application est compilée avec `swiftc -O`, sans moteur de navigateur ni environnement JavaScript embarqué. |
| **Petit téléchargement** | Le DMG Intel de la v1.5 pèse environ **457 ko**. L’application occupe environ **2,5 Mo**, dont 970 ko pour la LUT fournie. FFmpeg et FFprobe s’installent séparément. |
| **Aperçu à la demande** | Seul le plan sélectionné fournit des images d’aperçu. L’image demandée s’affiche en premier, puis les autres sont chargées une par une. L’aperçu conserve les proportions dans un cadre maximal de **1200 × 720**. |
| **Cache disque limité** | Le dossier temporaire conserve les images RVB 16 bits de cinq positions prédéfinies au maximum et d’une position libre. Les réglages successifs réutilisent la même image. Changer de plan renouvelle le cache. |
| **Moins de calculs inutiles** | Quand vous déplacez un curseur, l’application annule les requêtes obsolètes et attend **130 ms** avant de produire un nouvel aperçu. Elle suspend les aperçus pendant l’export. FFmpeg communique sa progression environ deux fois par seconde. |
| **Une seule LUT combinée** | L’application intègre les corrections préalables à la LUT 3D choisie. Les plans consécutifs qui partagent la même LUT, les mêmes corrections et le même gamut réutilisent la table préparée. Le traitement évite d’écrire une vidéo intermédiaire complète sur le disque. |

Aux dimensions maximales, six aperçus RVB 16 bits représentent environ **31 Mo** de données de pixels (6 × 1200 × 720 × 3 × 2 octets). Cette estimation sur disque exclut les en-têtes, les LUT et les autres fichiers temporaires.

**Ces économies concernent l’interface et les aperçus.** FFmpeg utilise l’encodeur logiciel `libx265` sur le processeur. Les plans longs, la 4K et les préréglages lents peuvent encore solliciter fortement le processeur et la mémoire. L’application encode un seul plan à la fois. Réduisez le nombre de threads de travail pour laisser davantage de ressources aux autres applications.

### Installation et prérequis

Il faut un **Mac Intel sous macOS 15 ou ultérieur**. Le DMG et le script de compilation ciblent l’architecture x86_64. Placez `ffmpeg` et `ffprobe` dans le même dossier. L’interface est en chinois simplifié. Les libellés chinois ci-dessous vous permettent de retrouver les commandes à l’écran.

1. Si FFmpeg est déjà installé, passez la première commande. Sinon, installez-le avec Homebrew. Vérifiez que la ligne `Supported pixel formats` contient `yuv420p`.

   ```bash
   brew install ffmpeg
   ffmpeg -hide_banner -h encoder=libx265
   ffprobe -version
   ```

2. Ouvrez le DMG de la [version 1.5](https://github.com/pliu2021/log_video_encoder/releases/tag/v1.5), glissez `Log Video Encoder.app` dans Applications et lancez-le depuis ce dossier. Cette version dispose d’une signature ad hoc et n’a pas fait l’objet d’une notarisation par Apple.
3. Au lancement, l’application cherche les deux exécutables dans `~/ffmpeg`, puis dans son `PATH`, `/usr/local/bin`, `/opt/homebrew/bin` et enfin `/opt/local/bin`. Elle retient le premier dossier qui contient les deux outils exécutables. Relancez l’application après leur installation ou leur remplacement.

### Premier export par lots

1. **Ajoutez les vidéos** (添加视频, ⌘O). Sélectionnez plusieurs fichiers ou déposez-les dans la file à gauche. Les conteneurs courants incluent MOV, MP4, MXF, MKV et M4V. L’application ignore les chemins en double et relève, pour chaque plan, les dimensions, la cadence, la durée et les métadonnées de couleur.
2. **Choisissez le dossier de sortie** (输出目录) **et le rendu** (目标与 LUT). S-Cinetone utilise par défaut la LUT d’émulation fournie. Pour Rec.709, chargez un fichier `.cube` 3D adapté avec 选择 LUT. Vous pouvez remplacer la LUT de chaque rendu.
3. **Examinez quelques images représentatives.** Accédez directement à environ 10 %, 30 %, 50 %, 70 % ou 90 % de sa durée, ou déplacez le curseur jusqu’au moment voulu. Les plans très courts peuvent offrir moins de positions distinctes.
4. **Comparez les corrections.** Ajustez les paramètres sous LUT 前调色. Alternez entre la LUT seule (仅 LUT) et le rendu corrigé (应用调色). Les deux vues appliquent la LUT. Cette comparaison agit uniquement sur l’aperçu. L’export conserve vos corrections. Pour les retirer, cliquez sur Réinitialiser (重置).
5. **Harmonisez une scène.** Étalonnez un plan représentatif, puis appliquez les corrections à tous les plans (应用调色到全部). Affinez ensuite les exceptions, par exemple un gros plan en contre-jour. Les prochains imports héritent du dernier étalonnage appliqué à tous.
6. **Vérifiez les noms et lancez l’export** (开始导出, ⌘E). La barre d’état indique le fichier en cours, la progression et la vitesse. Une fois l’export terminé, cliquez sur 查看导出文件 ou faites un clic droit sur un plan pour afficher la source ou le résultat dans le Finder.

**Quels réglages sont communs au lot ?** Chaque plan conserve ses corrections, son gamut source, sa plage de niveaux et son nom de sortie. La commande 应用调色到全部 ne copie que les sept réglages d’étalonnage. Le dossier, le rendu actif, sa LUT et les paramètres d’encodage sont communs au lot. Si vos caméras nécessitent des LUT différentes, lancez des lots séparés. La file et les réglages ne sont conservés que pendant la session en cours.

### LUT et couleur de la source

- **Vérifiez d’abord le signal d’entrée.** La [LUT d’émulation S-Cinetone](SONY_SCinetone_Emulation.cube) fournie est une table de 33³ points qui convertit le S-Log3 en Rec.709. Les deux rendus produisent du SDR Rec.709. La LUT détermine l’aspect final. Le choix du rendu ne détecte pas automatiquement la courbe de la caméra.
- **Utilisez vos propres LUT.** Choisissez un fichier `.cube` exclusivement 3D de 2 à 128 points par axe. Les fichiers combinés avec une courbe 1D intégrée (« shaper ») ne sont pas pris en charge. Le dossier [luts/](luts/) du dépôt contient aussi des LUT BURANO, Chess, Reversal et Rich Edwardian à charger manuellement. Vérifiez la courbe et le gamut d’entrée ainsi que la plage de sortie de chaque LUT.
- **Couleur de la source** (素材颜色). Pour le Sony S-Log3, choisissez `S-Gamut3.Cine` (par défaut) ou `S-Gamut3`. En mode automatique (自动), la balise `tv` indique une plage limitée. Dans les autres cas, y compris en l’absence de balise, l’application suppose une plage complète. Vous pouvez imposer une plage complète (全范围) ou limitée (视频范围) pour chaque plan.
- **Autres courbes Log.** Choisissez une LUT adaptée à la courbe et au gamut de votre caméra avec une sortie SDR Rec.709. Laissez les corrections avant LUT à leurs valeurs neutres, car les calculs intégrés se font en lumière linéaire à partir du Sony S-Log3.

| Correction avant LUT | Plage et valeur neutre | Points à observer |
| --- | --- | --- |
| Exposition (曝光) | De −3 à +3 EV, 0 par défaut | Commencez par un visage ou un gris moyen |
| Température et teinte (色温、色调) | De 2500 à 12000 K, 6500 K par défaut. Teinte de −50 à +50, 0 par défaut | Observez les zones neutres. Les valeurs négatives tirent vers le vert, les positives vers le magenta |
| Ombres et hautes lumières (阴影、高光) | De −2 à +2 EV chacune, 0 par défaut | Vérifiez séparément les textures sombres et les détails lumineux |
| Saturation et vibrance (饱和度、自然饱和度) | De −100 % à +100 % chacune, 0 % par défaut | La saturation agit sur toute l’image. La vibrance agit davantage sur les couleurs peu saturées |

Si les réglages sont neutres et que le domaine de la LUT va de 0 à 1, l’application conserve la grille d’origine. Sinon, elle crée une table combinée de 65³ points. L’aperçu et l’export utilisent tous deux une interpolation tétraédrique en RVB 16 bits. Évaluez la couleur et l’exposition sur les images fixes, puis exportez un plan court pour juger du mouvement et de la compression.

### Encodage et qualité

| Paramètre | Valeur par défaut et fonctionnement |
| --- | --- |
| Vidéo | MP4, HEVC Main, 8 bits 4:2:0 (`yuv420p`), `hvc1`, `faststart` activé |
| Dimensions et cadence | Premier flux vidéo hors illustration de couverture. Conservation des dimensions et transmission des horodatages sans imposer de cadence fixe |
| Couleur | SDR Rec.709, plage limitée, balises BT.709 pour les primaires, la fonction de transfert et la matrice |
| CRF | **30**, réglable de 0 à 51. Une valeur plus basse préserve généralement plus de détails et augmente la taille du fichier |
| Préréglage x265 | **`slower`**, dix choix de `ultrafast` à `placebo` |
| Threads de travail | Jusqu’à **4** par défaut. De 1 au nombre de processeurs logiques actifs, avec un plafond de 16. La valeur 1 désactive le groupe de threads de travail de x265 |
| Réduction du bruit | Légère par défaut. Désactivée, légère, moyenne ou forte. Les images fixes montrent le filtrage spatial. L’export ajoute un filtrage temporel entre images voisines |
| Optimisation psychovisuelle | Activée par défaut avec quantification adaptative. `psy-rd` s’active à partir de `medium` vers les préréglages plus lents, et `psy-rdoq` à partir de `slow` |
| Audio | Chaque piste est convertie en AAC à **192 kbit/s** par défaut. Débits disponibles de 96, 128, 160, 192, 256 ou 320 kbit/s par piste. Les plans sans audio sont acceptés |

**Comment choisir les réglages ?** Faites un essai sur un plan court. Pour gagner du temps, essayez `fast` ou `medium`. Pour préserver les textures, passez le CRF de 30 à 26 et comparez les cheveux, le feuillage et les ombres avant de lancer le lot. Désactivez la réduction du bruit pour conserver le grain. Le CRF vise un niveau de qualité. La taille finale varie donc selon le contenu.

**Utilisation des ressources.** x265 utilise un seul thread d’encodage d’images. Avec `slow` et les préréglages plus lents, l’analyse anticipée porte sur 24 images. À l’export, le décodage et le filtrage disposent chacun de deux threads au maximum. Le réglage des threads de travail ne concerne que le groupe géré par x265. D’autres threads restent actifs.

**Contenu du fichier livré.** L’export conserve le premier flux vidéo et toutes les pistes audio. Les sous-titres, pièces jointes, flux de données et flux vidéo supplémentaires sont exclus. Les copies de visionnage sont en SDR 8 bits. Gardez les originaux Log pour reprendre l’étalonnage ou produire un master HDR.

### Noms de fichiers, reprise et résultats

- `A001.MOV` devient `A001_SCinetone.mp4` ou `A001_Rec709.mp4`. Dans 输出文件名, vous pouvez omettre `.mp4` ou laisser le champ vide pour revenir au nom par défaut. Évitez les chemins, les caractères `/` et `:` ainsi que les caractères de contrôle.
- L’application recherche les doublons dans le dossier et la file, puis affiche à l’avance les suffixes tels que `_2` et `_3`. Elle écrit un fichier masqué `.partial.mp4` et le renomme à la fin sans écraser de fichier existant. Si le nom prévu est pris en cours d’encodage, elle en choisit un autre.
- Arrêter la file (停止队列) supprime le fichier inachevé et conserve les exports terminés. Si un export échoue, les plans suivants sont traités. Au prochain lancement de la file, les plans en attente sont traités et les exports interrompus ou échoués reprennent depuis le début. Si vous avez changé uniquement les réglages globaux, remettez les plans terminés dans la file avec 重新排队.
- Le pourcentage affiché (占原片) correspond à la taille du fichier exporté divisée par celle de l’original. À 25 %, la copie pèse un quart de l’original. Le débit moyen se calcule en multipliant la taille totale en octets par 8 et en divisant par la durée en secondes. Il inclut l’audio et le conteneur.

### Dépannage

| Symptôme | Vérifications |
| --- | --- |
| FFmpeg fonctionne dans le Terminal mais reste introuvable dans l’application | Vérifiez que les deux outils sont exécutables et dans le même dossier. Une ancienne version dans `~/ffmpeg` peut avoir priorité. Relancez l’application. |
| Échec de lecture ou commande d’export grisée | Vérifiez que FFmpeg décode le plan, que la largeur et la hauteur sont paires et que la durée est lisible. Attendez la fin de l’import. Vérifiez la LUT, les droits d’écriture, les noms et le nombre de plans en attente. |
| Noirs gris ou bouchés, couleurs inattendues | Comparez les plages complète et limitée, puis vérifiez la courbe et le gamut d’entrée de la LUT. Affichez la LUT seule pour isoler l’effet de vos corrections. |
| Dernière image indisponible ou différence entre aperçu et export | Reculez légèrement le curseur. L’aperçu redimensionné ne montre ni le filtrage temporel complet ni la compression HEVC. |

### Compilation depuis les sources

Installez la chaîne de compilation Swift de Xcode avec le SDK de macOS 15 ou ultérieur, puis exécutez ces commandes dans le Terminal.

```bash
git clone https://github.com/pliu2021/log_video_encoder.git
cd log_video_encoder
./build.sh
open "Log Video Encoder.app"
```

Le [script de compilation](build.sh) cible Intel en mode de langage Swift 5. Il copie la LUT par défaut, la licence et les métadonnées de l’application, puis applique et vérifie une signature ad hoc. FFmpeg et FFprobe restent nécessaires à l’exécution.

[Interface](Sources/App.swift) · [File et cache des aperçus](Sources/Workspace.swift) · [Couleur et LUT](Sources/Color.swift) · [Traitement multimédia](Sources/Media.swift) · [Noms de sortie](Sources/OutputNames.swift)

Développé par **Pengfei**. Le code du projet est distribué sous [licence MIT](LICENSE). Les outils et LUT tiers sont soumis à leurs propres conditions de licence.

[Retour au choix de la langue](#log-video-encoder)
