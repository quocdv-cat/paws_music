# BÁO CÁO KIỂM TOÁN KỸ THUẬT TOÀN DIỆN — PAWS MUSIC (PAWSE) `v1.6.0+10`

> **Phạm vi kiểm toán:** Toàn bộ mã nguồn Dart (`lib/`), cấu hình/mã native Android (`android/`), manifest cập nhật (`update/`), và bộ kiểm thử (`test/`) tại mốc phiên bản `1.6.0+10` (`pubspec.yaml:19`, baseline commit `871085c`, kèm bổ sung bộ kiểm thử `test/comprehensive_audit_test.dart` tại commit `0308566` và lộ trình sản phẩm tại `37851a3`).  
> **Nguyên tắc trung thực dữ liệu:** Mọi nhận định đều đối chiếu trực tiếp tới tệp và dòng mã thực tế (`File:Line`). Không bịa đặt số liệu FPS, thời gian render frame (UI/Raster ms), hay mức tiêu thụ RAM/pin thực tế — các chỉ số phụ thuộc thiết bị thật và Flutter DevTools đều được đánh dấu rõ là **`NOT TESTED` / `Needs device profiling`**. Tuyệt đối không in cookie, token, `SAPISID`, hay định danh tài khoản thật.

---

## 1. Executive Summary

### 1.1. Tổng quan tình trạng dự án Pawse (`1.6.0+10`)
**Pawse (Paws Music)** là ứng dụng nghe nhạc đa nguồn (nhạc cục bộ Android MediaStore + phát trực tuyến/tải về qua YouTube Music InnerTube + đài Radio + lời bài hát đồng bộ LRCLIB) được xây dựng trên Flutter/Riverpod/Drift với giao diện Liquid Glass và engine karaoke 60fps.

Kiến trúc tổng thể có nhiều điểm sáng rõ nét (cấu hình SQLite WAL, `LyricsMotionEngine` cô lập rebuild theo dòng đang hát, quy trình kiểm tra 9 bước của `AppUpdateService`, nền tảng `AppMotion`/`SpringMotion`, và cơ chế `ImageCache` giới hạn 80 MB / 250 ảnh). **Tuy nhiên, ở thời điểm hiện tại (`1.6.0+10`), dự án CHƯA SẴN SÀNG phát hành Production** do tồn tại **4 lỗi `CRITICAL`** và **20 lỗi `HIGH`** ảnh hưởng trực tiếp tới 4 trụ cột cốt lõi:
1. **Bảo mật phát hành & cập nhật OTA:** Bản build `release` hiện đang ký bằng khóa `debug` công khai (`android/app/build.gradle.kts:32`), vô hiệu hóa hoàn toàn cơ chế xác minh chữ ký APK khi cập nhật; đồng thời `manifest.json` không có chữ ký mật mã độc lập và session Google/YTM lưu dạng plaintext trong `SharedPreferences`.
2. **Trải nghiệm phát nhạc nền & hiệu ứng âm thanh:** Nạp đơn lẻ 1 bài vào `just_audio` làm mất hoàn toàn nút **Next/Prev** trên thông báo, màn hình khóa và Bluetooth; tính năng **Virtualizer / 3D Audio** và **REVERB** chỉ là UI + `SharedPreferences` giả (0% DSP); **Bass Boost** thực chất dùng `AndroidLoudnessEnhancer` toàn dải; 3/6 cài đặt phát nhạc (`resumePlayback`, `autoPlay`, `enableNotification`) chưa nối xuống engine; và `setQueue()` phá vỡ `ShuffleMode.on`.
3. **Toàn vẹn dữ liệu thư viện & SQLite:** Quét lại thư viện (`SongRepository.upsertSongs` dùng `InsertMode.insertOrReplace`) **xóa sạch** `playCount`, `isFavorite`, `lastPlayed`, `dateAdded`, `artworkPath` và tag người dùng đã sửa; `removeMissingSongs()` không kiểm tra quyền đọc bộ nhớ trước khi xóa; 3 bảng phụ thiếu khóa ngoại `ON DELETE CASCADE` gây dữ liệu mồ côi.
4. **Ổn định UI & tích hợp YouTube Music:** Trùng `Hero(tag: 'artwork-${song.id}')` giữa `SongListTile` và `MiniPlayer` gây crash `FlutterError` khi mở Player từ Search/Favorites; cơ chế `isAuthExpired` (401/403) bị nuốt lỗi hoàn toàn; và cache 2 tầng (15 phút vs 20 phút) khiến `forceRefresh: true` trả về link stream cũ đã hết hạn.

### 1.2. Phạm vi & Tổng số hạng mục đã kiểm tra
- **Số phân hệ mã nguồn kiểm toán:** **8 phân hệ chuyên sâu (Sections A–H)** gồm **96 hạng mục kỹ thuật chi tiết** (Audio Engine, Equalizer/DSP, Playback Settings, Music Library/MediaStore, YouTube Music Auth/Stream/UI, APK In-App Update 9 bước & bảo mật, Animation/GPU/Reduce Motion, Drift SQLite & Repositories).
- **Bộ kiểm thử & môi trường:** Rà soát chất lượng toàn bộ **22 file test sẵn có** (`183` test cases), phân tích độ phủ từng module trên **86 file trong `coverage/lcov.info`**, và bổ sung mới **1 file kiểm thử đặc tả lỗi** (`test/comprehensive_audit_test.dart`, **25** test cases trong đó có **18** test `BUG-PROOF:` chứng minh trực tiếp lỗi đang tồn tại).

### 1.3. Tổng hợp kết quả kiểm thử tự động
- **Tổng số bài test đã chạy:** **`208`** (`183` bài có sẵn + `25` bài mới trong `test/comprehensive_audit_test.dart`)
- **Kết quả chạy toàn bộ suite (`flutter test --no-pub -j 2`):** **`PASS: 208` / `FAIL: 0` / `SKIP: 0`**
- **Phân tích tĩnh (`flutter analyze`):** **`No issues found!`** (exit code `0`)
- **Độ phủ mã nguồn (đo trước khi thêm test mới, trên 183 test sẵn có):** **`58.63%`** tổng thể (`8,549 / 14,581` dòng) / **`61.96%`** nếu loại trừ file sinh tự động `app_database.g.dart` (`8,103 / 13,077` dòng).

### 1.4. Bảng thống kê lỗi & cảnh báo theo mức độ nghiêm trọng

> Bảng dưới đây khớp 1-1 với danh sách chi tiết tại **Mục 3**, **Mục 4 (46 Lỗi đã xác nhận — Confirmed Bugs)** và **Mục 5 (22 Rủi ro tiềm ẩn / Cảnh báo kỹ thuật — Potential Risks & Warnings)**.

| Mức độ nghiêm trọng | Lỗi đã xác nhận (Mục 4) | Trong đó có test `BUG-PROOF:` | Rủi ro tiềm ẩn / Cảnh báo (Mục 5) | Tổng hạng mục cần lưu ý | Ghi chú phân bổ theo phân hệ |
|---|---:|---:|---:|---:|---|
| **`CRITICAL`** | **4** | 2 | **0** | **4** | A (1), B (1), D (1), F (1) |
| **`HIGH`** | **20** | 10 | **2** | **22** | Bugs: A (5), B (1), C (3), D (3), E (3), F (1), G (2), H (2). Risks: G (1 - Stacked `BackdropFilter` cần profile), Test (1 - Mock/Tautology) |
| **`MEDIUM`** | **17** | 5 | **13** | **30** | Bugs: A (2), B (2), D (2), E (5), F (3), G (1), H (2). Risks: A (6), D (3), E (1), G (2), H (1) |
| **`LOW`** | **5** | 1 | **7** | **12** | Bugs: A (1), E (2), F (1), G (1). Risks: A (3), B (1), F (1), G (1), H (1) |
| **`INFO`** *(Baseline đạt chuẩn)* | **—** | — | **—** | *(Ghi nhận `PASS`)* | Manifest foreground service, WAL SQLite, `AppMotion` foundation, `ArtworkImage` cap, `AppUpdateService` 9-step core |
| **Tổng cộng** | **46** | **18** | **22** | **68** | **100% khớp giữa Mục 1, Mục 3, Mục 4 và Mục 5** |

---

## 2. Environment

### 2.1. Thông số công cụ & SDK thực tế đo được
| Thành phần | Phiên bản / Giá trị xác thực | Nguồn kiểm chứng |
|---|---|---|
| **Hệ điều hành Host** | Windows 11 (`Version 10.0.26100.9974`, 24H2) | `flutter doctor -v` |
| **Flutter SDK** | `3.44.8` • channel `stable` (`revision 058e0af2c2`, `2026-07-23`) | `flutter --version` |
| **Flutter Engine** | hash `13ffd72b2f9a5ca4db2a74ea52d5353ec2e8f939` (`revision 0cd610717b`) | `flutter --version` |
| **Dart SDK** | `3.12.2` (`pubspec.yaml` yêu cầu `sdk: ^3.12.2`) | `flutter --version`, `pubspec.yaml:22` |
| **Flutter DevTools** | `2.57.0` | `flutter --version` |
| **Android SDK / Build-Tools** | `37.0.0` (`Platform android-37.0`, `build-tools 37.0.0`, Emulator `37.3.10.0`) | `flutter doctor -v`, `build.gradle.kts:9` (`compileSdk = 37`) |
| **JDK** | OpenJDK `25.0.3+-15898627-b508.16` (bundled Android Studio JBR) | `flutter doctor -v` |
| **Gradle Wrapper** | `9.7.1` (`gradle-9.7.1-bin.zip`) | `android/gradle/wrapper/gradle-wrapper.properties:4` |
| **Android Gradle Plugin (AGP)** | `9.0.1` (`com.android.application`) | `android/settings.gradle.kts:22` |
| **Kotlin Gradle Plugin** | `2.3.20` (`org.jetbrains.kotlin.android`) | `android/settings.gradle.kts:23` |
| **App Package & Version** | `com.example.paws_music` • `1.6.0+10` (`JavaVersion.VERSION_17`) | `android/app/build.gradle.kts:8-40`, `pubspec.yaml:19` |
| **Thiết bị kết nối (ADB)** | `emulator-5554` (`sdk_gphone64_x86_64`, Android 17 API 37, `emu64xa`, `transport_id:1`), cùng host `windows` & `chrome` | `adb devices -l`, `flutter doctor -v` |

### 2.2. Cảnh báo toolchain & Giới hạn môi trường kiểm thử
1. **Không có thiết bị Android vật lý (`physical device`):** Chỉ quan sát thấy trình giả lập `emulator-5554` đang kết nối ở trạng thái idle; không thực hiện cài đặt chạy thử hay đo hiệu năng trực tiếp trên thiết bị thật (cũng không sử dụng `flutter doctor` làm phép đo runtime). Lưu ý `flutter doctor -v` báo `! Some Android licenses not accepted` và Visual Studio thiếu C++ desktop workload (không ảnh hưởng build Android).
2. **Giới hạn của Unit/Widget Test trên Host Windows:**
   - Khi chạy `flutter test`, biến `Platform.isAndroid` mang giá trị `false` và hằng số `FLUTTER_TEST` kích hoạt các nhánh mock/guard; do đó nhánh native `com.example.paws_music/media_scanner` trong `MusicLibraryService` hoặc `AudioService` foreground trên Android không được thực thi thực tế nếu không dùng mock channel hoặc chạy trên Android.
   - Các `MethodChannel` / `EventChannel` của `just_audio`, `audio_session`, `on_audio_query_pluse`, `com.example.paws_music/media_scanner`, và `com.example.paws_music/app_update` đều phải giả lập (mock) hoặc thay bằng fake bridge trong test.
   - **Hệ quả quan trọng:** Hành vi ExoPlayer thực tế, Android `MediaSession` / Lock Screen / Bluetooth AVRCP, DSP phần cứng (`AndroidEqualizer`, `AndroidLoudnessEnhancer`), `StatFs`/`PackageManager.getPackageArchiveInfo`, và thời gian dựng frame GPU (`BackdropFilter` `saveLayer`) đều thuộc trạng thái **`NOT TESTED` trên phần cứng Android**.

---

## 3. Detailed Audit Results

Quy ước trạng thái trong bảng:
- **`PASS`**: Đạt yêu cầu qua kiểm tra mã nguồn và/hoặc kiểm thử tự động.
- **`WARNING`**: Hoạt động cơ bản nhưng có nợ kỹ thuật, rủi ro biên hoặc thiếu bảo vệ/kiểm thử.
- **`FAIL`**: Xác nhận có lỗi sai hành vi, hỏng tính năng, mất dữ liệu hoặc lỗ hổng bảo mật.
- **`NOT TESTED`**: Không thể kiểm chứng trong kiểm toán tĩnh / unit test trên Windows, bắt buộc kiểm tra trên thiết bị Android thật.

---

### A. Audio Engine (`AudioPlayerService`, Async/Race, Audio Focus, MediaSession)

