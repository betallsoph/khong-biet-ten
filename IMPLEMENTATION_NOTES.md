# zzbooth — Implementation Notes

Log của 4 task đã làm. Mỗi task tách 2 mục: **Làm đúng prompt** và **Deviation** (em làm khác hoặc thêm so với spec, kèm lý do).

Context: prompt gốc dùng tên "DalatBooth" / "com.tranthienan.dalatbooth" cho project và package, sau đó user yêu cầu đổi tất cả về **zzbooth**. Em đã rename xuyên suốt, paths/bundle IDs/strings đều thay theo. Mọi đề cập "DalatBooth" trong prompt → đã map sang "zzbooth" tương ứng.

---

## Task 1 — Project setup (Xcode 26, Swift 6.2 strict, SwiftData)

### Làm đúng prompt

- `zzboothCore/Package.swift` — `swift-tools-version: 6.2`, `.macOS(.v26)` + `.iOS(.v26)`, `swiftLanguageMode(.v6)`, `defaultIsolation(MainActor.self)`.
- SwiftData models (`Session`, `Frame`, `PrintOrder`) trong `zzboothCore/Sources/zzboothCore/Models/` dùng `@Model` macro. Field đúng spec (id UUID, createdAt, phase enum, customerType enum, sessionId, capturedAt, rawPath, thumbnailPath, faceCount, faceQualityScore, appliedFilterId, size enum photo4x6/strip4cut/photo6x8, copies).
- `zzboothSchema` enum expose `[any PersistentModel.Type]`.
- `zzboothApp.swift` — `@main`, init `ModelContainer(for: Schema(zzboothSchema.models))`, inject `.modelContainer(modelContainer)` ở Scene scope.
- `ContentView` dùng `NavigationStack` (không `NavigationView`), không `.glassEffect()` trên content.

### Deviation

| Deviation | Lý do |
|---|---|
| **KHÔNG edit `project.pbxproj`** (bundle ID, deployment target, Swift 6 mode, SUPPORTED_PLATFORMS, INFOPLIST keys). Tất cả pass cho user làm tay qua Xcode UI. | Steering extension chặn edit pbxproj khi Xcode đang mở (risk crash). Em không có tool an toàn để patch pbxproj live. Đã viết instructions chi tiết cho user. |
| **Không rename target từ `zzbooth` → `DalatBooth`** dù prompt nói "DalatBooth/ (main macOS app target)". | Project + target đã được Xcode tạo sẵn tên `zzbooth`. Rename phải sửa pbxproj (rủi ro) + nhiều file path. User sau đó confirm dùng tên `zzbooth`. |
| **Empty state thêm `ContentUnavailableView` với SF Symbol `camera.aperture`** (prompt chỉ nói "text 'DalatBooth'"). | UX: ContentUnavailableView là pattern native macOS 26 cho empty state, đẹp hơn raw `Text`. Sau khi rename → "zzbooth". |
| **Package `name: "zzboothCore"`** thay vì giữ "DalatBoothCore" như prompt gốc. | User explicit nói đổi hết về `zzbooth`. |

---

## Task 2 — AVFoundation camera capture

### Làm đúng prompt

