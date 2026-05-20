# zzbooth — Optimization Suggestions

Notes về những trade-off em chọn theo command vs alternatives mà em nghĩ tốt hơn long-term. Mỗi mục có "Why" để sau này dễ judge.

## 1. Thumbnail refresh strategy

**Current (theo command)**: snapshot 1 frame ngay sau `engine.start()` (chờ tối đa ~2s cho frame đầu tới), render thumbnail cho 4 preset, cache vào `@State var thumbnails: [String: NSImage]`. Refresh thêm khi user switch camera. Sau đó không update.

**Suggestion**: Refresh mỗi 1 giây bằng `Timer.publish(every: 1, on: .main, in: .common)`.

- **Why**: Snapshot 1 lần có thể bị stale (khách bước vào khung hình sau khi thumbnail đã chụp → preview chip không match thực tế).
- **Cost**: 4 thumbnail × ~5ms render = 20ms/s extra GPU. Negligible trên M-series.
- **When to switch**: Nếu UX test thấy thumbnail "đông cứng" gây confusing, đổi sang 1s refresh. Code path: `CameraView.generateThumbnails()` đã có sẵn, chỉ cần wrap trong timer.

## 2. Metal kernel build workflow

**Current**: `Filters.metal` ở `zzboothCore/Sources/zzboothCore/Services/`. SPM **không auto-compile** `.metal` → metallib (đã test, SPM chỉ copy raw). Phải pre-compile manually:

```bash
cd zzboothCore
xcrun metal -c Sources/zzboothCore/Services/Filters.metal -o /tmp/Filters.air
xcrun metallib /tmp/Filters.air -o Sources/zzboothCore/Resources/default.metallib
```

File `Resources/default.metallib` check vào git. `.metal` source được `exclude` trong Package.swift (tránh SPM copy raw vào bundle).

**Suggestion**: Add SwiftPM build plugin `MetalCompilerPlugin` (.executable target) tự chạy compile khi build.

- **Why**: Dev quên re-compile sau khi sửa kernel → silent bug (cũ vẫn được dùng).
- **Cost**: Plugin tooling phức tạp hơn ~100 dòng. Alt: thêm script `Scripts/build-metal.sh` + Makefile target.
- **Decision rule**: Nếu kernel ổn định, manual recompile fine. Nếu iterate nhiều kernel, đầu tư plugin.

## 3. Photo capture re-encoding path

**Current**: `engine.capturePhoto(applying: pipeline)` flow:
1. `AVCapturePhotoOutput` xuất HEIC raw → `Data`
2. `CIImage(data: rawHEIC)` decode
3. `pipeline.apply(to:)` build CI graph
4. `CIContext.heifRepresentation` re-encode

**Suggestion**: Configure `AVCapturePhotoOutput` để get `CVPixelBuffer` instead of compressed HEIC, apply filter trên pixel buffer, encode 1 lần ra HEIC.

- **Why**: Hiện tại decode+re-encode = lossy roundtrip + double work. Direct pixel buffer giữ full quality.
- **Implementation**: `AVCapturePhotoSettings(format: [kCVPixelBufferPixelFormatTypeKey: kCVPixelFormatType_420YpCbCr8BiPlanarFullRange])` + delegate method `photoOutput(_:didFinishProcessingPhoto:)` → `photo.pixelBuffer` (CVPixelBuffer).
- **Trade-off**: Code phức tạp hơn (no fileDataRepresentation, phải tự encode).

## 4. CIImage caching

**Current**: `CIContext` options `[.cacheIntermediates: false, .useSoftwareRenderer: false]` theo command.

**Suggestion**: Bật `.cacheIntermediates: true` cho preview path, giữ `false` cho photo capture path.

- **Why**: Filter chain cho 30fps preview có nhiều intermediate (Chrome → ColorControls → TempTint). Caching giúp tránh re-build graph mỗi frame. Photo capture là one-shot, không cần cache.
- **Cost**: Memory ~50-100MB cho intermediates ở HD res.
- **Implementation**: Hai CIContext instance — `previewContext` (cache on) và `captureContext` (cache off). Update `SharedMetalContext`.

## 5. Halation kernel quality

**Current**: 1-pass `CIGaussianBlur radius: 5` trên highlight mask.

**Suggestion**: 2-pass separable blur (horizontal + vertical) + downsample 2x trước blur.

- **Why**: Single-pass gaussian là expensive ở 1920×1080. Separable + downsample giảm work ~4×, gần như indistinguishable visually.
- **Implementation**: 2 custom Metal kernel `halationBlurH` và `halationBlurV` (1D gaussian taps), apply tuần tự. Hoặc dùng `CIAreaAverage` + custom upsample.

## 6. Film grain stability

**Current**: Grain seed = `CACurrentMediaTime()` → grain pattern thay đổi mỗi frame → visible "static" effect (đúng style Cinestill nhưng quá noisy).

**Suggestion**: Seed cố định per-session (1 lần khi enter view), grain pattern không animate.

- **Why**: Cinestill 800T grain stationary on film, không twinkling. Animating mỗi frame quá artificial cho mockup booth.
- **Trade-off**: Mất "live noise" feel. Có thể compromise: seed change mỗi N frames (e.g., 6 = 5fps grain refresh).
- **Implementation**: `FilterPipeline.grainSeed: Float` property, set 1 lần trong init.

## 7. Filter pipeline thread isolation

**Current**: `FilterPipeline.apply(to:)` chạy trên MainActor (MetalCameraPreviewView Coordinator.draw runs MainActor). CIImage graph build = nhẹ, OK.

**Suggestion**: Nếu add nhiều filter nặng (face detect, beauty), tách graph build ra background queue, gửi finished CIImage tới render queue qua actor message.

- **Why**: Hiện tại main thread đảm nhiệm graph build + GPU command submit. M4 Pro chưa nghẹt. Nếu add ML inference, main thread sẽ đụng frame deadline.
- **Implementation**: Wrap `apply(to:)` trong `actor FilterGraphBuilder`, MetalCameraPreviewView.Coordinator nhận output qua AsyncStream.

## 8. Continuity Camera switching reliability

**Current**: `switchCamera(to:)` reconfigures session synchronously. Continuity Camera (iPhone) connection có thể time-out lâu (~3-5s).

**Suggestion**: Show loading indicator khi switching, add timeout 10s với fallback.

- **Why**: User bấm Continuity device → app freeze 5s là bad UX.
- **Implementation**: `@State var isSwitchingCamera: Bool` trong CameraView, overlay spinner khi true.

---

## Build setup checklist (ai pull repo lần đầu)

1. Open `zzbooth.xcodeproj` trong Xcode 26+.
2. **Camera permission**: Target `zzbooth` → Build Settings → `INFOPLIST_KEY_NSCameraUsageDescription = "zzbooth cần camera để chụp ảnh khách"`.
3. **App Sandbox**: Target → Signing & Capabilities → App Sandbox → tick **Camera**.
4. **Add local package**: File → Add Package Dependencies → Add Local → chọn `zzboothCore/` → link product `zzboothCore` vào target `zzbooth`.
5. **Metal kernel rebuild** (nếu sửa `Filters.metal`):
   ```bash
   cd zzboothCore
   xcrun metal -c Sources/zzboothCore/Services/Filters.metal -o /tmp/Filters.air
   xcrun metallib /tmp/Filters.air -o Sources/zzboothCore/Resources/default.metallib
   ```
6. Cmd+R chạy.