| Nội dung | Kết quả | Mức độ | Bằng chứng |
|---|---|---|---|
| **A1.1. Hàng đợi `just_audio_background` & Nút Next/Prev** | `FAIL` | `CRITICAL` | `lib/core/services/audio/audio_player_service.dart:797-803` (`_loadIndex`) chỉ gọi `_player.setAudioSource(AudioSource.uri(..., tag: mediaItem))` đơn lẻ (`sequence.length == 1`) và không đồng bộ `loopMode`/`shuffleMode` sang `_player`. Trong `just_audio_background:0.0.1-beta.17`, `hasNext`/`hasPrevious` luôn `false` → mất nút Next/Prev trên Notification, Lock Screen và Bluetooth AVRCP. |
| **A1.2. `setQueue()` / `playQueue()` tôn trọng `ShuffleMode.on`** | `FAIL` | `HIGH` | `lib/core/services/audio/audio_player_service.dart:370-383` (`setQueue`, dòng 377–378) luôn gán `_shuffledOrder.addAll(_queue)` theo thứ tự tuyến tính ngay cả khi `currentState.shuffleMode == ShuffleMode.on`. Đã chứng minh bằng `BUG-PROOF:` test tại `test/comprehensive_audit_test.dart:481-508`. |
| **A1.3. Crossfade & `AudioCrossfadeConfig`** | `WARNING` | `MEDIUM` | `audio_player_service.dart:27-90, 734-737, 856, 911-983`: Là fade-out tuần tự rồi fade-in (không overlap 2 bài). `fadeInForTrackSwitch` chạy `unawaited` đè `setVolume` nếu người dùng pause/chỉnh âm lượng giữa chừng; trả về sớm sau `fadeOutForTrackSwitch` có thể để volume bị mute. |
| **A1.4. Index trùng ID trong queue & `prefetchStream` theo shuffle** | `WARNING` | `MEDIUM` | `audio_player_service.dart:385-389, 526, 537, 561, 572, 640, 650, 693, 859-865`: `next`/`previous`/`addNext`/`removeFromQueueAt`/`reorderQueue` tìm vị trí bằng `song.id` (sai nếu 1 bài xuất hiện 2 lần trong queue). `prefetchStream` luôn prefetch `_queue[index + 1]` thay vì bài kế trong `_shuffledOrder`. |
| **A2.1. Race condition khi `playQueue()` / `playIndex()` / `clearQueue()` chen ngang `_loadIndex`** | `FAIL` | `HIGH` | `audio_player_service.dart:365-368, 391-395, 669-676, 708-723, 752/762/812/824/844`: Nếu `_loadIndex` cũ chậm (ví dụ `ytm://`) bị hủy bởi `gen != _loadGeneration`, `playQueue`/`playIndex` vẫn gọi `await play()` vô điều kiện. `clearQueue()` (708–723) không tăng `_loadGeneration` và không reset `_isLoadingSource` / `_playRequestedWhileLoading`, khiến bài cũ tự hiện lại sau khi xóa queue. Chứng minh tại `test/comprehensive_audit_test.dart:551-574`. |
| **A2.2. Race condition lúc khởi động `_init()`** | `FAIL` | `HIGH` | `audio_player_service.dart:159-162, 250-362, 345-350, 1056-1077`: `_init()` chạy bất đồng bộ không `await` từ constructor; nếu UI/provider gọi `playQueue`/`setQueue`/`toggleShuffle`/`setRepeatMode` trước khi đọc xong `SharedPreferences` và `_restoreQueueState`, các dòng 345–350 và 1065–1075 ghi đè ngược lại queue, bài hát và chế độ phát. |
| **A2.3. Thiếu `onError` trên streams của `just_audio`** | `FAIL` | `HIGH` | `audio_player_service.dart:253-284`: `positionStream`, `durationStream`, `playerStateStream` không có callback `onError`, và không lắng nghe `playbackEventStream`. Lỗi ExoPlayer giữa chừng (hết hạn URL `ytm://`, rớt mạng, file lỗi) không cập nhật vào `lastError` và không kích hoạt làm mới URL. |
| **A2.4. `play()` không phục hồi khi player ở trạng thái `idle`** | `FAIL` | `HIGH` | `audio_player_service.dart:397-407, 876-890, 1074`: Khi `_restoreQueueState` (`silentError: true`) hoặc `_loadIndex` lỗi, `currentSong` vẫn giữ giá trị nhưng nguồn phát chưa nạp (`ProcessingState.idle`). Bấm `play()` gọi thẳng `_player.play()` mà không gọi lại `_loadIndex(currentIndex)`. |
| **A2.5. `pause()` / `stop()` không hủy `_playRequestedWhileLoading`** | `FAIL` | `MEDIUM` | `audio_player_service.dart:397-419, 868-875`: Bấm Play khi đang tải sẽ bật `_playRequestedWhileLoading = true`; nếu bấm Pause/Stop trước khi tải xong, cờ không bị xóa nên nhạc vẫn tự phát khi tải xong (hoặc `stop()` ném `Loading interrupted`). Chứng minh tại `test/comprehensive_audit_test.dart:511-548`. |
| **A2.6. Gọi `_stateController.add` trực tiếp bỏ qua `_isDisposed`** | `FAIL` | `LOW` | `audio_player_service.dart:225, 350, 437, 504, 600, 602, 608, 662, 699, 712, 846, 881, 1081` gọi thẳng `_stateController.add(...)` thay vì `_emitState` (177–180), dễ gây `Bad state` nếu trùng lúc `dispose()`. |
| **A3. Audio Focus (`AudioSession`)** | `FAIL` | `MEDIUM` | `audio_player_service.dart:311-316`: `interruptionEventStream` pause kể cả khi gặp `AudioInterruptionType.duck` (thay vì giảm âm lượng tạm thời) và bỏ qua `!event.begin` (không tự phát lại sau khi cuộc gọi/thông báo kết thúc). `becomingNoisyEventStream` có xử lý pause nhưng mới ở mức kiểm tra tĩnh. |
| **A4.1. Cấu hình Manifest & Service chạy nền** | `PASS` | `INFO` | `AndroidManifest.xml:5,7-9,50-65` khai báo đúng `WAKE_LOCK`, `FOREGROUND_SERVICE`, `FOREGROUND_SERVICE_MEDIA_PLAYBACK`, `AudioService` (`foregroundServiceType="mediaPlayback"`), `MediaButtonReceiver`; `MainActivity.kt:28` kế thừa `AudioServiceActivity`; `main.dart:14-18` khởi tạo `JustAudioBackground` trước `runApp`. |
| **A4.2. Quyền `POST_NOTIFICATIONS` Android 13+ & `MediaItem.duration`** | `WARNING` | `MEDIUM` | `AndroidManifest.xml:9` có khai báo và `settings_provider.dart:228` có kiểm tra trạng thái, nhưng **`Permission.notification.request()` chưa từng được gọi** trong toàn bộ `lib/`. `MediaItem` (`audio_player_service.dart:788-794`) bỏ trống `duration`, tiềm ẩn lỗi `!` trong `just_audio_background` khi tua nhanh trước khi ExoPlayer resolve xong. |
| **A4.3. Hành vi MediaSession / Bluetooth / Kill App thực tế** | `NOT TESTED` | `INFO` | Cần kiểm thử trực tiếp trên máy Android thật (xem Mục 5). |

**Giải thích chi tiết Phân hệ A:** Nguyên nhân gốc của chuỗi lỗi Audio Engine nằm ở việc `AudioPlayerService` tự quản lý danh sách phát (`_queue`, `_shuffledOrder`) hoàn toàn trong Dart và chỉ nạp 1 `AudioSource.uri` duy nhất vào `just_audio` mỗi lần chuyển bài. Thiết kế này vừa làm `just_audio_background` nghĩ hàng đợi chỉ có 1 bài (mất nút Next/Prev trên Notification/Lock Screen/Bluetooth), vừa tạo ra một khoảng thời gian bất đồng bộ lớn trong `_loadIndex` (đặc biệt với `ytm://` phải resolve mạng), dẫn đến hàng loạt race condition với `_init()`, `playQueue()`, `clearQueue()`, `pause()`, và `stop()`.

---

### B. Equalizer & Audio Effects

| Nội dung | Kết quả | Mức độ | Bằng chứng |
|---|---|---|---|
| **B1. Equalizer 5-band (`AndroidEqualizer` & `EqualizerService`)** | `WARNING` | `MEDIUM` | `equalizer_screen.dart:266-359`, `equalizer_service.dart:4-106`, `audio_player_service.dart:231-240, 440-466`: `AndroidEqualizer` hoạt động thật qua `AudioPipeline`, nhưng UI hardcode 5 band và dải `-10..+10 dB` mà không đọc `AndroidEqualizerParameters`; `EqualizerNotifier.setBandGain` (`advanced_features_provider.dart:42-53`) không clamp `[-10, 10]` (chứng minh tại `test/comprehensive_audit_test.dart:675-680`); `isHardwareSupported` (`equalizer_service.dart:11`) không bao giờ được cập nhật khi lỗi; kéo slider ghi `SharedPreferences` + gọi platform channel không debounce; restore backup (`settings_screen.dart:1410`) chỉ `invalidate` mà không gọi `applyEqualizerState`. |
| **B2. Virtualizer / 3D Audio & Player "REVERB"** | `FAIL` | `CRITICAL` | `equalizer_screen.dart:399-410`, `player_effects_tab.dart:162, 225-227, 267-289`, `advanced_features_provider.dart:61-65`, `equalizer_service.dart:10, 18, 64, 76`, `audio_player_service.dart:440-466`: **Phán quyết rõ ràng: HOÀN TOÀN GIẢ (Placebo — UI + `SharedPreferences` only, 0% DSP)**. Trong toàn bộ `lib/` và `android/` không hề có `AndroidVirtualizer`, `PresetReverb` hay bất kỳ `MethodChannel` DSP native nào. Cả thanh trượt `Virtualizer / 3D Audio` lẫn thanh `REVERB` và các preset `Slowed + Reverb` / `Deep Slowed` chỉ ghi biến `virtualizer` vào `SharedPreferences`, còn `applyEqualizerState()` không đọc trường này. Đã chứng minh bằng `BUG-PROOF:` test tại `test/comprehensive_audit_test.dart:646-737`. |
| **B2.1. Đồng bộ Speed/Pitch trong `PlayerEffectsTab`** | `FAIL` | `MEDIUM` | `player_effects_tab.dart:244, 260` gọi thẳng `audioPlayerServiceProvider` mà không cập nhật `advancedPlaybackSettingsProvider`, gây lệch trạng thái hiển thị với Settings. Đã chứng minh bằng `BUG-PROOF:` test tại `test/comprehensive_audit_test.dart:740-790`. |
| **B3.1. Bass Boost qua `AndroidLoudnessEnhancer`** | `FAIL` | `HIGH` | `equalizer_screen.dart:386-397`, `audio_player_service.dart:456-465`: "Bass Boost" thực chất lấy `bassBoost * 10.0` dB cộng vào `AndroidLoudnessEnhancer`, khuếch đại **toàn bộ dải tần** chứ không tăng cường riêng dải trầm (`android.media.audiofx.BassBoost`). Chứng minh qua pipeline channel tại `test/comprehensive_audit_test.dart:693-735`. |
| **B3.2. Volume Normalization (ReplayGain)** | `FAIL` | `MEDIUM` | `settings_screen.dart:366-372`, `advanced_features_provider.dart:186-246`, `audio_player_service.dart:189, 459-463`: Không đọc tag ReplayGain; chỉ cộng tĩnh **`+3.0 dB`** vào `AndroidLoudnessEnhancer` và reset về `false` mỗi lần mở lại app. |
| **B4. Kiểm chứng DSP thực tế trên OEM Android** | `NOT TESTED` | `INFO` | Cần kiểm tra trên phần cứng Android thực (Samsung/Pixel/Xiaomi) về số band EQ, clipping khi boost lớn, và re-bind `androidAudioSessionIdStream` khi chuyển Local ↔ `ytm://`. |

**Giải thích chi tiết Phân hệ B:** Tính năng **Virtualizer / 3D Audio** (trong `EqualizerScreen`) và **REVERB** (trong `PlayerEffectsTab`) được gắn nhãn công khai cho người dùng nhưng hoàn toàn không có lớp xử lý âm thanh (`AndroidVirtualizer` hoặc `PresetReverb`) phía dưới. Thêm vào đó, **Bass Boost** và **Volume Normalization** đều đang dùng chung `AndroidLoudnessEnhancer` (khuếch đại âm lượng tuyến tính toàn phổ), dễ gây méo tiếng (clipping) khi bật cùng lúc nhiều hiệu ứng.

---

### C. Playback Settings (Truy vết toàn chuỗi UI → Provider → Repository → Audio Engine)