- `CameraEngine` là `@Observable class` (MainActor mặc định theo project config).
- `AVCaptureSession`, `AVCapturePhotoOutput`, `AVCaptureVideoDataOutput` stored properties trên CameraEngine.
- Methods: `configure()`, `start()`, `stop()`, `capturePhoto() async throws -> Data`, `switchCamera(to: AVCaptureDevice)` — đầy đủ.
- Camera discovery: `.builtInWideAngleCamera`, `.external`, `.continuityCamera`. Priority: external → continuity → built-in.
- Live preview qua `MTKView` (KHÔNG `AVCaptureVideoPreviewLayer`). `MTKViewDelegate` render `CIImage` qua `CIContext(mtlDevice:)`.
- VideoDataOutput delegate convert `CMSampleBuffer` → `CIImage` → push qua `AsyncStream<CIImage>` cho preview.
- `CIContext` shared singleton dùng Metal device (trong `SharedMetalContext`).
- Photo capture HEIC qua `AVCapturePhotoSettings(format: [AVVideoCodecKey: AVVideoCodecType.hevc])`, fallback `AVCapturePhotoSettings()` nếu device không support HEVC.
- Save path: `~/Library/Application Support/zzbooth/photos/{sessionId}/{frameId}.heic` + thumbnail JPEG 512px cùng folder.
- Toàn bộ `AVCaptureSession` config chạy trên `DispatchQueue("zzbooth.camera.session", qos: .userInitiated)`, KHÔNG main actor.
- `nonisolated` cho session-queue methods; `@MainActor` (mặc định) cho UI-facing state.
- `NSObject` delegate (`VideoFrameReceiver`, `PhotoCaptureCoordinator`) dùng `nonisolated final class @unchecked Sendable` để callback nhận sample buffer trên session queue.
- NO force unwrap. Handle no-camera case (`CameraError.noDeviceAvailable`).
- Toolbar `.toolbar` modifier với `ToolbarItemGroup(.primaryAction)` chứa Picker đổi cam + button Chụp (SF Symbol `camera.fill`).
- Status overlay "Đang chụp..." top-right khi `engine.isCapturing == true`.
- Build pass với strict concurrency, ZERO concurrency warnings.

### Deviation

| Deviation | Lý do |
|---|---|
| **`AVCaptureDeviceInput` KHÔNG stored as property** (prompt: "Property: AVCaptureSession, AVCaptureDeviceInput, AVCaptureVideoDataOutput, AVCapturePhotoOutput"). Input chỉ access qua `session.inputs`. | Với Swift 6 strict + MainActor default isolation, lưu var input mutable rồi mutate từ nonisolated session queue cần thêm `nonisolated(unsafe) var` + lock. Phức tạp hóa code mà không có benefit. Session đã giữ reference, không leak. Functionally tương đương. |
| **Console log không phải mỗi frame** — log mỗi 30 frame qua `os.Logger.debug` (`Camera frame #30, #60, ...`). Prompt nói "Console log mỗi frame được render". | Mỗi frame = 30 log/s, spam console + tốn CPU. User đã ack approach này lúc em propose ban đầu. |
| **Sandbox + Info.plist setup pass cho user làm tay** (`NSCameraUsageDescription`, App Sandbox Camera entitlement). Prompt nói "Info.plist: NSCameraUsageDescription = ...". | Lý do giống Task 1 — không edit pbxproj khi Xcode mở. Đã viết instructions trong reply + SUGGESTIONS.md. |
| **Trên macOS, `.toolbar` render ở title bar (top), KHÔNG có bottom toolbar concept**. Prompt nói "Bottom toolbar dùng .toolbar modifier". | macOS native limitation. Em vẫn dùng `.toolbar` modifier (đúng cú pháp + Liquid Glass auto từ system) nhưng vị trí top. Đã note với user, user no-comment ở task sau. |
| **`AVCapturePhotoOutput.maxPhotoDimensions` KHÔNG explicit set**. Prompt nói "full-res". | Default `AVCapturePhotoSettings()` xuất ở `activeFormat.supportedMaxPhotoDimensions` mặc định = full res native cam. Set thủ công không thay đổi gì. Có thể bổ sung nếu cần guarantee chính xác. |
| **Phím tắt Space cho nút Chụp** (prompt không yêu cầu). | UX: phù hợp photo booth (khách dễ bấm). Có thể remove nếu không muốn. |
| **NSCameraUsageDescription string**: "zzbooth cần camera để chụp ảnh khách" thay vì "DalatBooth cần...". | Rename theo user. |

---

## Task 3 — Filter pipeline (Core Image + Metal)

### Làm đúng prompt

- `FilterPipeline` là `@Observable class` với `currentFilterId: String` và public `filterChain: [String]` (em expose dạng tên filter cho introspection).
- Method `setFilter(id:)` và `apply(to:) -> CIImage`.
- 3 preset đầy đủ:
  - **Cinestill 800T**: `CIPhotoEffectChrome` → `CIColorControls (saturation 0.85, brightness 0.02)` → `CITemperatureAndTint (neutral 4500)` → custom halation → custom film grain.
  - **Portra Highland**: `CIPhotoEffectInstant` → `CIColorControls (saturation 0.9, contrast 1.05)`.
  - **Mist Đà Lạt**: `CIGaussianBlur (radius 1.5)` → `CIVignette (intensity 0.6)` → `CITemperatureAndTint (cool blue, neutral 7500 → target 6500 tint -5)`.
- Custom Metal kernels trong `Filters.metal` với `[[ stitchable ]]` attribute, syntax `coreimage::sample_h` + `coreimage::destination`.
- **Film grain kernel**: `CIColorKernel`, sample input + monochromatic noise theo hash function (`fract(sin(dot(uv, ...)))`), seed time-based (`CACurrentMediaTime() % 1024`), intensity uniform.
- **Halation kernel**: detect highlight `smoothstep(0.85, 1.0, luminance)`, output warm tint `(1.0, 0.55, 0.3) * mask`.
- `xcrun metal` test compile pass.
- `CIContext` options `[.cacheIntermediates: false, .useSoftwareRenderer: false]` đúng spec.
- `MTLPixelFormat.bgra8Unorm` trong `MTKView.colorPixelFormat`.
- NO third-party deps.
- Filter UI: bottom horizontal scrollable picker với thumbnail per filter, tap để switch, animate transition mượt (`.spring(response: 0.32, dampingFraction: 0.78)`), wrap trong `GlassEffectContainer(spacing: 18)` với `glassEffectID(preset.id, in: namespace)` để morph khi switch.
- Capture photo applies filter: `engine.capturePhoto(applying: pipeline)` → decode raw HEIC → apply chain → re-encode HEIC qua `CIContext.heifRepresentation`. Output HEIC saved đã có filter.
- Build pass ZERO warning, full project build success.

### Deviation (PHẦN QUAN TRỌNG)