| Cài đặt | Chuỗi truy vết `UI → Provider → Repository → Audio Engine` | Kết quả | Mức độ | Bằng chứng |
|---|---|---|---|---|
| **`resumePlayback`** | `settings_screen.dart:321-327` → `settings_provider.dart:164-167` (`toggleResumePlayback`) → `settings_repository.dart:293, 304` (`settings_resume_playback`) → **ĐỨT MẠCH** (không đọc ở bất kỳ đâu) | `FAIL` | `HIGH` | `PlaybackSettingsNotifier.updateSettings` (`settings_provider.dart:156-160`) bỏ qua `resumePlayback`; `_restoreQueueState` không khôi phục vị trí phát dở. Chứng minh tại `test/comprehensive_audit_test.dart:825-877`. |
| **`autoPlay`** | `settings_screen.dart:328-334` → `settings_provider.dart:169-172` (`toggleAutoPlay`) → `settings_repository.dart:294, 305` (`settings_auto_play`) → **ĐỨT MẠCH** (không đọc trước `playQueue`) | `FAIL` | `HIGH` | Bật hoặc tắt `autoPlay` không ảnh hưởng gì tới `AudioPlayerService.playQueue()` hay các màn hình gọi phát nhạc. Chứng minh tại `test/comprehensive_audit_test.dart:861-865`. |
| **`enableNotification`** | `settings_screen.dart:420-427` → `settings_provider.dart:189-192` (`toggleEnableNotification`) → `settings_repository.dart:298, 309` (`settings_enable_notification`) → **ĐỨT MẠCH** (`main.dart:14-18` luôn init `JustAudioBackground`) | `FAIL` | `HIGH` | Khởi tạo service thông báo luôn chạy vô điều kiện trong `main.dart:14-18` bất kể người dùng tắt công tắc trong Settings. Chứng minh tại `test/comprehensive_audit_test.dart:825-877`. |
| **`rememberQueue`** | `settings_screen.dart:335-341` → `settings_provider.dart:157` → `settings_repository.dart:295, 306` → `audio_player_service.dart:331, 358-360, 492-503, 1041-1077` | `PASS` *(có WARNING)* | `MEDIUM` | Được thực thi thật và xóa `player_saved_queue` khi tắt; tuy nhiên chịu ảnh hưởng của race `_init()` và trạng thái `idle` không retry nếu bài `ytm://` hoặc file bị xóa. |
| **`defaultShuffle`** | `settings_screen.dart:342-348` → `settings_provider.dart:158, 179-182` → `settings_repository.dart:296, 307` → `audio_player_service.dart:337, 347, 504-509` | `FAIL` | `HIGH` | Lưu, khôi phục và bật `ShuffleMode.on` đúng, **nhưng bị vô hiệu hóa khi nạp queue mới** vì `setQueue()` (`377-378`) ghi đè `_shuffledOrder` thành thứ tự tuần tự (đã tính trong lỗi A1.2). |
| **`defaultRepeat`** | `settings_screen.dart:349-355, 1018-1065` → `settings_provider.dart:159` → `settings_repository.dart:297, 308` → `audio_player_service.dart:338-343, 348, 510-517` | `PASS` | `INFO` | Lưu, khôi phục và áp dụng đúng vào `AudioPlayerService` (lưu ý nhỏ: đổi mặc định trong Settings làm đổi ngay mode của phiên đang phát). |
| **`gaplessPlayback`** *(tham chiếu thêm)* | `settings_screen.dart:357-364` → `advanced_features_provider.dart:232-234` → **ĐỨT MẠCH** (biến RAM, không lưu, không nối engine) | `FAIL` | `MEDIUM` | `AudioPlayerService._loadIndex` nạp đơn lẻ từng bài nên không thể phát gapless (được xếp cùng nhóm P1 #1 trong Roadmap). |

---

### D. Music Library (Scanner, Repositories & Native MediaStore)

| Nội dung | Kết quả | Mức độ | Bằng chứng |
|---|---|---|---|
| **D1.1. Quét lại (Rescan) xóa sạch thống kê & tag người dùng** | `FAIL` | `CRITICAL` | `lib/repositories/song_repository.dart:31-69` (dòng 65 `InsertMode.insertOrReplace`) + `lib/core/services/music/music_library_service.dart:148-172, 241-265`: Mọi lần quét lại đều tạo object `Song` mới với `playCount: 0`, `isFavorite: false`, `lastPlayed: null`, `dateAdded: DateTime.now()`, `artworkPath: null` và chạy `INSERT OR REPLACE`, ghi đè mất toàn bộ lịch sử yêu thích, số lần nghe, và tag đã chỉnh qua `updateSongMetadata()`. Chứng minh tại `test/comprehensive_audit_test.dart:1016-1064`. |
| **D1.2. Đọc I/O đồng bộ (`existsSync`/`lengthSync`) trên UI isolate** | `FAIL` | `HIGH` | `music_library_service.dart:127, 143, 212, 237`: Dù Kotlin chạy query trên `mediaScanExecutor` (`MainActivity.kt:37, 356`), phía Dart lại thực hiện 1–2 lời gọi `stat()` đồng bộ cho mỗi bài hát trên UI isolate, gây khựng giao diện với thư viện 5,000+ bài. |
| **D1.3. Xung đột đồng thời khi quét nhạc (Concurrency)** | `WARNING` | `MEDIUM` | `music_library_service.dart`, `settings_screen.dart:1214-1240`, `library_screen.dart:130`: Không có mutex khóa quá trình quét; `LibraryScreen._showAddActionSheet()` cho phép bấm quét tiếp khi đang `_isScanning`; quét song song khi đang nghe nhạc gây race ghi đè `playCount`. |
| **D1.4. Tải toàn bộ bảng `music_songs` vào RAM để gom nhóm** | `WARNING` | `MEDIUM` | `album_repository.dart:40`, `artist_repository.dart:41`, `smart_playlist_repository.dart:36`: Kéo toàn bộ danh sách bài hát lên Dart RAM thay vì gom nhóm bằng SQL `GROUP BY`. |
| **D2.1. Native MediaStore trả về `[]` bỏ qua `on_audio_query_pluse` fallback** | `FAIL` | `HIGH` | `music_library_service.dart:85-106`, `MainActivity.kt:447`: `invokeListMethod('scanDeviceAudio')` trả về list rỗng `[]` (khác `null`) nếu cursor rỗng hoặc mọi dòng bị lọc ở `_mapNativeMediaStoreTracks`. Nhánh `if (rawTracks != null)` trả về ngay ở dòng 92, không bao giờ rơi xuống `_audioQuery.querySongs()` (106). Các `PlatformException` khác `PERMISSION_DENIED` (như `SCAN_ERROR`) bị `rethrow` thay vì fallback. Chứng minh hợp đồng kênh tại `test/comprehensive_audit_test.dart:913-1013`. |
| **D2.2. Quyền `READ_MEDIA_AUDIO` (Android 12–15+) & `importSelectedFiles`** | `WARNING` | `MEDIUM` | `AndroidManifest.xml:4,6` & `MainActivity.kt:333-345` phân nhánh API 33+ (`READ_MEDIA_AUDIO`) và `<=32` (`READ_EXTERNAL_STORAGE`) chuẩn. Tuy nhiên `music_library_service.dart:46-59` xin đồng thời `[Permission.audio, Permission.storage]` mọi phiên bản và bỏ qua `isPermanentlyDenied`; `LibraryScreen` thiếu nút mở Cài đặt hệ thống. `importSelectedFiles()` (282-291) báo lỗi nếu `FilePicker` trả URI không phải đường dẫn file vật lý. |
| **D2.3. Rò rỉ URI `content://` và `ytm://` sang thư mục nhạc & `.lrc` probe** | `FAIL` | `MEDIUM` | `settings_repository.dart:358` chạy `File(filePath).parent.path` lên cả `ytm://`, `content://`, `http(s)://` tạo thư mục ảo sai; `lyrics_repository.dart:51-57` thiếu `content://` trong `isRemote` nên dò file `.lrc` cục bộ sai; `song_details_screen.dart:62-66, 275-276` gán nhầm `content://` là `"Online stream"`. |
| **D2.4. `AlbumRepository` / `ArtistRepository` lệch khóa & SQL `LIKE` wildcard** | `FAIL` | `MEDIUM` | `album_repository.dart:44, 78-81, 118` và `artist_repository.dart:45, 73-75, 107`: danh sách gom nhóm trim/đổi chuỗi rỗng thành `'Unknown Album'`/`'Unknown Artist'`, nhưng truy vấn chi tiết lại dùng `.equals(albumName)` chính xác. `searchSongs`/`searchAlbums`/`searchArtists` không escape `%` và `_` trong `LIKE`, và áp dụng `limit(limit * 5)` trước khi gom nhóm. |
| **D3.1. Vị trí gọi `removeMissingSongs()` & Thiếu kiểm tra quyền (nguy cơ xóa trắng DB)** | `FAIL` | `HIGH` | Chỉ gọi thủ công từ `settings_screen.dart:670, 1301-1338` → `settings_repository.dart:373-406` → `song_repository.dart:169-198` (`MusicLibraryService.removeMissingSongs` ở 349 không ai gọi). **Không kiểm tra quyền `Permission.audio`/`storage` trước `!File(filePath).existsSync()`** (L183/L391): nếu bị thu hồi quyền hoặc thẻ SD chưa mount, toàn bộ nhạc local sẽ bị xóa sạch. |
| **D3.2. Bảo toàn `ytm://`, `content://`, `http(s)://` & `deduplicateSongs()`** | `PASS` / `WARNING` | `MEDIUM` | `removeMissingSongs` bảo toàn đúng các prefix `ytm://`, `http://`, `https://`, `content://` (đã test tại `test/comprehensive_audit_test.dart:1067-1093`), dù file `content://` bị xóa không tự dọn được. `deduplicateSongs()` (`song_repository.dart:200-232`) không phát hiện trùng giữa `content://` và đường dẫn vật lý, không cộng dồn `playCount`, và để lại dữ liệu mồ côi khi xóa bản trùng. |

---

### E. YouTube Music Integration (Auth, Stream/Cache, Playback/UI)

| Nội dung | Kết quả | Mức độ | Bằng chứng |
|---|---|---|---|
| **E1.1. Lưu trữ Cookie / `SAPISID` dạng Plaintext trong `SharedPreferences`** | `FAIL` | `HIGH` | `youtube_auth_service.dart:7-73, 115, 194-212`: Lưu toàn bộ chuỗi Cookie Google (`SAPISID`, `SID`, `__Secure-*PSID`, `__Secure-*PAPISID`), `visitorData`, `dataSyncId` không mã hóa dưới key `ytm_account_session_v1`. Kết hợp với `android:allowBackup` không tắt (`AndroidManifest.xml:12-16`) và khóa `debug` (`build.gradle.kts:32`), dữ liệu backup/root có thể đọc trọn phiên đăng nhập. Chứng minh tại `test/comprehensive_audit_test.dart:1172-1202`. |
| **E1.2. Cờ `isAuthExpired` (HTTP `401`/`403`) bị nuốt hoàn toàn** | `FAIL` | `HIGH` | `youtube_innertube_service.dart:99-105` gắn `isAuthExpired: true` khi gặp `401`/`403`, nhưng **không có caller nào trong `lib/` bắt `YouTubeInnerTubeException`**. `YtmAccountNotifier._enrichAccountProfile` (`online_music_provider.dart:109-126`), `YouTubeBackend.getHomeFeed` (`youtube_backend.dart:216`), `ytmNewReleasesProvider` (202), `ytmMusicVideosProvider` (224) đều dùng `catch (_) {}`; `HomeScreen` / `LibraryScreen` đọc `.asData?.value ?? []` làm UI vẫn báo "Đã đăng nhập" với phiên đã chết. Chứng minh tại `test/comprehensive_audit_test.dart:1105-1169`. |
| **E1.3. `signOut()` xóa dữ liệu chưa triệt để** | `FAIL` | `MEDIUM` | `youtube_auth_service.dart:262-265`, `MainActivity.kt:64-70`, `YouTubeLoginActivity.kt:131-133`: Có xóa `ytm_account_session_v1` và `CookieManager.removeAllCookies`, nhưng không xóa `WebStorage.getInstance().deleteAllData()`, HTTP cache của WebView, `YouTubeMusicService._visitorData` (`73-74`), `YouTubeBackend._streamCache` (49), `YouTubeStreamProxy._streams` (20), hoặc `player_saved_queue` (`audio_player_service.dart:1041-1054`). |
| **E1.4. `loadSession()` không xóa JSON hỏng & WebView host allowlist** | `FAIL` | `LOW` | `youtube_auth_service.dart:202-205` trả `null` khi JSON lỗi hoặc thiếu `SAPISID` mà không xóa key hỏng (chứng minh tại `test/comprehensive_audit_test.dart:1191-1200`). `YouTubeLoginActivity.kt:152-159, 188` không giới hạn host allowlist (`accounts.google.com`/`youtube.com`) và `hasSapisid` thiếu check `__Secure-1PAPISID=`. |
| **E1.5. Rò rỉ bí mật trong Log** | `PASS` *(auth)* / `WARNING` *(CDN)* | `LOW` | Không có log nào chứa cookie/`SAPISID`/`visitorData`/`dataSyncId`. Tuy nhiên `YouTubeStreamProxy._fetchUpstreamRange` (285) và `AudioPlayerService._loadIndex` (877) in raw `$e` qua `debugPrint` (không tự tắt ở release), có thể làm lộ URL CDN `googlevideo.com` đã ký (`ip=`/`sig=`). |
| **E2.1. Đảo ngược TTL Dual-Cache (15m vs 20m) & `forceRefresh: true` vô hiệu** | `FAIL` | `HIGH` | `youtube_backend.dart:37, 49, 125-156, 183-189` dùng cache **15 phút**; `youtube_music_service.dart:76, 147, 190-198` dùng cache **20 phút** và **`resolveAudioStream` không có tham số `forceRefresh`**. Khi `AudioPlayerService._loadIndex` (806-811) retry do lỗi 403/phát nhạc với `forceRefresh: true`, `YouTubeBackend` chỉ xóa cache 15 phút của mình rồi nhận lại đúng URL cũ từ cache 20 phút của `YouTubeMusicService` (kéo dài link hết hạn tới ~35 phút). Chứng minh tại `test/comprehensive_audit_test.dart:1205-1260`. |
| **E2.2. `YouTubeStreamProxy`: Cắt cụt sau header, treo chunk vô hạn & `probe.drain()`** | `FAIL` | `MEDIUM` | `youtube_stream_proxy.dart:147-156, 174-203, 234, 243-261`: Nếu upstream trả `403`/`404`/`410` hoặc rớt mạng **sau khi `headersSent == true`** (đã gửi `Content-Length`), proxy đóng socket âm thầm làm cụt file; vòng lặp đọc chunk thiếu `timeout` trên `completer.future` nên treo vĩnh viễn nếu upstream đứng hình; `_resolveTotalLength` gọi `probe.drain()` có thể tải toàn bộ file nếu server phớt lờ `Range: bytes=0-0` và trả `200 OK`. |
| **E2.3. `downloadTrackToLocal` thiếu timeout, file `.part` & xác minh dung lượng** | `FAIL` | `MEDIUM` | `youtube_music_service.dart:505-560`: Không đặt timeout cho request/stream, ghi trực tiếp vào `$videoId.$ext` thay vì `.part`, và không kiểm tra `actualSize == contentLength` (528-536). Rớt mạng giữa chừng tạo file lỗi vĩnh viễn trong thư mục tải về. |
| **E2.4. Race singleflight khi `forceRefresh: true` & Cache key dùng chung** | `WARNING` | `MEDIUM` | `youtube_backend.dart:132-145` bỏ qua `_inflightStreamResolves` khi `forceRefresh: true`, để request cũ ghi đè cache mới bằng dữ liệu cũ (`158`). Cache key `user_liked_songs`/`user_playlists` (`289, 310, 333`) không gắn theo ID tài khoản. |
| **E3.1. Giữ nguồn phát cũ khi nạp `ytm://` lỗi & Nuốt lỗi phát ngoài `PlayerScreen`** | `FAIL` | `MEDIUM` | `audio_player_service.dart:365-368, 748, 876-890`: Khi `resolveStream` lỗi, `currentSong` vẫn đổi sang bài `ytm://` mới dù `_player.setAudioSource` chưa chạy; bấm Play sẽ phát nhầm bài cũ dưới tên bài mới. Ngoài `PlayerScreen` (`232-241`), `HomeScreen` và `LibraryScreen` không lắng nghe `lastError` nên bấm phát bài lỗi im lặng hoàn toàn. |
| **E3.2. Dữ liệu mồ côi `ytm_` làm trôi "Continue Listening"** | `FAIL` | `MEDIUM` | `playback_tracker.dart:72-94, 110-120` ghi `ytm_<videoId>` vào `recentlyPlayedHistory` và `playbackPositions` kể cả khi bài không nằm trong `musicSongs`. `playback_position_repository.dart:48-79` áp dụng `.limit(10)` **trước** khi join `musicSongs`, khiến các bài stream `ytm://` đẩy mất bài local khỏi danh sách nghe tiếp. |
| **E3.3. Lỗi đồng bộ tab Search YTM & Prefix `VL` cho Album `browseId`** | `FAIL` | `LOW` | `search_screen.dart:46-49, 99-107` & `online_music_provider.dart:179-185`: Chuyển sang tab YTM truyền giá trị debounced (mất ký tự vừa gõ <300ms), rỗng query lại hiện Home feed. `youtube_innertube_service.dart:164-167, 269-272` gắn nhầm tiền tố `VL` cho cả album ID (`MPREb_...`/`OLAK5uy_...`). |

---

### F. APK In-App Update Security & Flow

#### F1. Xác minh thứ tự thực thi chính xác của 9 bước bảo vệ
Kiểm tra `AppUpdateService` (`lib/core/services/update/app_update_service.dart`), `UpdateManifest` (`update_models.dart`) và `MainActivity.kt` xác nhận **thứ tự thực thi thực tế** khi tải và xác minh APK như sau *(lưu ý bước #4 chạy trước vòng lặp #3, và dọn thư mục `updates/` ở dòng 299 chạy sau bước #2)*:

1. **Bước #1 — Kiểm tra HTTPS & Chặn rút gọn link:** `fetchManifest` (`app_update_service.dart:141`), `UpdateManifest.fromJson` (`update_models.dart:105`), `downloadAndVerifyApk` (`279-284`) gọi `UpdateManifest.isValidUpdateUrl` (`update_models.dart:69-80`) ép `https` và chặn 10 domain rút gọn link; `network_security_config.xml:3` chặn cleartext toàn cục (trừ `127.0.0.1`/`localhost` dòng 4–7).
2. **Bước #2 — Kiểm tra dung lượng trống:** `app_update_service.dart:289-296` → `MainActivity.kt:116-130` (`StatFs.availableBytes`), yêu cầu `>= manifest.fileSize + 20 MB` (`_extraStorageBufferBytes`). *(Sau bước này ở dòng 299 mới dọn `cleanupUpdateFiles()`).*
3. **Bước #4 — Kiểm tra HTTP Status Code (`200 OK`):** `app_update_service.dart:316-321` chạy **ngay sau `client.send(request)` và TRƯỚC vòng lặp hủy chunk #3**.
4. **Bước #3 — Kiểm tra hủy tải (`_cancelRequested`):** `app_update_service.dart:335-340` kiểm tra mỗi chunk (trong `response.stream.timeout(25s)`) và kiểm tra lại sau vòng lặp tại `360-365`.
5. **Bước #5 — Kiểm tra dung lượng file tải về (`>= 90%`):** `app_update_service.dart:374-382` loại bỏ nếu `actualSize <= 0 || (manifest.fileSize > 0 && actualSize < (manifest.fileSize * 0.90).round())`, xóa `.part` trước khi đổi tên sang `.apk` (`384`).
6. **Bước #6 — Xác minh SHA-256 trên Isolate nền:** `app_update_service.dart:389-396` (`computeFileSha256` dùng `Isolate.run` tại `260-270`), xóa `.apk` nếu sai hash.
7. **Bước #7 — Xác minh Package Identity:** `app_update_service.dart:398-408` → `MainActivity.verifyApkInternal` (`MainActivity.kt:296, 308`): bắt buộc `apkPkgName == applicationContext.packageName`.
8. **Bước #8 — Xác minh Signature Compatibility:** `MainActivity.verifyApkInternal` (`MainActivity.kt:298-303, 309`): đối chiếu SHA-256 của chứng chỉ ký giữa app đang cài và file APK tải về.
9. **Bước #9 — Kiểm tra `versionCode` (Chống hạ cấp & Khớp manifest):** `app_update_service.dart:410-418` kiểm tra `pkgVerify.versionCode! > currentVersion.versionCode && pkgVerify.versionCode! == manifest.versionCode` (sau khi `MainActivity.kt:305, 310` kiểm tra `apkVersionCode > 0`).

#### F2. Bảng kết quả kiểm toán phân hệ F

| Nội dung | Kết quả | Mức độ | Bằng chứng |
|---|---|---|---|
| **F1. Bản `release` ký bằng khóa Debug công khai** | `FAIL` | `CRITICAL` | `android/app/build.gradle.kts:28-34`: `buildTypes.release` đặt `signingConfig = signingConfigs.getByName("debug")`. **Phá hủy hoàn toàn Bước #8 (Signature Compatibility)** và cơ chế bảo vệ chữ ký của Android PackageInstaller: bất kỳ ai cũng có thể ký APK giả mạo bằng Android debug keystore mặc định. |
| **F2. `manifest.json` không chữ ký mật mã & cho phép mọi domain HTTPS** | `FAIL` | `HIGH` | `app_update_service.dart:60-61, 80-99`, `update/manifest.json:5`, `update_models.dart:69-80`, `settings_screen.dart:97-102, 1487-1545`: `manifest.json` nằm cùng origin GitHub với `downloadUrl` và **không có chữ ký số** (như Ed25519 verify bằng public key ghim cứng). `isValidUpdateUrl` cho phép mọi domain HTTPS không phải URL shortener, và Settings có hộp thoại ẩn đổi URL manifest. Ngoài ra `MainActivity.kt:248-268, 303` dùng `signingCertificateHistory` thay vì `apkContentsSigners` cho APK lưu trữ và `.any()` thay vì khớp toàn bộ tập signer. |
| **F3. Lỗi Fail-Open khi kiểm tra Hạ cấp (`versionCode`) & Dung lượng trống** | `FAIL` | `MEDIUM` | `app_update_service.dart:290, 410`: Nếu native trả `availableBytes == null` hoặc `pkgVerify.versionCode == null`, cả hai bước **cho phép đi tiếp (fail-open)**. `MainActivity.kt:86, 294` ép kiểu `.toInt()` từ `getLongVersionCode()`. `MethodChannelAndroidUpdateBridge.getAppInfo` (`android_update_bridge.dart:21-43`) fallback tĩnh về `versionCode: 5` (`1.4.0`, lỗi thời so với `1.6.0+10`). Cleanup ở `299` chạy sau bước check dung lượng `290`. Chứng minh fail-open tại `test/comprehensive_audit_test.dart:1419-1460`. |
| **F4. Cho phép đóng hộp thoại Mandatory Update khi gặp lỗi & dọn dẹp khi Cancel** | `FAIL` | `MEDIUM` | `update_dialog.dart:44, 322-327`: `allowDismiss = !state.isMandatory || state.status == UpdateStatus.error` và hiển thị nút `Close` khi `UpdateStatus.error` — người dùng có thể bật chế độ máy bay để né bắt buộc cập nhật (chứng minh tại `test/comprehensive_audit_test.dart:1463-1510`). `downloadAndVerifyApk` (`389-457`) không kiểm tra lại `_cancelRequested` lúc verify và khối `catch` không xóa `finalApkFile` nếu hủy muộn. |
| **F5. Redirect HTTPS chưa kiểm lại URL, ngoại lệ `localhost` & `ClientException`** | `FAIL` | `MEDIUM` | `app_update_service.dart:312, 454`, `network_security_config.xml:3-7`: `client.send(request)` tự động theo HTTP redirect mà không kiểm lại URL đích qua `isValidUpdateUrl`; cấu hình mạng cho phép HTTP cleartext tới `127.0.0.1`/`localhost` (phục vụ stream proxy nhưng cũng mở kẽ hở nếu redirect cục bộ); `http.ClientException` rơi vào lỗi chung thay vì `downloadInterrupted`. |
| **F6. Không giới hạn trần byte tải về & Xử lý lỗi cài đặt ngoài app** | `FAIL` | `LOW` | `app_update_service.dart:334-354`: Vòng lặp tải không giới hạn tổng số byte tối đa khi server bỏ trống `Content-Length` (nguy cơ cạn dung lượng đĩa). `MainActivity.kt:148-175` không kiểm `resolveActivity`; `UpdateNotifier.onAppResumed` (`update_provider.dart:273-279`) luôn gán `updateCancelled` khi quay lại từ trình cài đặt OS ngay cả khi OS báo lỗi parse APK. |
| **F7. Nhánh từ chối `REQUEST_INSTALL_PACKAGES`, kiểm tra hash sai & package sai** | `PASS` | `INFO` | Xử lý tốt chuyển tiếp sang `UpdateStatus.awaitingPermission` + `AppShell.didChangeAppLifecycleState` (`app_router.dart:353-357`), từ chối `<90%`, sai hash, sai packageName, HTTP `403`/`500` và hạ cấp khi `versionCode` không null (kiểm chứng trong `test/app_update_test.dart` và `test/comprehensive_audit_test.dart:1304-1416`). |

---

### G. Animation, UI Performance & Reduce Motion

| Nội dung | Kết quả | Mức độ | Bằng chứng |
|---|---|---|---|
| **G1.1. Trùng `Hero` tag gây crash khi mở Player từ Search/Favorites** | `FAIL` | `HIGH` | `song_list_tile.dart:35`, `mini_player.dart:132`, `search_screen.dart:556`, `favorites_screen.dart:92`, `app_router.dart:200, 208, 433`: Cả `SongListTile` và `MiniPlayer` đều đặt `Hero(tag: 'artwork-${song.id}')`. Khi bài đang phát đồng thời nằm trong danh sách Favorites hoặc kết quả Search (đều nằm trong `AppShell` vốn luôn hiển thị `MiniPlayer`), đẩy `AppRoutes.player` gây lỗi Flutter `multiple heroes that share the same tag`. Chứng minh tại `test/comprehensive_audit_test.dart:1607-1681`. |
| **G1.2. Rò vị trí bài hát cũ khi chuyển bài (`SmoothPlaybackPositionScope`)** | `FAIL` | `MEDIUM` | `audio_player_service.dart:846-853` phát sự kiện đổi `currentSong` **không reset** `position: Duration.zero`. `smooth_playback_position.dart:313-331` đọc `playbackProgressProvider` lúc `currentSongProvider` đổi (321–324), khiến bài mới giật sang vị trí cũ của bài trước trong vài frame đầu. Chứng minh tại `test/comprehensive_audit_test.dart:1555-1604`. |
| **G1.3. `AppMotion` / `SpringMotion` bị bỏ quên & `AnimatedSwitcher` lồng đôi** | `WARNING` | `LOW` | `spring_motion.dart:10-308`, `app_motion.dart:7-142`: `SpringAnimatedScale`, `SpringAnimatedOffset`, `PressableScale` được thiết kế chuẩn bảo toàn vận tốc nhưng **không được dùng ở đâu trong `lib/`** (`MiniPlayer` tự viết `_TactilePressScale`). `AppShell` + `MiniPlayer` (`app_router.dart:419-435`, `mini_player.dart:25-60`) lồng 2 `AnimatedSwitcher`; `PlaylistDetailScreen:909-915` bỏ qua hiệu ứng ẩn `MiniPlayer`; `AnimatedFavoriteButton` (`108-112`) nảy spring 2 lần nếu `onToggle` async >16ms. |
| **G1.4. `LyricsMotionEngine` & `AnimatedArtworkSwitcher` (double fade)** | `WARNING` | `MEDIUM` | `lyrics_motion_engine.dart:103-109` không reset `_lastScrolledIndex` khi đổi `scrollController`; `player_lyrics_tab.dart:45, 111-167` unmount engine mất `_karaokeFocusMode` khi chuyển tab. `AnimatedArtworkSwitcher` (`artwork_image.dart:200-202`) gắn `ValueKey` mới làm ảnh chưa cache bị fade 2 lần (placeholder rồi decoded). |
| **G2.1. Xếp chồng nhiều lớp `BackdropFilter` (`saveLayer` GPU cost)** | `WARNING` / `NOT TESTED` | `HIGH` | `app_router.dart:416-447`, `mini_player.dart:115, 359`, `glass_container.dart:106-118`, `player_screen.dart:344-580, 683, 885`, `player_lyrics_tab.dart:96, 312`, `lyrics_screen.dart:125-156, 864`, `playlist_detail_screen.dart:1750, 1796`: `AppShell` xếp chồng 2 `GlassContainer` (`sigma: 16`) trên danh sách cuộn; `_MiniPlayerProgressLine` chạy `TweenAnimationBuilder` bên trong `BackdropFilter` không có `RepaintBoundary`; `PlayerScreen` xếp cùng lúc `ImageFiltered(sigma<=66)` + `ShaderMask` + nhiều `BackdropFilter(16..18)`. **Chi phí GPU/FPS trên máy thật: `NOT TESTED` (cần DevTools)**. |
| **G2.2. Chi phí mỗi frame trong `LyricsMotionEngine` & Rebuild ở `PlayerScreen`/`SearchScreen`** | `WARNING` / `NOT TESTED` | `MEDIUM` | Dòng idle không rebuild (cô lập `ValueListenableBuilder` đúng chuẩn), nhưng mọi dòng non-active đang hiển thị bị bọc `ImageFiltered` (`lyrics_motion_engine.dart:505-510`), và dòng active gọi lại `resolveWordsForRange` (`RegExp` ở `lrc_parser.dart:73`) trên mỗi tick 60fps kèm 2 `Shadow` blur tới 24px. `SearchScreen:602` dùng `FileImage` thô không `ResizeImage`; `PlayerScreen:215-253` watch state ở root `build()` và gọi `addPostFrameCallback` mỗi lần rebuild. |
| **G3. Tuân thủ `appearance.reduceMotion` (Accessibility)** | `FAIL` | `HIGH` | Chỉ `AppMotion.shouldReduceMotion`, `GlassContainer` (nhưng vẫn giữ `BackdropFilter`), `PlayerScreen` (vỏ ngoài) và `PlayerLyricsTab` kiểm tra `appearance.reduceMotion`. Các thành phần `LyricsScreen`, `AppRouter`, `AudioVisualizerBars`, `ShimmerSkeleton` bỏ qua `appearance.reduceMotion` (chỉ 2 cái đầu xem `MediaQuery`, 2 cái sau bỏ qua cả OS `disableAnimations`!). `MiniPlayer`, `ArtworkImage`, `AnimatedPlayPauseButton`, `AnimatedFavoriteButton`, `PlaylistDetailScreen`, `RadioScreen`, `EmptyStateView`, `SplashScreen` cũng không đọc `appearance.reduceMotion`. Chứng minh `ShimmerSkeleton` & `AudioVisualizerBars` giữ ticker chạy khi `reduceMotion: true` tại `test/comprehensive_audit_test.dart:1684-1736`. |

---

### H. Database & Repositories (Drift / SQLite)

| Nội dung | Kết quả | Mức độ | Bằng chứng |
|---|---|---|---|
| **H1.1. Bảng `MusicSongs` & 8 Indexes chính** | `WARNING` | `MEDIUM` | `app_database.dart:10-55, 134-141`: PK `{id}`, có 8 index cho cột truy vấn phổ biến, nhưng thiếu ràng buộc `UNIQUE(file_path)` (để lọt trùng qua `content://` vs đường dẫn thật). |
| **H1.2. Thiếu Foreign Key `ON DELETE CASCADE` ở 3 bảng phụ (Dữ liệu mồ côi)** | `FAIL` | `HIGH` | `app_database.dart:72-100, 126`: Dù bật `PRAGMA foreign_keys = ON;`, các bảng `PlaylistEntries`, `RecentlyPlayedHistory`, và `PlaybackPositions` **không khai báo `.references(..., onDelete: KeyAction.cascade)`**. Khi `deleteSong`/`removeMissingSongs`/`deduplicateSongs` xóa ở `music_songs`, dòng mồ côi nằm lại vĩnh viễn và `.lrc` cục bộ cũng không bị xóa (`LyricsRepository.deleteLyricsForSong` ở `132-138` không ai gọi). Hậu quả: `getPlaylistSongCount` (2) lệch `getPlaylistWithSongs` (1), `getHistoryCount` đếm cả bài đã xóa. Chứng minh tại `test/comprehensive_audit_test.dart:1763-1806`. |
| **H1.3. `RecentlyPlayedHistory` thiếu toàn bộ Index & Lỗi `LIMIT` trước Deduplicate** | `FAIL` | `HIGH` | `app_database.dart:83-89, 133-142`: Không có index nào trên `played_at` hay `song_id`, bảng tăng trưởng vô hạn. `HistoryRepository.getRecentlyPlayedSongs` (`history_repository.dart:55-74`) lấy `LIMIT` trên dòng thô **trước** khi khử trùng `songId` và lọc bài mồ côi — phát lặp 1 bài 5 lần làm danh sách gần đây chỉ còn 1 bài. Chứng minh tại `test/comprehensive_audit_test.dart:1809-1842`. |
| **H2. Các thao tác Read-Modify-Write không bọc Transaction** | `FAIL` | `MEDIUM` | `playback_tracker.dart:72-94` (`recordPlayedSong` 2 câu lệnh ở `history_repository.dart:31-42` + SELECT rồi UPDATE `playCount + 1`), `playlist_repository.dart:77-100` (`addSongToPlaylist`: 3 truy vấn rời rạc dễ race TOCTOU), `favorites_repository.dart:21-29` (`toggleFavorite`: SELECT rồi UPDATE mất đồng bộ khi chạm nhanh 2 lần). |
| **H3. `BackupService` mất dữ liệu & đụng độ `position == 0` khi Restore** | `FAIL` | `MEDIUM` | `backup_service.dart:28-85, 100-176`: Không sao lưu `playCount`, `lastPlayed`, `RecentlyPlayedHistory`, `PlaybackPositions`, `Playlists.cover`, `createdAt`, hay file `.lrc`; bỏ qua trường `version` khi restore (`60`); dùng `InsertMode.insertOrIgnore` chèn lại `pos = 0..n` vào playlist đang có sẵn bài, làm nhiều bài cùng mang `position == 0`. Xuất backup tạo file liên tục không dọn. Chứng minh tại `test/comprehensive_audit_test.dart:1845-1887`. |
| **H4. Schema Migration `onUpgrade`, `beforeOpen` & WAL / `busy_timeout`** | `WARNING` | `MEDIUM` | `app_database.dart:117-131`: `schemaVersion => 2`, `onUpgrade` chỉ gọi `_createIndexes()` không phân nhánh `from`/`to`; `beforeOpen` chạy lại 8 lệnh `CREATE INDEX IF NOT EXISTS` mỗi lần mở app. Đã bật tốt `WAL` và `synchronous = NORMAL` (`127-128`), nhưng thiếu `PRAGMA busy_timeout` và `PlaybackTracker` nuốt im mọi lỗi DB (`playback_tracker.dart:91, 117`). |

---

## 4. Confirmed Bugs

Toàn bộ **46 lỗi đã xác nhận** dưới đây đều có bằng chứng trực tiếp từ mã nguồn, trong đó **18 lỗi** đã được tái hiện thành công bằng test `BUG-PROOF:` trong [`test/comprehensive_audit_test.dart`](file:///C:/Users/Windows/.gemini/antigravity/worktrees/638e61d8-cae0-4fed-baf6-76916b37e8c6/swarm-audit-reporter-0a959127/test/comprehensive_audit_test.dart). *(Theo quy tắc kiểm toán, chỉ nêu hướng khắc phục, chưa chỉnh sửa mã nguồn).*

### Mức độ `CRITICAL` (4 lỗi)
1. **[C-01 | Sec A] Nút Next/Prev trên Notification, Lock Screen & Bluetooth AVRCP hoàn toàn tê liệt**
   - **Vị trí:** [`audio_player_service.dart:797-803`](file:///C:/Users/Windows/.gemini/antigravity/worktrees/638e61d8-cae0-4fed-baf6-76916b37e8c6/swarm-audit-reporter-0a959127/lib/core/services/audio/audio_player_service.dart#L797-L803) (`AudioPlayerService._loadIndex`)
   - **Mô tả:** Nạp duy nhất 1 `AudioSource.uri` (`sequence.length == 1`) nên `just_audio_background` luôn đặt `hasNext = false`, `hasPrevious = false`, ẩn nút chuyển bài và không chuyển tiếp lệnh skip phần cứng.
   - **Hướng sửa:** Chuyển sang `ConcatenatingAudioSource` (hoặc đồng bộ queue/index + custom `AudioHandler` hook `skipToNext`/`skipToPrevious` kết hợp lazy resolve cho `ytm://`).
2. **[C-02 | Sec B] Virtualizer / 3D Audio và Player "REVERB" hoàn toàn là hiệu ứng giả (0% DSP)**
   - **Vị trí:** [`equalizer_screen.dart:399-410`](file:///C:/Users/Windows/.gemini/antigravity/worktrees/638e61d8-cae0-4fed-baf6-76916b37e8c6/swarm-audit-reporter-0a959127/lib/screens/equalizer/equalizer_screen.dart#L399-L410), [`player_effects_tab.dart:162, 225-227, 267-289`](file:///C:/Users/Windows/.gemini/antigravity/worktrees/638e61d8-cae0-4fed-baf6-76916b37e8c6/swarm-audit-reporter-0a959127/lib/screens/player/tabs/player_effects_tab.dart#L267-L289), [`audio_player_service.dart:440-466`](file:///C:/Users/Windows/.gemini/antigravity/worktrees/638e61d8-cae0-4fed-baf6-76916b37e8c6/swarm-audit-reporter-0a959127/lib/core/services/audio/audio_player_service.dart#L440-L466) | **Test:** `BUG-PROOF` [`comprehensive_audit_test.dart:646-737`](file:///C:/Users/Windows/.gemini/antigravity/worktrees/638e61d8-cae0-4fed-baf6-76916b37e8c6/swarm-audit-reporter-0a959127/test/comprehensive_audit_test.dart#L646-L737)
   - **Mô tả:** UI lưu giá trị vào `SharedPreferences` (`EqualizerState.virtualizer`) nhưng `applyEqualizerState()` không đọc trường này và không có bất kỳ `AndroidVirtualizer`/`PresetReverb` DSP nào.
   - **Hướng sửa:** Gắn `android.media.audiofx.Virtualizer` & `PresetReverb` native theo `audioSessionId` qua `MethodChannel` trong `MainActivity.kt` (hoặc ẩn tính năng nếu thiết bị không hỗ trợ).
3. **[C-03 | Sec D] Quét lại thư viện nhạc xóa sạch `playCount`, `isFavorite`, `lastPlayed`, `artworkPath` và tag đã chỉnh**
   - **Vị trí:** [`song_repository.dart:31-69`](file:///C:/Users/Windows/.gemini/antigravity/worktrees/638e61d8-cae0-4fed-baf6-76916b37e8c6/swarm-audit-reporter-0a959127/lib/repositories/song_repository.dart#L31-L69) (L65 `InsertMode.insertOrReplace`), [`music_library_service.dart:148-172, 241-265`](file:///C:/Users/Windows/.gemini/antigravity/worktrees/638e61d8-cae0-4fed-baf6-76916b37e8c6/swarm-audit-reporter-0a959127/lib/core/services/music/music_library_service.dart#L148-L172) | **Test:** `BUG-PROOF` [`comprehensive_audit_test.dart:1016-1064`](file:///C:/Users/Windows/.gemini/antigravity/worktrees/638e61d8-cae0-4fed-baf6-76916b37e8c6/swarm-audit-reporter-0a959127/test/comprehensive_audit_test.dart#L1016-L1064)
   - **Mô tả:** `INSERT OR REPLACE` xóa bản ghi cũ và ghi đè bằng object quét mới có toàn bộ thống kê bằng `0`/`false`/`null`.
   - **Hướng sửa:** Dùng `DoUpdate` (`ON CONFLICT(id) DO UPDATE`) chỉ cập nhật thông số file kỹ thuật, giữ nguyên `playCount`, `isFavorite`, `lastPlayed`, `dateAdded`, `artworkPath` (và tôn trọng cờ nếu người dùng đã sửa tag).
4. **[C-04 | Sec F] Bản build `release` ký bằng khóa Debug công khai (vô hiệu hóa kiểm tra chữ ký APK)**
   - **Vị trí:** [`android/app/build.gradle.kts:28-34`](file:///C:/Users/Windows/.gemini/antigravity/worktrees/638e61d8-cae0-4fed-baf6-76916b37e8c6/swarm-audit-reporter-0a959127/android/app/build.gradle.kts#L28-L34)
   - **Mô tả:** `signingConfig = signingConfigs.getByName("debug")` khiến mọi APK cài trên máy người dùng dùng chung debug key công khai; kẻ tấn công có thể ký APK độc hại bằng debug key để vượt qua cả Bước #8 lẫn Android PackageInstaller.
   - **Hướng sửa:** Cấu hình release keystore riêng qua biến môi trường/CI secrets (`key.properties` không commit lên Git).

### Mức độ `HIGH` (20 lỗi)
5. **[H-01 | Sec A] `setQueue()` / `playQueue()` bỏ qua `ShuffleMode.on` (phá vỡ `defaultShuffle`)** — `audio_player_service.dart:370-383` (`BUG-PROOF` tại `comprehensive_audit_test.dart:481-508`). Hướng sửa: gọi `_buildShuffledOrder(keepCurrent: ...)` khi `shuffleMode == ShuffleMode.on`.
6. **[H-02 | Sec A] Race condition `playQueue()` / `playIndex()` / `clearQueue()` với `_loadIndex`** — `audio_player_service.dart:365-368, 391-395, 708-723` (`BUG-PROOF` tại `comprehensive_audit_test.dart:551-574`). Hướng sửa: tăng `_loadGeneration` trong `clearQueue()`, reset `_isLoadingSource`/`_playRequestedWhileLoading`, và kiểm tra generation trước khi gọi `play()`.
7. **[H-03 | Sec A] Race condition lúc khởi động `_init()` ghi đè thao tác sớm của người dùng** — `audio_player_service.dart:159-162, 250-362, 1056-1077`. Hướng sửa: theo dõi cờ mutation từ user và hủy khôi phục `_restoreQueueState` nếu user đã gọi `setQueue`/`playQueue`/đổi mode.
8. **[H-04 | Sec A] Thiếu `onError` handlers trên `just_audio` streams & không subscribe `playbackEventStream`** — `audio_player_service.dart:253-284`. Hướng sửa: gắn `onError` đưa lỗi về `lastError` và tự refresh URL `ytm://` + seek resume nếu stream hết hạn giữa bài.
9. **[H-05 | Sec A] `play()` không retry `_loadIndex` khi player ở trạng thái `idle` sau lỗi / khôi phục nguội** — `audio_player_service.dart:397-407, 876-890, 1074`. Hướng sửa: khi `currentSong != null` và `processingState == ProcessingState.idle`, gọi lại `_loadIndex(currentIndex)` trước `_player.play()`.
10. **[H-06 | Sec B] "Bass Boost" dùng `AndroidLoudnessEnhancer` toàn dải tần (`0..10 dB`)** — `equalizer_screen.dart:386-397`, `audio_player_service.dart:456-465` (`BUG-PROOF` pipeline probe tại `comprehensive_audit_test.dart:693-735`). Hướng sửa: dùng `android.media.audiofx.BassBoost` native qua `MethodChannel`.
11. **[H-07 | Sec C] `resumePlayback` chỉ lưu cài đặt, không khôi phục vị trí phát khi mở app** — `settings_screen.dart:321-327`, `settings_provider.dart:156-167`, `settings_repository.dart:293, 304` (`BUG-PROOF` tại `comprehensive_audit_test.dart:825-877`). Hướng sửa: đọc `resumePlayback` + `PlaybackPositionRepository` trong `_restoreQueueState`.
12. **[H-08 | Sec C] `autoPlay` chỉ lưu cài đặt, không chặn tự phát khi chọn queue** — `settings_screen.dart:328-334`, `settings_provider.dart:156-172`, `settings_repository.dart:294, 305` (`BUG-PROOF` tại `comprehensive_audit_test.dart:861-865`). Hướng sửa: kiểm tra `autoPlay` trong `playQueue()` / callers.
13. **[H-09 | Sec C] `enableNotification` chỉ lưu cài đặt, `JustAudioBackground` luôn init ở `main.dart`** — `settings_screen.dart:420-427`, `settings_provider.dart:156-192`, `main.dart:14-18` (`BUG-PROOF` tại `comprehensive_audit_test.dart:825-877`). Hướng sửa: điều khiển nạp/bỏ `MediaItem` tag hoặc thông báo rõ giới hạn Android Foreground Service.
14. **[H-10 | Sec D] Native MediaStore trả `[]` (hoặc `SCAN_ERROR`) bỏ qua `on_audio_query_pluse` fallback** — `music_library_service.dart:85-106`, `MainActivity.kt:447` (`BUG-PROOF` contract tại `comprehensive_audit_test.dart:913-1013`). Hướng sửa: chỉ bỏ qua fallback khi `songs.isNotEmpty`; bắt mọi `PlatformException` trừ `PERMISSION_DENIED` để rơi xuống fallback an toàn.
15. **[H-11 | Sec D] `File.existsSync()` / `lengthSync()` đồng bộ trên main UI isolate lúc scan** — `music_library_service.dart:127, 143, 212, 237`. Hướng sửa: chuyển kiểm tra/đọc file sang `Isolate.run` hoặc trả đủ metadata từ background `mediaScanExecutor` Kotlin.
16. **[H-12 | Sec D] `removeMissingSongs()` thiếu kiểm tra quyền bộ nhớ — nguy cơ xóa trắng thư viện** — `song_repository.dart:169-198` (L183), `settings_repository.dart:373-406` (L391). Hướng sửa: xác minh quyền `READ_MEDIA_AUDIO`/`READ_EXTERNAL_STORAGE` đã được cấp và kiểm tra ngưỡng an toàn trước khi xóa hàng loạt.
17. **[H-13 | Sec E] Cookie & `SAPISID` YTM lưu plaintext trong `SharedPreferences` (kèm `allowBackup` mặc định `true`)** — `youtube_auth_service.dart:7-73, 115, 194-212`, `AndroidManifest.xml:12-16` (`BUG-PROOF` tại `comprehensive_audit_test.dart:1172-1202`). Hướng sửa: dùng `flutter_secure_storage` (EncryptedSharedPreferences/Keystore) và đặt `android:allowBackup="false"`.
18. **[H-14 | Sec E] Cờ `isAuthExpired` (HTTP `401`/`403`) bị nuốt sạch, UI vẫn báo đã đăng nhập** — `youtube_innertube_service.dart:99-105`, `online_music_provider.dart:109-126, 202, 224`, `youtube_backend.dart:216` (`BUG-PROOF` tại `comprehensive_audit_test.dart:1105-1169`). Hướng sửa: bắt `YouTubeInnerTubeException` có `isAuthExpired == true` để đánh dấu session hết hạn, xóa cache user và hiển thị banner yêu cầu đăng nhập lại.
19. **[H-15 | Sec E] Đảo ngược TTL Dual-Cache (15m vs 20m) & `forceRefresh: true` vô hiệu** — `youtube_backend.dart:37, 49, 125-156, 183-189`, `youtube_music_service.dart:76, 147, 190-198` (`BUG-PROOF` tại `comprehensive_audit_test.dart:1205-1260`). Hướng sửa: bỏ cache trùng ở 1 trong 2 tầng hoặc truyền `forceRefresh` xuyên xuống `YouTubeMusicService.resolveAudioStream` và đồng bộ `invalidateStreamCache`.
20. **[H-16 | Sec F] `manifest.json` không chữ ký mật mã, cho phép mọi host HTTPS & kiểm tra signer lỏng** — `app_update_service.dart:60-61, 80-99`, `update_models.dart:69-80`, `settings_screen.dart:1487-1545`, `MainActivity.kt:248-268, 303`. Hướng sửa: ký Ed25519 lên nội dung manifest và verify bằng public key ghim cứng, pin domain `github.com`/`githubusercontent.com`, dùng `apkContentsSigners` và so khớp bằng tập hợp đầy đủ.
21. **[H-17 | Sec G] Trùng `Hero(tag: 'artwork-${song.id}')` giữa `SongListTile` và `MiniPlayer` gây crash** — `song_list_tile.dart:35`, `mini_player.dart:132`, `search_screen.dart:556`, `favorites_screen.dart:92` (`BUG-PROOF` tại `comprehensive_audit_test.dart:1607-1681`). Hướng sửa: chỉ giữ `Hero` trên `MiniPlayer` hoặc tách tag theo ngữ cảnh (`mini-artwork-...` vs `tile-artwork-...`).
22. **[H-18 | Sec G] Tuân thủ `appearance.reduceMotion` không đồng bộ (`LyricsScreen`, `AppRouter`, `AudioVisualizerBars`, `ShimmerSkeleton`)** — `lyrics_screen.dart:53-55`, `app_router.dart:43, 83, 130, 374, 526`, `audio_visualizer_bars.dart:22-91`, `loading_skeletons.dart:15-61` (`BUG-PROOF` tại `comprehensive_audit_test.dart:1684-1736`). Hướng sửa: truyền và kiểm tra `AppMotion.shouldReduceMotion(context, appearance)` thống nhất ở router và toàn bộ widget có ticker/blur.
23. **[H-19 | Sec H] Thiếu `ON DELETE CASCADE` trên 3 bảng phụ gây dữ liệu mồ côi & sai số đếm** — `app_database.dart:72-100, 126`, `playlist_repository.dart:62-65, 168-175`, `lyrics_repository.dart:132-138` (`BUG-PROOF` tại `comprehensive_audit_test.dart:1763-1806`). Hướng sửa: migration `v2 -> v3` bổ sung FK `ON DELETE CASCADE`, sửa `getPlaylistSongCount` dùng `INNER JOIN music_songs` và gọi `deleteLyricsForSong` khi xóa bài.
24. **[H-20 | Sec H] `RecentlyPlayedHistory` không có index & `getRecentlyPlayedSongs` chạy `LIMIT` trước deduplicate** — `app_database.dart:83-89`, `history_repository.dart:55-74` (`BUG-PROOF` tại `comprehensive_audit_test.dart:1809-1842`). Hướng sửa: thêm index `(played_at DESC)` và `(song_id)`, dùng `GROUP BY song_id` hoặc `getUniqueRecentlyPlayedSongs` có join `music_songs` trước `LIMIT`.

### Mức độ `MEDIUM` (17 lỗi)
25. **[M-01 | Sec A] `pause()` / `stop()` không hủy `_playRequestedWhileLoading`** — `audio_player_service.dart:397-419, 868-875` (`BUG-PROOF` tại `comprehensive_audit_test.dart:511-548`).
26. **[M-02 | Sec A] Audio Focus thiếu Ducking & không tự resume sau gián đoạn ngắn** — `audio_player_service.dart:311-316`.
27. **[M-03 | Sec B] "Volume Normalization (ReplayGain)" chỉ cộng tĩnh `+3.0 dB` và mất sau khi tắt app** — `settings_screen.dart:366-372`, `advanced_features_provider.dart:186-246`, `audio_player_service.dart:189, 459-463`.
28. **[M-04 | Sec B] `EqualizerNotifier.setBandGain` không clamp `[-10, 10]` & `PlayerEffectsTab` lệch sync với `advancedPlaybackSettingsProvider`** — `advanced_features_provider.dart:42-53`, `player_effects_tab.dart:244, 260` (`BUG-PROOF` tại `comprehensive_audit_test.dart:675-680, 740-790`).
29. **[M-05 | Sec D] `content://` và `ytm://` lọt thành Music Folders ảo, dò `.lrc` sai & nhãn `"Online stream"` sai** — `settings_repository.dart:358`, `lyrics_repository.dart:51-57`, `song_details_screen.dart:62-66, 275-276`.
30. **[M-06 | Sec D] `AlbumRepository` / `ArtistRepository` lệch khóa trim/rỗng & SQL `LIKE` không escape `%`/`_`** — `album_repository.dart:44, 78-81, 118`, `artist_repository.dart:45, 73-75, 107`, `song_repository.dart:120`.
31. **[M-07 | Sec E] `signOut()` không xóa `WebStorage`, HTTP cache, `_visitorData`, `_streamCache`, `_streams`, `player_saved_queue`** — `youtube_auth_service.dart:262-265`, `MainActivity.kt:64-70`, `YouTubeLoginActivity.kt:131-133`.
32. **[M-08 | Sec E] `YouTubeStreamProxy` cắt cụt stream sau header `Content-Length`, thiếu read timeout chunk & `probe.drain()` tải toàn bộ file nếu 200 OK** — `youtube_stream_proxy.dart:147-156, 174-203, 234, 243-261`.
33. **[M-09 | Sec E] `downloadTrackToLocal` thiếu timeout, ghi thẳng file đích không qua `.part`, và không kiểm tra `actualSize == contentLength`** — `youtube_music_service.dart:505-560`.
34. **[M-10 | Sec E] Giữ source phát bài cũ khi nạp `ytm://` lỗi & ẩn lỗi phát nhạc ngoài `PlayerScreen`** — `audio_player_service.dart:365-368, 748, 876-890`, `player_screen.dart:232-241`.
35. **[M-11 | Sec E] Dòng `ytm_` mồ côi chiếm chỗ trong "Continue Listening"** — `playback_position_repository.dart:48-79` (`.limit(10)` trước join), `playback_tracker.dart:72-94, 110-120`.
36. **[M-12 | Sec F] Fail-Open khi `availableBytes == null` hoặc `pkgVerify.versionCode == null`; cleanup chạy sau check dung lượng; `getAppInfo` fallback `versionCode: 5`** — `app_update_service.dart:290, 299, 410`, `android_update_bridge.dart:21-43`, `MainActivity.kt:86, 294` (`BUG-PROOF` tại `comprehensive_audit_test.dart:1419-1460`).
37. **[M-13 | Sec F] Hộp thoại Mandatory Update cho phép bấm `Close` khi gặp lỗi mạng & `cancel` không xóa `finalApkFile`** — `update_dialog.dart:44, 322-327`, `app_update_service.dart:389-457` (`BUG-PROOF` tại `comprehensive_audit_test.dart:1463-1510`).
38. **[M-14 | Sec F] Redirect HTTP chưa kiểm lại `isValidUpdateUrl`, ngoại lệ `localhost` cleartext & `http.ClientException`** — `app_update_service.dart:312, 454`, `network_security_config.xml:3-7`.
39. **[M-15 | Sec G] `SmoothPlaybackPositionScope` rò vị trí bài hát cũ sang bài mới trước khi `positionStream` reset `Duration.zero`** — `audio_player_service.dart:846-853`, `smooth_playback_position.dart:313-331` (`BUG-PROOF` tại `comprehensive_audit_test.dart:1555-1604`).
40. **[M-16 | Sec H] Thiếu transaction cho `PlaybackTracker._recordSongPlayed`, `PlaylistRepository.addSongToPlaylist`, `FavoritesRepository.toggleFavorite`** — `playback_tracker.dart:72-94`, `history_repository.dart:31-42`, `playlist_repository.dart:77-100`, `favorites_repository.dart:21-29`.
41. **[M-17 | Sec H] `BackupService` sao lưu thiếu nhiều bảng/cột và đụng độ `position == 0` khi restore vào playlist đã có bài** — `backup_service.dart:28-85, 100-176` (`BUG-PROOF` tại `comprehensive_audit_test.dart:1845-1887`).

### Mức độ `LOW` (5 lỗi)
42. **[L-01 | Sec A] Gọi trực tiếp `_stateController.add(...)` bỏ qua cờ `_isDisposed`** — `audio_player_service.dart:225, 350, 437, 504, 600, 602, 608, 662, 699, 712, 846, 881, 1081`.
43. **[L-02 | Sec E] `loadSession()` không xóa JSON hỏng; `YouTubeLoginActivity` thiếu host allowlist & kiểm cookie `__Secure-1PAPISID=`** — `youtube_auth_service.dart:202-205`, `YouTubeLoginActivity.kt:152-159, 188` (`BUG-PROOF` phần `loadSession` tại `comprehensive_audit_test.dart:1191-1200`).
44. **[L-03 | Sec E] `SearchScreen` lệch đồng bộ query tab YTM & InnerTube gắn nhầm `VL` cho album `browseId`** — `search_screen.dart:46-49, 99-107`, `youtube_innertube_service.dart:164-167, 269-272`.
45. **[L-04 | Sec F] Stream tải APK không giới hạn trần dung lượng khi thiếu `Content-Length` & `onAppResumed` gán nhầm `updateCancelled` khi cài đặt thất bại** — `app_update_service.dart:334-354`, `MainActivity.kt:148-175`, `update_provider.dart:273-279`.
46. **[L-05 | Sec G] `AnimatedSwitcher` lồng đôi ở `AppShell`/`MiniPlayer`, `PlaylistDetailScreen` mất anim đóng MiniPlayer, & `AnimatedFavoriteButton` nảy 2 lần khi async >16ms** — `app_router.dart:419-435`, `mini_player.dart:25-60`, `playlist_detail_screen.dart:909-915`, `animated_favorite_button.dart:76-85, 108-112`.

---

## 5. Potential Risks

### 5.1. Danh sách 22 rủi ro tiềm ẩn & Cảnh báo kỹ thuật
1. **`[HIGH]` Stacked `BackdropFilter` `saveLayer` trên Android tầm trung (`NOT TESTED`):** `AppShell` (`MiniPlayer` + `_FloatingPillNavBar`), `PlayerScreen` (`ImageFiltered` sigma tới 66 + `ShaderMask` + 4+ `BackdropFilter`), `LyricsScreen` (`sigma: 34`), và `PlaylistDetailScreen` có thể tụt FPS nặng trên GPU Adreno/Mali phổ thông.
2. **`[HIGH]` Test Suite hiện tại che giấu lỗi thật (`just_audio` mock thiếu per-instance channel & test tautology):** `unit_test.dart`, `edge_cases_test.dart`, `audit_regression_test.dart` ném 9 `MissingPluginException` bị nuốt; `flow_integration_test.dart:179-302` chỉ test biến cục bộ không gọi `AudioPlayerService`.
3. **`[MEDIUM]` `PlayerProgressBar` gọi `seek()` mỗi frame khi kéo (`player_screen.dart:1837-1842`):** Không dùng local drag state (`onChangeStart`/`onChangeEnd`), dễ làm thanh kéo bị giật ngược và spam ExoPlayer seek.
4. **`[MEDIUM]` Chưa từng gọi `Permission.notification.request()` trên Android 13+:** `AndroidManifest.xml:9` khai báo `POST_NOTIFICATIONS` nhưng UI chưa xin quyền khi phát nhạc lần đầu.
5. **`[MEDIUM]` Crossfade `fadeInForTrackSwitch` unawaited race (`audio_player_service.dart:856, 948-983`):** Đè âm lượng khi pause/tăng giảm volume giữa chừng, hoặc giữ volume ở mức `0` nếu hủy load sớm.
6. **`[MEDIUM]` Trùng `song.id` trong queue (`audio_player_service.dart:526, 537, 640...`):** Nhảy nhầm về lần xuất hiện đầu tiên khi next/prev/xóa/sắp xếp lại.
7. **`[MEDIUM]` `PlaybackTracker` phụ thuộc `HomeScreen.initState` (`home_screen.dart:40`) & không xóa `PlaybackPositions` khi phát xong bài (`ProcessingState.completed`):** Nếu deep-link vào màn hình khác trước `HomeScreen`, tracker không chạy; bài nghe hết vẫn nằm trong "Continue Listening".
8. **`[MEDIUM]` `prefetchStream` và `addToQueue` bỏ qua `_shuffledOrder` (`audio_player_service.dart:385-389, 859-865`).**
9. **`[MEDIUM]` Thiếu khóa concurrency khi quét thư viện (`settings_screen.dart:1214-1240`, `library_screen.dart:130`):** Bấm quét nhiều lần hoặc vừa quét vừa nghe gây xung đột ghi DB.
10. **`[MEDIUM]` Tải toàn bộ bảng `music_songs` lên Dart RAM (`album_repository.dart:40`, `artist_repository.dart:41`, `smart_playlist_repository.dart:36`) & `LibraryScreen` không virtualize (`Column`):** Gây tốn RAM và lag cuộn ở thư viện >5,000 bài.
11. **`[MEDIUM]` Scoped Storage Android 10 & từ chối quyền vĩnh viễn (`music_library_service.dart:46-59, 127-129, 213-215`):** Fallback `on_audio_query` loại bỏ file nếu `File(dataPath).existsSync()` false; `LibraryScreen` thiếu nút mở App Settings khi bị từ chối vĩnh viễn.
12. **`[MEDIUM]` `deduplicateSongs()` bỏ sót trùng `content://` vs path thật & không gộp `playCount` (`song_repository.dart:200-232`).**
13. **`[MEDIUM]` Race singleflight `YouTubeBackend.resolveStream(forceRefresh: true)` & Cache key YTM không gắn tài khoản (`youtube_backend.dart:132-145, 289-333`):** Có thể hiển thị thư viện cá nhân của tài khoản cũ nếu chuyển tài khoản nhanh.
14. **`[MEDIUM]` Chi phí per-tick `RegExp` (`resolveWordsForRange`) & nhiều `ImageFiltered` đồng thời trong `LyricsMotionEngine` (`505-510, 579`):** Chưa đo tác động GPU thực tế khi chạy karaoke mượt 60fps trên thiết bị thật.
15. **`[MEDIUM]` `AppDatabase.onUpgrade` bỏ qua tham số version & `beforeOpen` tạo lại 8 index mỗi lần mở (`app_database.dart:117-131`), thiếu `PRAGMA busy_timeout`.**
16. **`[LOW]` `MediaItem.duration` bỏ trống (`audio_player_service.dart:788-794`):** Rủi ro `Null check operator` bên trong `just_audio_background` nếu tua ngay lúc bài vừa load.
17. **`[LOW]` `Equalizer` hardcode 5 band, không cập nhật `isHardwareSupported`, ghi prefs không debounce & restore backup không `applyEqualizerState`.**
18. **`[LOW]` `YouTubeStreamProxy` và `AudioPlayerService` log raw exception `$e` (`youtube_stream_proxy.dart:285`, `audio_player_service.dart:877`):** Nguy cơ lộ signed `googlevideo.com` URL trên logcat bản release.
19. **`[LOW]` `AppShell` bị thay thế khi dùng `context.go` sẽ làm mất `didChangeAppLifecycleState` tự nối lại cài đặt APK (`app_router.dart:353-357`).**
20. **`[LOW]` `PlayerScreen` top-level `watch` & `SearchScreen:602` `FileImage` thô:** Tái dựng toàn cây Player khi toggle play/pause/shuffle/repeat và giải mã avatar nghệ sĩ không giới hạn `ResizeImage`.
21. **`[LOW]` `LyricsMotionEngine.didUpdateWidget` (`103-109`) & `PlayerLyricsTab` (`45`) mất state karaoke focus khi chuyển tab.**
22. **`[LOW]` `AudioPlayerService._restoreQueueState` eager-resolve `ytm://` khi vừa mở app (`1056-1077`) & hardcode singleton `YouTubeBackend.instance` (`748`).**

### 5.2. Danh sách kiểm thử bắt buộc trên Thiết bị Android thật (Device Test Checklist)

> Toàn bộ các kịch bản dưới đây hiện ở trạng thái **`NOT TESTED`** trên phần cứng Android vật lý:

1. **MediaSession, Notification & Bluetooth (Android 12–15+):**
   - Kiểm tra hiển thị metadata/artwork/duration trên Notification & Lock Screen; xác minh sự thiếu hụt nút Next/Prev và kiểm chứng lại sau khi sửa.
   - Bấm Next/Prev/Play/Pause trên tai nghe Bluetooth AVRCP và Android Auto; rút tai nghe có dây / ngắt Bluetooth kiểm tra `becomingNoisy` tạm dừng phát.
   - Vuốt tắt app khỏi Recents khi đang phát nhạc local và đang stream `ytm://` qua proxy `127.0.0.1`.
   - Cuộc gọi đến/đi và thông báo ứng dụng khác (WhatsApp/YouTube) kiểm tra ducking và tự phát tiếp.
   - Kiểm tra hộp thoại xin quyền `POST_NOTIFICATIONS` trên máy Android 13/14/15 sạch.
2. **Equalizer & DSP phần cứng (Samsung / Xiaomi / Pixel):**
   - Kiểm tra số band EQ thực tế (5, 7 hay 10 band) và dải dB (`minDecibels`/`maxDecibels`).
   - Bật EQ max + BassBoost + Normalization kiểm tra méo tiếng (clipping) và re-bind `audioSessionId` khi chuyển bài Local ↔ `ytm://`.
3. **Thư viện nhạc & Scoped Storage (Android 10–15+):**
   - Máy mới cài lần đầu: từ chối quyền, từ chối vĩnh viễn, và cấp quyền `READ_MEDIA_AUDIO` / `READ_EXTERNAL_STORAGE`; kiểm tra định dạng `.mp3`, `.flac`, `.m4a`, `.opus`, `.wav`.
   - Đánh dấu yêu thích, nghe tăng `playCount`, sửa tag → bấm Rescan để xác nhận mất/còn dữ liệu; thu hồi quyền → thử "Remove Missing Songs".
   - Thử máy có 5,000+ bài hát đo độ khựng UI khi scan và khi cuộn `LibraryScreen`.
4. **YouTube Music & APK In-App Update:**
   - Tạm dừng bài `ytm://` hơn 6 giờ rồi phát tiếp kiểm tra proxy xử lý URL hết hạn (403/502).
   - Đăng nhập WebView Google, giả lập đổi mật khẩu/hết hạn cookie, kiểm tra đăng xuất có sạch WebView storage không.
   - Chạy `AppUpdateService` với bản ký release thật, thử từ chối rồi cấp `REQUEST_INSTALL_PACKAGES`, kiểm tra cài đè bản nâng cấp và báo lỗi khi APK hỏng.
5. **Flutter DevTools Profiling (UI & Raster Thread):**
   - Chạy bản `--profile` trên thiết bị Android tầm trung, cuộn nhanh qua `LibraryScreen`/`SearchScreen` dưới `MiniPlayer` + `_FloatingPillNavBar`, mở `PlayerScreen` với blur tối đa và `LyricsMotionEngine` karaoke 60fps để đo UI/Raster frame time (`<16.6ms`), shader jank và peak RSS memory.

---

## 6. Test Results

### 6.1. Các lệnh đã thực thi và kết quả thực tế

| Thứ tự | Lệnh thực thi | Kết quả | Đầu ra & Thời gian quan sát thực tế |
|---|---|---|---|
| 1 | `flutter analyze` *(trên baseline `871085c`)* | `PASS` (exit `0`) | `Analyzing paws_music...` / `No issues found! (ran in 136.7s)` |
| 2 | `flutter test --no-pub -j 2 --coverage` *(22 file test gốc)* | `PASS` (exit `0`) | `01:52 +183: All tests passed!` (`PASS: 183`, `FAIL: 0`, `SKIP: 0`, wall-clock `136,392 ms`) |
| 3 | `flutter build apk --debug` | `PASS` (exit `0`) | `Running Gradle task 'assembleDebug'... 85,2s` / `√ Built build\app\outputs\flutter-apk\app-debug.apk` (`184,940,752` bytes; wall-clock `94,592 ms`; warning: `on_audio_query_plus_android` applies KGP directly) |
| 4 | `flutter analyze` *(sau khi thêm `test/comprehensive_audit_test.dart`)* | `PASS` (exit `0`) | `Analyzing swarm-audit-reporter-0a959127...` / `No issues found! (ran in 13.9s)` |
| 5 | `flutter test --no-pub -j 2` *(toàn bộ 23 file test)* | `PASS` (exit `0`) | `01:28 +208: All tests passed!` (`PASS: 208` / `FAIL: 0` / `SKIP: 0` — `183` test sẵn có + `25` test mới trong `test/comprehensive_audit_test.dart`) |

*(Ghi chú: Lệnh 4 và 5 được chạy lại trực tiếp trên nhánh hiện tại `swarm-audit-reporter-0a959127` sau khi merge commit `0308566` để xác nhận kết quả thực tế).*

### 6.2. Tóm tắt độ phủ mã nguồn (`coverage/lcov.info` trên 183 test sẵn có)
- **Tổng độ phủ toàn dự án:** **`58.63%`** (`8,549 / 14,581` dòng trên 86 file được đo).
- **Tổng độ phủ loại trừ file sinh tự động `app_database.g.dart` (`446 / 1,504` = `29.65%`):** **`61.96%`** (`8,103 / 13,077` dòng trên 85 file).
- **File hoàn toàn 0% / không được import trong bất kỳ test nào:** `lib/main.dart`, `lib/repositories/music_repository.dart`, `lib/widgets/placeholder_screen.dart`.

**Bảng độ phủ theo phân hệ (từ thấp đến cao):**

| Nhóm / Module | Dòng phủ / Tổng dòng | Tỉ lệ (%) | Điểm mù nổi bật |
|---|---:|---:|---|
| `core/services/music` | `1 / 140` | **0.71%** | `music_library_service.dart` hầu như chưa có test |
| `screens/explore` | `62 / 296` | **20.95%** | Tương tác danh mục, thêm vào playlist |
| `database (.g.dart)` | `446 / 1,504` | **29.65%** | Mã sinh bảng phụ & query |
| `screens/home` | `131 / 403` | **32.51%** | Luồng YTM Home feed & Continue Listening |
| `screens/settings` | `297 / 856` | **34.70%** | Luồng quét nhạc, backup/restore, đăng nhập YTM |
| `core/services/database` | `25 / 72` | **34.72%** | `app_database.dart` migration `v1 -> v2` |
| `screens/library` | `234 / 621` | **37.68%** | Tab Albums/Artists/YTM, batch selection |
| `screens/playlists` | `529 / 1,083` | **48.85%** | `add_song_to_playlist_sheet.dart`: **0.0%** (`0/57`); `playlists_screen.dart`: **15.4%** (`38/247`) |
| `core/services/audio` | `377 / 683` | **55.20%** | `playback_tracker.dart`: **36.0%** (`18/50`); `sleep_timer_service.dart`: **46.8%** (`29/62`); `audio_player_service.dart`: **55.5%** (`298/537`) |
| `providers` | `378 / 684` | **55.26%** | `online_music_provider.dart`: **9.3%** (`11/118`); `settings_provider.dart`: **49.6%** |
| `core/services/youtube` | `540 / 892` | **60.54%** | `youtube_music_service.dart`: **33.5%** (`85/254`); `youtube_backend.dart`: **41.5%** (`51/123`) |
| `core/services/update` | `202 / 289` | **69.90%** | `android_update_bridge.dart`: **10.3%** (`3/29`) |
| `screens/player` | `961 / 1,302` | **73.81%** | `player_screen.dart`: **60.2%** (`451/749`) |
| `repositories` | `719 / 945` | **76.08%** | `lyrics_repository.dart`: **6.4%** (`5/78`) |
| `core/routes` & `widgets` | `166/209` & `686/857` | **79.43% & 80.05%** | `update_dialog.dart`: **47.9%** (`93/194`) |
| `core/animation`, `lyrics`, `equalizer` | — | **88.46% – 91.30%** | Tốt nhất dự án (trừ thiếu test tích hợp reduceMotion trên screen) |

### 6.3. Đánh giá chất lượng bộ test hiện tại (Quality Audit) & 25 test mới
1. **Test thuần model/DTO (chưa chạm logic nghiệp vụ):** `advanced_features_test.dart` (6), `discovery_test.dart` (3), `lyrics_test.dart` (6), 3/4 bài trong `settings_test.dart`.
2. **Test tautology / giả lập gây hiểu nhầm trong `flow_integration_test.dart:179-302`:** 4 bài test đặt tên `Queue:` và `Background:` thực chất chỉ gọi `PlayerStateModel(...).copyWith(...)` và `List.shuffle()` trên biến cục bộ, **không hề gọi `AudioPlayerService`**; 2 bài widget chỉ kiểm tra `MiniPlayer`/`PlayerScreen` tồn tại mà chưa phát bài nào.
3. **Mock `just_audio` bị thiếu per-instance channel:** `unit_test.dart:64-71`, `edge_cases_test.dart:72-78`, `audit_regression_test.dart:157-166`, `motion_foundation_test.dart:28-37`, `flow_integration_test.dart:64-72` chỉ mock `com.ryanheise.just_audio.methods` (`init`), thiếu `com.ryanheise.just_audio.methods.<id>` và event channels, làm `_loadIndex` ném 9 `MissingPluginException` ra stdout (bị `try/catch` nuốt).
4. **Kiểm tra yếu / sai tên:** `edge_cases_test.dart:166-184` ghi tên `10,000 songs` nhưng chỉ insert `1,000` bài; `edge_cases_test.dart:274-281` ("Audio interruptions") chỉ `expect(playerService.stateStream, isNotNull)`; `screens_widget_test.dart:141-143` bấm tab `Albums` không có `expect` theo sau; `audit_regression_test.dart:307-317` không phát nhạc để kích hoạt `PlaybackTracker`.
5. **Mock che mất lớp thật:** `player_tabs_test.dart` và `playlist_detail_ui_test.dart` dùng spy `noSuchMethod` nuốt mọi lời gọi; `player_lyrics_eq_test.dart` và `lyrics_engine_test.dart` fake `LyricsRepository` (khiến coverage chỉ còn `6.4%`); `app_update_test.dart` fake `AndroidUpdateBridge` (khiến coverage chỉ còn `10.3%`).
6. **Đóng góp của `test/comprehensive_audit_test.dart` (25 test mới):** Đã xây dựng `_JustAudioFullMock` mock đầy đủ per-instance method + event/data channels (0 `MissingPluginException`), phủ 8 nhóm ưu tiên (`Audio Engine`, `Equalizer & Virtualizer`, `Playback Settings`, `Music Library`, `YouTube Integration`, `APK Update`, `Animation & Reduce Motion`, `Database Integrity`), gồm **18 test `BUG-PROOF:`** và **7 test hợp đồng hành vi** (bao gồm `SleepTimerService` expiry, `EqualizerService` corrupt JSON, `removeMissingSongs` prefix check, `downloadAndVerifyApk` 403/500/truncated/downgrade, `SmoothPlaybackPositionController`).

### 6.4. Các khoảng trống kiểm thử còn lại (Remaining Missing Tests)
- **Audio:** `AudioSession` interruption/ducking/becomingNoisy callbacks, `just_audio` stream `onError` recovery, `PlaybackTracker` 5s timer + xóa position khi `completed`, `_init()` startup race.
- **Equalizer & Settings:** `androidAudioSessionIdStream` re-apply khi đổi bài, `SettingsScreen` UI flows (quét nhạc, backup/restore, đăng nhập/đăng xuất YTM).
- **Library & YTM:** Test luồng thật `MusicLibraryService` khi `Platform.isAndroid == true` trên emulator (`integration_test/`), `YouTubeStreamProxy` chunk stall/404/410/`probe.drain()`, `YouTubeMusicService.downloadTrackToLocal` & chuỗi fallback 5 InnerTube clients, `online_music_provider.dart` (`9.3%`), `add_song_to_playlist_sheet.dart` (`0%`).
- **Update & Native Kotlin:** Instrumented test cho `MainActivity.kt` (`verifyApkInternal`, `scanDeviceAudio`, `installApk`), `MethodChannelAndroidUpdateBridge` thật (`10.3%`), `UpdateNotifier.cancelDownload()` giữa chừng.
- **DB & Lyrics:** `AppDatabase` migration `v1 -> v2 -> v3`, `LyricsRepository` tìm `.lrc` sidecar + LRCLIB write-through (`6.4%`), benchmark thực tế 10,000 bài hát.

---

## 7. Performance Analysis

### 7.1. Phân tích tĩnh GPU, Bộ nhớ, Rebuild & I/O
1. **Chi phí GPU / Raster (`BackdropFilter` & `ImageFiltered`):**
   - Trong `AppShell`, `MiniPlayer` và `_FloatingPillNavBar` đều bọc `GlassContainer` (`sigma: 16.0`), tạo ra **2 pass `BackdropFilter` `saveLayer` chồng lên vùng danh sách đang cuộn**. Bên trong `MiniPlayer`, `_MiniPlayerProgressLine` (`mini_player.dart:359-371`) chạy animation 180ms mỗi tick tiến độ mà không được bọc `RepaintBoundary`.
   - Tại `PlayerScreen`, một khung hình có thể kích hoạt đồng thời `ImageFiltered` nền (`sigma <= 66.0`), `ShaderMask(dstIn)`, và 4–6 `BackdropFilter(sigma: 16..18)` ở các pill điều khiển và tab lyrics.
   - Tại `LyricsMotionEngine`, mỗi lần đổi dòng đang hát, toàn bộ các dòng không active đang hiển thị trên màn hình bị bọc `ImageFiltered` (`sigmaX: 0.6..2.0`, `505-510`), và dòng active gọi lại `line.resolveWordsForRange()` (`RegExp` ở `lrc_parser.dart:73`) trên mỗi tick 60fps cùng 2 bóng `Shadow` blur 20–24px.
2. **Tối ưu điểm sáng đã làm tốt:**
   - `main.dart:11-12` giới hạn `imageCache` (`250` ảnh / `80 MB`); `ArtworkImage` (`41-46`) downsample ảnh theo `cacheWidth`/`cacheHeight` (`64..1024 px`).
   - `player_provider.dart` tách provider chọn lọc với `.distinct()`; `SmoothPlaybackPositionScope` dùng `ref.listen` nên không rebuild widget scope theo nhịp 60fps, và `ValueListenableBuilder` trong `LyricsMotionEngine` chỉ cô lập đúng 1 dòng đang hát kèm `RepaintBoundary`.
3. **Điểm nghẽn Bộ nhớ, Rebuild & Main-Isolate I/O:**
   - **Main-isolate I/O:** `MusicLibraryService` gọi `File.existsSync()`/`lengthSync()` đồng bộ cho từng bài trong lúc scan (`127, 143, 212, 237`), có thể gây giật frame nặng với thư viện lớn.
   - **Không virtualize danh sách:** `LibraryScreen` dựng danh sách bằng `Column` thay vì `SliverList.builder`/`SliverGrid.builder`; `AlbumRepository`, `ArtistRepository`, `SmartPlaylistRepository` tải toàn bộ `music_songs` lên Dart RAM.
   - **Rebuild & Decode thừa:** `PlayerScreen.build()` (`215-253`) watch nhiều provider ở cấp cao nhất và đặt `addPostFrameCallback` mỗi lần rebuild; `SearchScreen:602` dùng `FileImage` thô không `ResizeImage`.

### 7.2. Ranh giới kiểm chứng thực tế (`NOT TESTED` / `Needs device profiling`)
Các thông số sau **KHÔNG THỂ** suy ra từ phân tích tĩnh và **CHƯA ĐƯỢC ĐO (`NOT TESTED`)**:
- Thời gian dựng frame thực tế trên UI Thread và Raster Thread (ms/frame, P95/P99 frame time, số frame >16.6ms) qua **Flutter DevTools Performance Timeline**.
- Độ trễ biên dịch shader lần đầu (Shader compilation jank) trên Impeller/Skia đối với chuỗi `BackdropFilter` + `ShaderMask`.
- Mức tiêu thụ RAM đỉnh (Peak RSS MB) và tần suất Garbage Collection khi tải thư viện 5,000–10,000 bài + ảnh bìa độ phân giải cao.
- Mức tiêu hao pin thực tế khi phát nhạc nền qua `YouTubeStreamProxy` hoặc chạy karaoke 60fps dài hạn.

---

## 8. Security Assessment

### 8.1. Đánh giá bảo mật Phiên YouTube Music (Section E)
| Hạng mục | Thực trạng | Mức độ rủi ro | Khuyến nghị gia cố |
|---|---|---|---|
| **Lưu trữ Credential** | `YouTubeAccountSession` lưu toàn bộ chuỗi Cookie Google (`SAPISID`, `SID`, `__Secure-*PSID`), `visitorData`, `dataSyncId` dưới dạng **plaintext JSON** trong `SharedPreferences` (`ytm_account_session_v1`). | `HIGH` | Di chuyển sang `flutter_secure_storage` (mã hóa bằng Android Keystore / `EncryptedSharedPreferences`). |
| **Android Auto Backup** | `AndroidManifest.xml:12-16` không đặt `android:allowBackup="false"`, cho phép ADB/Cloud backup sao chép tệp XML `SharedPreferences` chứa cookie phiên. | `HIGH` | Khai báo `android:allowBackup="false"` và thêm `dataExtractionRules` / `fullBackupContent` loại trừ file nhạy cảm. |
| **Đăng xuất (`signOut`)** | Có xóa key prefs và `CookieManager.removeAllCookies`, nhưng bỏ sót `WebStorage.deleteAllData()`, HTTP cache WebView, `_visitorData`, `_streamCache`, `_streams`, `player_saved_queue`. | `MEDIUM` | Bổ sung xóa toàn bộ `WebStorage`, cache WebView, và reset các singleton cache bộ nhớ + queue đã lưu khi đăng xuất. |
| **WebView Hardening** | `YouTubeLoginActivity.kt:152-159` cho phép mọi URL `http://`/`https://` mà không kiểm tra host allowlist; `hasSapisid` thiếu `__Secure-1PAPISID=`. | `LOW` | Chỉ cho phép điều hướng tới các domain tin cậy (`accounts.google.com`, `music.youtube.com`, `youtube.com`, `myaccount.google.com`) và dùng `CookieManager.getCookie` đối chiếu chuẩn tên cookie. |
| **Xử lý hết hạn 401/403 & Log** | Lỗi `isAuthExpired` (401/403) bị nuốt im; raw `$e` trong proxy/player có thể in URL CDN `googlevideo.com` đã ký ra logcat bản release. | `HIGH` / `LOW` | Bắt `isAuthExpired` để thu hồi phiên và buộc đăng nhập lại; ẩn query param nhạy cảm trước khi log và tắt log debug ở bản release. |

### 8.2. Đánh giá bảo mật Cập nhật APK Trong Ứng Dụng (Section F)
| Hạng mục | Thực trạng | Mức độ rủi ro | Khuyến nghị gia cố |
|---|---|---|---|
| **Chữ ký bản Release** | `build.gradle.kts:32` cấu hình `buildTypes.release` ký bằng khóa **`debug`** công khai. | `CRITICAL` | Tạo release keystore riêng, tuyệt đối không dùng debug key cho bản phát hành; lưu keystore trong CI secret bảo mật. |
| **Tin cậy `manifest.json`** | `manifest.json` không có chữ ký mật mã độc lập và dùng chung origin GitHub với file APK; `UpdateManifest.isValidUpdateUrl` chấp nhận mọi domain HTTPS không phải link rút gọn; Settings có menu ẩn đổi URL manifest. | `HIGH` | Ký Ed25519 lên JSON manifest bằng private key offline và xác minh trong app bằng public key ghim cứng; khóa allowlist domain về `github.com` / `raw.githubusercontent.com` / `objects.githubusercontent.com`; vô hiệu hóa menu đổi URL manifest ở bản release. |
| **Kiểm tra chữ ký APK native** | `MainActivity.kt:248-268, 303` đọc `signingCertificateHistory` (gồm cả khóa cũ đã xoay vòng) cho APK lưu trữ và dùng `.any()` khi có nhiều chữ ký. | `HIGH` | Dùng `apkContentsSigners` cho APK tải về và yêu cầu so khớp chính xác tập hợp SHA-256 chữ ký (`equals`), thay vì `.any()`. |
| **Cơ chế Fail-Open & Bypass** | Chấp nhận `availableBytes == null` và `pkgVerify.versionCode == null`; redirect không kiểm lại HTTPS/host; `network_security_config.xml` mở HTTP cho `localhost`; nút `Close` cho phép bỏ qua Mandatory Update khi lỗi mạng. | `MEDIUM` | Chuyển toàn bộ kiểm tra sang **fail-closed** (null → từ chối); kiểm tra lại URL sau mỗi redirect; giới hạn trần byte tải về; bỏ nút `Close` khi `isMandatory == true` (chỉ giữ nút Thử lại / Thoát app). |

---

## 9. Recommended Fix Priority

Lộ trình khắc phục dưới đây được sắp xếp theo mức độ ưu tiên **`CRITICAL → HIGH → MEDIUM → LOW`**, đồng bộ trực tiếp với tài liệu [`PAWS_MUSIC_PRODUCT_IMPROVEMENT_ROADMAP.md`](file:///C:/Users/Windows/.gemini/antigravity/worktrees/638e61d8-cae0-4fed-baf6-76916b37e8c6/swarm-audit-reporter-0a959127/PAWS_MUSIC_PRODUCT_IMPROVEMENT_ROADMAP.md) (31 hạng mục chia thành 4 Phase `P0 → P1 → P2 → P3`):

### 1. Bắt buộc xử lý ngay trước khi phát hành (`CRITICAL` & `P0` Pre-Release Blockers)
1. **Bảo mật Release Signing & Update OTA (`[C-04]`, `[H-16]`, `[M-12]`, `[M-13]`, `[M-14]`):**
   - Chuyển `buildTypes.release` sang release keystore thật; thêm `android:allowBackup="false"`; chuyển `UpdateService` sang fail-closed cho `availableBytes`/`versionCode`, thêm chữ ký Ed25519 cho `manifest.json`, pin host tải về và khóa nút `Close` trên Mandatory Update.
2. **Bảo vệ dữ liệu người dùng & Toàn vẹn SQLite (`[C-03]`, `[H-12]`, `[H-19]`, `[H-20]`, `[M-16]`, `[M-17]` — Roadmap `P0 #22`, `P0 #29`):**
   - Sửa `SongRepository.upsertSongs` dùng `DoUpdate` bảo toàn `playCount`, `isFavorite`, `lastPlayed`, `dateAdded`, `artworkPath`, và custom tags.
   - Thêm kiểm tra quyền đọc audio trước khi `removeMissingSongs()` chạy.
   - Migration `AppDatabase` `v2 -> v3`: bổ sung FK `ON DELETE CASCADE`, index cho `RecentlyPlayedHistory` & `PlaybackPositions`, bọc transaction cho `PlaybackTracker`/`addSongToPlaylist`/`toggleFavorite`, và sửa `HistoryRepository.getRecentlyPlayedSongs` lọc trùng trước `LIMIT`.
3. **Sửa lõi Audio Engine & Notification/Bluetooth (`[C-01]`, `[H-01]..[H-05]`, `[M-01]`, `[M-02]` — Roadmap `P0 #25`):**
   - Đồng bộ hàng đợi với `just_audio` / `just_audio_background` để khôi phục nút Next/Prev trên Notification, Lock Screen & Bluetooth.
   - Sửa `setQueue()` tôn trọng `ShuffleMode.on`; chặn race `_init()` / `_loadIndex` / `clearQueue()` / `pause()`; gắn `onError` lên streams của `_player`; hỗ trợ `play()` tự retry `_loadIndex` khi nguồn đang `idle`; xin quyền `POST_NOTIFICATIONS` trên Android 13+.
4. **Sửa Virtualizer/Reverb giả (`[C-02]`, `[H-06]` — Roadmap `P1 #6`, `P1 #7`):**
   - Triển khai `Virtualizer`, `PresetReverb`, `BassBoost` thật qua `MethodChannel` native Android (hoặc gỡ/vô hiệu hóa UI nếu chưa hỗ trợ phần cứng để tránh gây hiểu nhầm).
5. **Chặn crash UI & Tích hợp YouTube an toàn (`[H-13]`, `[H-14]`, `[H-15]`, `[H-17]`, `[M-09]` — Roadmap `P0 #16`, `P0 #30`):**
   - Loại bỏ trùng `Hero` tag giữa `SongListTile` và `MiniPlayer`.
   - Di chuyển session YTM sang `flutter_secure_storage`, bắt `isAuthExpired` (401/403), hợp nhất cache stream YTM để `forceRefresh: true` hoạt động, và sửa `downloadTrackToLocal` dùng `.part` + timeout + check `contentLength`.

### 2. Ưu tiên cao tiếp theo (`HIGH` & `P1` Quality/Accessibility/Performance)
6. **Nối đủ Playback Settings (`[H-07]`, `[H-08]`, `[H-09]`):** Thực thi thật `resumePlayback`, `autoPlay`, `enableNotification` từ UI đến `AudioPlayerService`.
7. **Sửa MediaStore Scanner & Hiệu năng thư viện (`[H-10]`, `[H-11]`, Roadmap `P1 #20`, `P1 #23`):** Cho phép fallback sang `on_audio_query_pluse` khi native MediaStore trả về `[]` hoặc `SCAN_ERROR`; đẩy `existsSync`/`lengthSync` sang `Isolate.run`; đổi `LibraryScreen` sang `SliverList.builder`/`SliverGrid.builder`.
8. **Tuân thủ `appearance.reduceMotion` (`[H-18]`):** Nối `AppMotion.shouldReduceMotion` vào `LyricsScreen`, `AppRouter`, `AudioVisualizerBars`, `ShimmerSkeleton`, `MiniPlayer`, và các button/screen còn lại.
9. **Khóa chặt bộ Regression Test (`Roadmap P0 #31`):** Thay mock per-instance `just_audio` vào các file test cũ, thay thế test tautology ở `flow_integration_test.dart`, viết test cho `MusicLibraryService`, `LyricsRepository`, migration `AppDatabase`, và tạo smoke `integration_test/` chạy trên `emulator-5554`.

### 3. Trung bình & Thấp (`MEDIUM` → `LOW` — Roadmap `P1`, `P2`, `P3`)
10. **Hoàn thiện Audio & UX (`[M-03]`, `[M-04]`, `[M-15]`, `[L-05]`):** Sửa carryover vị trí `SmoothPlaybackPositionScope`, đồng bộ `PlayerEffectsTab` với `advancedPlaybackSettingsProvider`, sửa `Double AnimatedSwitcher`, cache `resolveWordsForRange` trong `LyricsMotionEngine`, giảm `BackdropFilter` xếp chồng, thêm local drag state cho `PlayerProgressBar`.
11. **Hoàn thiện YTM Proxy, Backup & Tìm kiếm (`[M-05]..[M-08]`, `[M-10]`, `[M-11]`, `[M-17]`, `[L-01]..[L-04]`):** Thêm read timeout và xử lý post-header error cho `YouTubeStreamProxy`, lọc URI `ytm://`/`content://` khỏi `getScannedFolders`/`LyricsRepository`, nâng cấp `BackupService` v2, và sửa `AlbumRepository`/`ArtistRepository` query keys.
12. **Nâng cấp dài hạn (Roadmap `P2`–`P3`):** ReplayGain parser thật, True Crossfade, Smart Queue Auto-Radio, `DynamicsProcessing` Limiter (API 28+), Folder Watcher, Import/Export `.m3u8`/`.pls`.

---

## 10. Final Conclusion

### 10.1. Phán quyết sẵn sàng phát hành (Release-Readiness Verdict)
**PHÁN QUYẾT: KHÔNG ĐẠT CHUẨN PHÁT HÀNH (`NO-GO FOR PRODUCTION RELEASE`) ở phiên bản `1.6.0+10`.**

Mặc dù `flutter analyze` đạt 0 lỗi, `flutter build apk --debug` thành công, và toàn bộ `208/208` bài kiểm thử tự động hiện đạt `PASS` (kể cả `18` bài `BUG-PROOF:` xác nhận hành vi lỗi hiện tại), hệ thống vẫn còn **4 lỗi `CRITICAL`** (release ký bằng debug key, mất nút Next/Prev trên Notification/Lock Screen/Bluetooth, Virtualizer/Reverb hoàn toàn giả, và quét lại thư viện xóa mất dữ liệu người dùng) cùng **20 lỗi `HIGH`** (trùng `Hero` tag gây crash, lưu cookie Google plaintext, dead `isAuthExpired` 401/403, dual-cache YTM hỏng `forceRefresh`, `removeMissingSongs` thiếu check quyền, thiếu `ON DELETE CASCADE`, 3/6 Playback Settings không hoạt động).

### 10.2. Cổng kiểm soát bắt buộc trước khi phát hành (Mandatory Release Gate)
Bản phát hành kế tiếp chỉ được phép gắn nhãn Production khi đáp ứng **đủ 6 điều kiện sau**:
1. **Bảo mật Build & Update:** `buildTypes.release` ký bằng release keystore chính thức (SHA-256 fingerprint riêng), `android:allowBackup="false"`, cookie YTM lưu qua `flutter_secure_storage`, và `manifest.json` được xác minh chữ ký mật mã (Ed25519) với cơ chế fail-closed.
2. **Toàn vẹn dữ liệu:** Đóng toàn bộ lỗi rescan ghi đè (`upsertSongs`), thêm kiểm tra quyền trong `removeMissingSongs()`, hoàn tất migration SQLite `v3` với `ON DELETE CASCADE` và index đầy đủ.
3. **Ổn định phát nhạc & Hiệu ứng trung thực:** Sửa Next/Prev trên `MediaSession`, đóng mọi race condition của `AudioPlayerService`, nối đủ các Playback Settings, và hiện thực hóa (hoặc gỡ bỏ trung thực) Virtualizer/Reverb/BassBoost.
4. **Hết lỗi crash UI & YTM Auth/Stream:** Sửa trùng `Hero` tag (`SongListTile`/`MiniPlayer`), xử lý hết hạn `401`/`403`, và hợp nhất cache stream YTM.
5. **Chuyển đổi `BUG-PROOF` thành Regression Gate:** Cập nhật 18 test `BUG-PROOF:` sang assert hành vi đã sửa và giữ `flutter analyze` = 0 lỗi, toàn bộ unit/widget/`integration_test` PASS.
6. **Hoàn tất Device Test & DevTools Profiling (Mục 5.2):** Thực hiện kiểm thử đầy đủ trên ít nhất 2 thiết bị Android vật lý (Android 12/13 và Android 14/15+) và ghi nhận số liệu DevTools UI/Raster frame timing đạt `<16.6ms` trong các màn hình cuộn Glass và Karaoke 60fps.