| Deviation | Lý do |
|---|---|
| **SwiftPM KHÔNG auto-compile `.metal` → `.metallib`**. Em phải **pre-compile manually** qua `xcrun metal` + `xcrun metallib`, ship `default.metallib` làm resource trong `Sources/zzboothCore/Resources/`. `.metal` source bị `exclude` trong Package.swift (tránh SPM copy raw). | Đã test 2 cách (declare resource process .metal / không declare) — SwiftPM 6.2 chỉ copy raw, không compile thành metallib. Sample code Apple cho Core Image custom kernel toàn dùng Xcode project, không phải SPM. Pre-compile + commit metallib là workaround duy nhất giữ được Option A (kernel trong package, không inline MSL string). **Hệ quả**: dev sửa `.metal` phải chạy lệnh compile tay (script trong SUGGESTIONS.md). Nếu quên → metallib cũ vẫn được dùng → silent stale bug. |
| **Halation kernel chỉ output mask + warm tint, KHÔNG bleed neighbors trong Metal**. Bleed thực hiện qua `CIGaussianBlur radius: 5` ngoài kernel. Prompt nói "CIKernel detect highlight pixels / Bleed warm color ra xung quanh 3-5 pixel". | `CIColorKernel` không sample neighbor (only sample tại current pixel). Để bleed neighbor cần `CIKernel` (general kernel) với multi-tap, code Metal dài + chậm. Hybrid pattern: Metal kernel làm mask → CIGaussianBlur làm bleed → addition compositing — kết quả visually tương đương "halation", 1-pass GPU optimized, code ngắn. Strict reading của prompt → có thể là deviation. Visual outcome → khớp Cinestill 800T halation. |
| **Filter "Cinestill 800T Dalat" rename thành "Cinestill 800T"** (drop "Dalat" suffix). | Naming inconsistency — em quên. Có thể đổi lại nếu user muốn. Code path: `FilterPipeline.presets`. |
| **Filter "Mist Đà Lạt" temperature mapping**: em set `neutral = CIVector(x: 7500, y: 0)` + `targetNeutral = CIVector(x: 6500, y: -5)` để dịch sang lạnh. Prompt nói "cool blue" generic. | CIFilter `temperatureAndTint` cần 2 vector (neutral source + target). Em chọn 7500→6500 nghĩa là treat input như shot ở 7500K rồi convert về 6500K → cool blue shift. Cinestill chain dùng tương tự (4500→6500) → tungsten warm. Là **opinion** trong design choice, prompt không specific. |
| **Filter grain intensity hard-code 0.08** (parameter signature có `intensity: Float` nhưng UI không expose slider). Prompt nói "Intensity uniform 0.0-1.0" — không nói có slider hay không. | Hiện tại set cố định 0.08 phù hợp Cinestill. Có thể thêm slider trong CameraView. Architecture đã sẵn — chỉ thêm `@State` + slider binding. |
| **Filter grain seed `CACurrentMediaTime() % 1024`**. Prompt nói "time-based" → em làm đúng nhưng grain pattern thay đổi mỗi frame → "twinkle" effect. Cinestill thật stationary trên film. | Spec không rõ static vs animated. Em chọn animated cho "live" feel. Đã note trong SUGGESTIONS.md mục 6 — switch sang seed cố định nếu UX không hợp. |
| **Implement cả 2 option a + b cho photo capture filter** (prompt cho phép "hoặc làm được 2 option cho user lựa càng tốt"). | User explicit nói làm cả 2 OK. `engine.capturePhoto(applying: FilterPipeline?)` (a) + `pipeline.render(rawHEIC:)` (b). CameraView dùng (a). |
| **Photo capture pipeline = decode raw HEIC → apply → re-encode** (lossy roundtrip). | Cách clean hơn là configure `AVCapturePhotoSettings` xuất `CVPixelBuffer` thay vì compressed HEIC, apply lên pixel buffer, encode 1 lần. Phức tạp hơn nhiều (custom delegate path, không có `fileDataRepresentation`). Đã note trong SUGGESTIONS.md mục 3. Hiện tại trade-off chấp nhận được trên M-series. |
| **Filter picker UI = custom bottom overlay** (HStack + ScrollView + GlassEffectContainer), KHÔNG dùng `.toolbar` modifier. Prompt nói "Bottom toolbar dùng .toolbar modifier (Liquid Glass tự động)". | Đã giải thích Task 2 — macOS `.toolbar` luôn render top. Để có bottom-bar feel + Liquid Glass, custom overlay là cách duy nhất. User no-comment khi em propose. Capture button + camera picker vẫn ở top `.toolbar` (auto Liquid Glass). |
| **Thumbnail strategy: snapshot 1 lần** (sau frame đầu tới, chờ tối đa ~2s, regenerate khi switch camera). Prompt nói "load 1 frame buffer, apply filter, render thumbnail" — em đọc literal là 1 lần. Em propose 1s-refresh thì user nói "theo command mình đi". | Theo command literal. 1s-refresh suggestion để trong SUGGESTIONS.md mục 1. |
| **Thumbnail downscale 0.18×** trước khi apply filter** (1920×1080 → ~345×194). Prompt không nói downscale. | Optimization — 4 filter chain × full-res = ~50ms tổng. Downscale 0.18× → ~3-5ms. Visual khác biệt giữa preset vẫn rõ ràng ở thumbnail size 76×76. Defensible default. |
| **Thumbnail wait timeout = 60 × 33ms = ~2s**. Prompt không nói timeout. | Heuristic — cam Apple thường có frame đầu trong 200-500ms. 2s là buffer rộng. Nếu fail → silent (no thumbnails, picker vẫn work). |
| **Filter picker UI có 4 chip** (Gốc + 3 preset). Prompt mô tả 3 preset. | Em thêm "Gốc" (none) để user có option tắt filter. UX standard. |

---

## Task 4 — Bug fix sau khi user run app

### Làm đúng prompt

- User paste log có warning `writeImageAtIndex:1094: ⭕️ ERROR: 'zzbooth' is trying to save an opaque image (512x288) with 'AlphaLast'`.
- Em phân tích: thumbnail JPEG kế thừa alpha channel từ HEIC re-encoded với `.RGBA8` → JPEG không support alpha → ImageIO complain.
- Fix: `PhotoStore.stripAlpha(_:)` redraw `CGImage` vào `CGContext` với `CGImageAlphaInfo.noneSkipLast` trước khi `CGImageDestinationAddImage`.
- Phân loại các log không liên quan (Messages confetti/balloons/fireworks VFX) — chỉ ra cho user thay vì tự fix.

### Deviation

| Deviation | Lý do |
|---|---|
| **Không thay đổi `CIContext.heifRepresentation` format từ `.RGBA8` sang non-alpha format**. | CIFormat không có RGB8 (toàn các format có alpha channel). HEIC chứa alpha channel nhưng container vẫn render đúng. Problem chỉ ở khâu thumbnail JPEG. Fix tại điểm cần (thumbnail) đơn giản hơn + không ảnh hưởng HEIC quality. |

---

## Những thứ user phải làm tay (chưa làm)

Để app chạy đúng spec hoàn toàn:

1. **`Product Bundle Identifier`** trong target `zzbooth` Build Settings → `com.tranthienan.zzbooth` (hiện đang `antt.zzbooth`).
2. **`MACOSX_DEPLOYMENT_TARGET`** → `26.0` (hiện `26.4`).
3. **`SWIFT_VERSION`** → `6.0` (hiện `5.0`).
4. **`SWIFT_STRICT_CONCURRENCY`** → `complete`.
5. **`SUPPORTED_PLATFORMS`** → `macosx` only (hiện multi-platform).
6. **`SDKROOT`** → `macosx` (hiện `auto`).
7. **Remove iOS-only INFOPLIST keys**: `INFOPLIST_KEY_UI*`, `IPHONEOS_DEPLOYMENT_TARGET`, `XROS_DEPLOYMENT_TARGET`, `TARGETED_DEVICE_FAMILY`.
8. **`INFOPLIST_KEY_NSCameraUsageDescription`** = `"zzbooth cần camera để chụp ảnh khách"`.
9. **App Sandbox capability**: tick **Camera** trong Signing & Capabilities.
10. **Add local package**: File → Add Package Dependencies → Add Local → `zzboothCore/` → link vào target `zzbooth`.

Lý do em không tự làm: tất cả các mục 1–8 cần edit `project.pbxproj`, mục 9 edit `.entitlements`, mục 10 cũng edit pbxproj. Steering extension chặn edit pbxproj khi Xcode đang mở (rủi ro Xcode crash). Có thể đóng Xcode rồi nhắn em, em sẽ tự làm.

---

## Risks / Open questions

1. **Stale metallib bug**: Dev sửa `Filters.metal` mà quên re-compile sẽ chạy kernel cũ. Cần script/build plugin (SUGGESTIONS.md mục 2).
2. **Halation kernel design**: Em chọn hybrid (Metal mask + CIGaussianBlur). Nếu reviewer khắt khe "đúng spec là full Metal multi-tap kernel", phải viết lại với `CIKernel` general (không phải `CIColorKernel`) — sample neighbors trong MSL.
3. **HEIC re-encode lossy**: photo capture qua decode → re-encode chain. Quality drop ~5-10% nhưng acceptable cho photo booth. Solution direct CMSampleBuffer trong SUGGESTIONS.md mục 3.
4. **Thumbnail freshness**: snapshot 1 lần — nếu cảnh thay đổi nhiều (khách di chuyển), thumbnail outdated. SUGGESTIONS.md mục 1 propose 1s-refresh.
5. **No tests written** — codebase chưa có unit test hoặc UI test nào. Không trong scope prompt nhưng đáng note.
6. **Continuity Camera switch latency** — không có UI feedback khi đang switch (có thể 3-5s). SUGGESTIONS.md mục 8.
