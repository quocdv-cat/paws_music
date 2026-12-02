# PAWS MUSIC (PAWSE) — #10. PRODUCT IMPROVEMENT AUDIT & ĐÁNH GIÁ TIỀM NĂNG NÂNG CẤP

> **Phạm vi & Nguyên tắc kiểm toán:** Tài liệu này tổng hợp đánh giá cải tiến sản phẩm cho **Paws Music (Pawse)** (`v1.6.0+10`, `pubspec.yaml:19`), dựa hoàn toàn trên bằng chứng mã nguồn thực tế tại thời điểm audit (`HEAD 871085c`) và kết quả kiểm chứng Stage 1 (`flutter analyze` 0 lỗi, `flutter test --no-pub -j 2 --coverage` 183/183 tests pass với độ phủ tổng 58.63% — 8,549/14,581 dòng, `assembleDebug` thành công). Không suy đoán dữ liệu profiling phần cứng chưa đo (`DevTools` frame timing / hardware battery drain đều ở trạng thái chưa đo thực thiết bị).

---

## Mục lục nhanh

1. [Tổng quan ma trận 31 hạng mục & Phân loại P0–P3](#1-tổng-quan-ma-trận-31-hạng-mục--phân-loại-p0p3)
2. [Nhóm 1: Audio Experience (7 hạng mục)](#2-nhóm-1-audio-experience-7-hạng-mục)
3. [Nhóm 2: Music Library (6 hạng mục)](#3-nhóm-2-music-library-6-hạng-mục)
4. [Nhóm 3: User Experience (6 hạng mục)](#4-nhóm-3-user-experience-6-hạng-mục)
5. [Nhóm 4: Performance (6 hạng mục)](#5-nhóm-4-performance-6-hạng-mục)
6. [Nhóm 5: Reliability (6 hạng mục)](#6-nhóm-5-reliability-6-hạng-mục)
7. [Những thành phần hoạt động tốt — Không nên viết lại (Keep & Refine)](#7-những-thành-phần-hoạt-động-tốt--không-nên-viết-lại-keep--refine)
8. [Lộ trình triển khai ưu tiên (Execution Roadmap: P0 → P1 → P2 → P3)](#8-lộ-trình-triển-khai-ưu-tiên-execution-roadmap-p0--p1--p2--p3)

---

## 1. Tổng quan ma trận 31 hạng mục & Phân loại P0–P3

| Phân loại | Ý nghĩa | Số lượng | Danh sách hạng mục |
|---|---|---:|---|
| **P0** | Cần thiết trước khi phát hành | **6** | `#16` Mini Player → Full Player Transition, `#22` Database Query Optimization, `#25` Background Task Optimization, `#29` Database Migration Safety, `#30` Offline First, `#31` Regression Testing |
| **P1** | Nâng cấp quan trọng | **11** | `#1` Gapless Playback, `#6` Advanced Equalizer, `#7` Audio Effects Manager, `#13` Duplicate Detection, `#15` Artwork Transition, `#19` Empty State & Error State, `#20` Lazy Loading, `#21` Image Caching, `#23` Memory Management, `#26` Crash Reporting, `#28` Backup & Restore |
| **P2** | Cải thiện trải nghiệm | **11** | `#2` Crossfade, `#3` Smart Queue, `#4` ReplayGain / Volume Normalization, `#8` Smart Playlist, `#9` Listening History & Statistics, `#10` Metadata Editor, `#14` Dynamic Theme từ album artwork, `#17` Gesture Controls, `#18` Skeleton Loading, `#24` Battery Optimization, `#27` Logging |
| **P3** | Tính năng mở rộng tương lai | **3** | `#5` Limiter, `#11` Folder Watcher, `#12` Import/Export Playlist |

> **Quy ước đánh giá mức độ hoàn thiện:** `0%` (chưa có), `5–25%` (chỉ có UI/khung hoặc placebo không có logic nền), `30–65%` (chạy được phần lõi nhưng còn bug nghiêm trọng hoặc thiếu kịch bản biên), `70–85%` (chạy ổn, còn vài bug/nợ kỹ thuật cục bộ), `90–95%` (chỉ cần tinh chỉnh nhỏ, không nên viết lại).

---

## 2. Nhóm 1: Audio Experience (7 hạng mục)

### Bảng tổng hợp Nhóm 1

| # | Hạng mục | Tồn tại? | Hoàn thiện | Hướng triển khai | Dependency bổ sung | Hiệu năng / APK / Pin | Rủi ro Android | Độ phức tạp | Giá trị UX | Ưu tiên |
|---:|---|---|---:|---|---|---|---|---|---|---|
| 1 | Gapless Playback | Có toggle UI (`settings_screen.dart:358`) | **5%** | Xây mới trên `just_audio` | Không (tận dụng `just_audio: ^0.10.6`) | Tốn ít RAM hơn khi pre-buffer bài kế; APK +0 KB; pin trung tính | Khác biệt ExoPlayer buffer trên stream proxy `127.0.0.1` | Trung bình | Rất cao | **P1** |
| 2 | Crossfade | Có config + fade tuần tự (`audio_player_service.dart:27`) | **40%** | Tận dụng & nâng cấp | Không (hoặc dual `AudioPlayer` nội bộ) | Dual player tăng RAM decode tạm thời; APK +0 KB; pin tăng nhẹ khi overlap | Android audio focus & 2 AudioSessionId nếu dùng 2 player | Cao | Cao | **P2** |
| 3 | Smart Queue | Có queue + Radio mix (`radio_screen.dart:152`) | **55%** | Tận dụng `AudioPlayerService` + `YouTubeBackend` | Không | Tốn thêm request InnerTube nhẹ cuối queue; APK +0 KB; pin thấp | Mạng yếu/offline khi auto-append YTM | Trung bình | Cao | **P2** |
| 4 | ReplayGain / Volume Normalization | Có toggle + gain tĩnh `+3 dB` (`audio_player_service.dart:459`) | **15%** | Tận dụng `AndroidLoudnessEnhancer`, viết parser tag | Plugin đọc tag (`audio_metadata_reader` / native `MediaMetadataRetriever`) | Đọc tag nhẹ lúc scan; APK +0.2–0.5 MB; pin không đáng kể | Một số OEM giới hạn `LoudnessEnhancer` ở `AudioSession` | Trung bình | Cao | **P2** |
| 5 | Limiter | Chưa có | **0%** | Xây mới qua native `MethodChannel` | Không (Android SDK `DynamicsProcessing`) | DSP native nhẹ; APK +<50 KB; pin thấp | **Chỉ hỗ trợ Android 9+ (API 28+)**; xung đột OEM EQ | Cao | Trung bình | **P3** |
| 6 | Advanced Equalizer | Có `AndroidEqualizer` + 5-band UI (`equalizer_screen.dart:266`) | **60%** | Tận dụng & sửa nối tham số thật | Không | DSP phần cứng nhẹ; APK +0 KB; pin thấp | Số band & dải dB khác nhau giữa các OEM (Samsung/Xiaomi/Pixel) | Trung bình | Cao | **P1** |
| 7 | Audio Effects Manager | Có UI Speed/Pitch/Reverb/Virtualizer (`player_effects_tab.dart:76`) | **35%** | Tận dụng Speed/Pitch, xây DSP Virtualizer/Reverb thật | Không (native `Virtualizer`/`PresetReverb` qua `MethodChannel`) | Native DSP nhẹ; APK +<50 KB; pin thấp | `Virtualizer`/`PresetReverb` phụ thuộc phần cứng & tai nghe/Bluetooth | Cao | Cao | **P1** |

### Chi tiết đánh giá từng hạng mục (Nhóm 1)

#### 1. Gapless Playback
- **Tồn tại & Bằng chứng:** Có UI `SwitchListTile` tại `lib/screens/settings/settings_screen.dart:357-364` và cờ trong `AdvancedPlaybackSettings` (`lib/providers/advanced_features_provider.dart:190, 232-234`). Tuy nhiên `AudioPlayerService._loadIndex` (`lib/core/services/audio/audio_player_service.dart:797-803`) luôn nạp **đơn lẻ 1 bài** qua `_player.setAudioSource(AudioSource.uri(...))`.
- **Mức độ hoàn thiện (5%):** Hoàn toàn là boolean trong bộ nhớ RAM (thậm chí không lưu xuống `SharedPreferences` và không kết nối xuống `AudioPlayerService`).
- **Tận dụng vs Xây mới:** Tận dụng chính `just_audio` (`^0.10.6`) đã có bằng cách chuyển từ nạp đơn lẻ sang `ConcatenatingAudioSource` (hoặc `setAudioSources`) cho danh sách phát liên tiếp.
- **Dependency bổ sung:** Không cần thêm package mới.
- **Ảnh hưởng hiệu năng / APK / Pin:** Pre-buffer bài tiếp theo trong ExoPlayer giúp chuyển bài tức thì (giảm CPU spike khởi tạo decoder mới), dung lượng APK không tăng, pin gần như không đổi.
- **Rủi ro tương thích Android:** Với `ytm://`, URL hết hạn hoặc proxy `127.0.0.1` (`YouTubeStreamProxy`) cần cơ chế lazy resolve (`LockCachingAudioSource` hoặc resolve ngay trước khi tới index kế) để tránh ExoPlayer pre-fetch URL đã hết hạn.
- **Mức độ phức tạp:** Trung bình.
- **Giá trị thực tế:** Rất cao (chơi album live/concept/classical không bị khựng tiếng, đồng thời giải quyết luôn bug mất nút Next/Prev trên Notification do `sequence.length == 1`).
- **Phân loại ưu tiên:** **P1** (vì gắn trực tiếp với sửa hàng đợi native trong `P0 #25`).

#### 2. Crossfade
- **Tồn tại & Bằng chứng:** Có `AudioCrossfadeConfig` (`lib/core/services/audio/audio_player_service.dart:27-90`), `setCrossfadeConfig` (`208-216`), `fadeOutForTrackSwitch` (`911-926`), `fadeInForTrackSwitch` (`928-944`), `fadeVolumeRange` (`948-983`), và UI cấu hình tại `settings_screen.dart:373-386`.
- **Mức độ hoàn thiện (40%):** Hiện chỉ là **fade-out tuần tự trước khi đổi nguồn, rồi fade-in bài mới** — không có sự chồng âm (overlap) giữa 2 bài; `fadeInForTrackSwitch` chạy `unawaited` (`856`) dễ race với `pause()`/`setVolume()`; không tự kích hoạt trước khi bài hiện tại kết thúc tự nhiên (`ProcessingState.completed`), và `crossfadeSeconds` bị reset về `0` khi tắt/mở app (`advanced_features_provider.dart:191, 220`).
- **Tận dụng vs Xây mới:** Tận dụng `AudioCrossfadeConfig` và `fadeVolumeRange`; cần xây thêm bộ điều phối 2 `AudioPlayer` (A/B deck) hoặc trigger fade-out theo `duration - position <= crossfadeDuration` nếu muốn true crossfade.
- **Dependency bổ sung:** Không bắt buộc (dùng 2 instance `AudioPlayer` của `just_audio`).
- **Ảnh hưởng hiệu năng / APK / Pin:** Dual decoder chạy song song trong 2–12 giây giao thoa tăng nhẹ RAM và CPU; APK +0 KB; pin tăng không đáng kể vì thời gian overlap ngắn.
- **Rủi ro tương thích Android:** 2 `AudioPlayer` tạo 2 `androidAudioSessionId` khác nhau → cần gắn EQ/LoudnessEnhancer cho cả 2 hoặc re-bind `AudioPipeline`; chú ý không gọi `JustAudioBackground` xung đột giữa 2 player.
- **Mức độ phức tạp:** Cao.
- **Giá trị thực tế:** Cao.
- **Phân loại ưu tiên:** **P2**.

#### 3. Smart Queue
- **Tồn tại & Bằng chứng:** Đã có quản lý queue thủ công (`AudioPlayerService.addNext`, `addToQueue`, `reorderQueue`, `removeFromQueueAt` tại `audio_player_service.dart:370-707`), `PlayerQueueTab` (`lib/screens/player/tabs/player_queue_tab.dart:11-231`), và Radio/Mix preset (`RadioScreen._mixPresets`, `_startMix` tại `lib/screens/radio/radio_screen.dart:152-316`).
- **Mức độ hoàn thiện (55%):** Hoạt động tốt cho queue tĩnh và phát mix thủ công, nhưng thiếu **Auto-Queue / Radio liên tục** khi phát hết bài cuối, `prefetchStream` và `addToQueue` bỏ qua `_shuffledOrder` (`audio_player_service.dart:385-389, 859-865`), và các hàm tìm vị trí dùng `song.id` làm lệch index nếu queue có bài trùng ID (`526, 537, 640`).
- **Tận dụng vs Xây mới:** Tận dụng `_queue`/`_shuffledOrder` và `YouTubeBackend.getHomeFeed`/`searchTracks` (hoặc truy vấn `SongRepository` cùng genre/artist cho offline).
- **Dependency bổ sung:** Không.
- **Ảnh hưởng hiệu năng / APK / Pin:** Gọi API gợi ý khi còn 1–2 bài cuối queue tốn rất ít băng thông/pin; APK +0 KB.
- **Rủi ro tương thích Android:** Cần tôn trọng cờ offline và không tự phát khi người dùng bật `RepeatMode.off` mà không có opt-in Auto-Queue.
- **Mức độ phức tạp:** Trung bình.
- **Giá trị thực tế:** Cao.
- **Phân loại ưu tiên:** **P2**.

#### 4. ReplayGain / Volume Normalization
- **Tồn tại & Bằng chứng:** Có UI `SwitchListTile` tại `settings_screen.dart:365-372`, `AdvancedPlaybackNotifier.toggleVolumeNormalization` (`advanced_features_provider.dart:241-245`), và xử lý tại `AudioPlayerService.applyEqualizerState` (`audio_player_service.dart:459-463`).
- **Mức độ hoàn thiện (15%):** Không đọc metadata `REPLAYGAIN_TRACK_GAIN` / `ALBUM_GAIN` / `R128_TRACK_GAIN` — thực chất chỉ cộng tĩnh **`+3.0 dB`** vào `AndroidLoudnessEnhancer` (`460`) và reset về `false` sau mỗi lần khởi động lại app (`advanced_features_provider.dart:192, 220`).
- **Tận dụng vs Xây mới:** Tận dụng `AndroidLoudnessEnhancer` sẵn có trong `AudioPipeline` (`232-238`) để áp dụng mức `targetGain` (chuyển từ dB ReplayGain sang mB/dB có clamp an toàn) và lưu cấu hình vào `SettingsRepository`. Cần xây mới phần đọc tag ReplayGain từ MP3/FLAC/OGG/M4A khi scan.
- **Dependency bổ sung:** `audio_metadata_reader` (Dart thuần) hoặc mở rộng native Kotlin `MediaExtractor`/tag parser qua `MethodChannel` `media_scanner`.
- **Ảnh hưởng hiệu năng / APK / Pin:** Tăng nhẹ thời gian scan lần đầu nếu đọc thêm header file; APK tăng ~0.2–0.5 MB nếu thêm package Dart; pin không đổi.
- **Rủi ro tương thích Android:** Với `ytm://`, ReplayGain không có trong file local — cần fallback theo trường `loudnessDb` từ InnerTube `player` response hoặc mức mặc định an toàn.
- **Mức độ phức tạp:** Trung bình.
- **Giá trị thực tế:** Cao (giải quyết chênh lệch âm lượng giữa nhạc local nén to và nhạc lossless/YTM).
- **Phân loại ưu tiên:** **P2**.

#### 5. Limiter
- **Tồn tại & Bằng chứng:** Chưa có trong toàn bộ `lib/` và `android/`.
- **Mức độ hoàn thiện (0%):** Chưa triển khai. Khi người dùng kéo EQ lên `+10 dB` kết hợp BassBoost `+10 dB` + Normalization `+3 dB` trên `AndroidLoudnessEnhancer`, âm thanh rất dễ bị méo tiếng (digital clipping).
- **Tận dụng vs Xây mới:** Xây mới hoàn toàn bằng native Kotlin gắn `android.media.audiofx.DynamicsProcessing` (có sẵn Limiter stage) theo `audioSessionId` của `AudioPlayer`.
- **Dependency bổ sung:** Không cần plugin ngoài nếu tự viết qua `MethodChannel` trên Android SDK.
- **Ảnh hưởng hiệu năng / APK / Pin:** Xử lý trong Android AudioFlinger DSP rất nhẹ; APK +<50 KB; pin không đáng kể.
- **Rủi ro tương thích Android:** **Cao** — `DynamicsProcessing` chỉ có từ **Android 9 (API 28+)**; trên API <28 cần fallback giảm pre-amp gain trong EQ/LoudnessEnhancer. Một số ROM OEM chặn hiệu ứng tầng system.
- **Mức độ phức tạp:** Cao.
- **Giá trị thực tế:** Trung bình (rất giá trị với người nghe dùng EQ mạnh, nhưng không bắt buộc với người dùng phổ thông).
- **Phân loại ưu tiên:** **P3**.

#### 6. Advanced Equalizer
- **Tồn tại & Bằng chứng:** Đã có `AndroidEqualizer` trong `AudioPipeline` (`audio_player_service.dart:231-240`), `EqualizerService` (`lib/core/services/audio/equalizer_service.dart:4-106`), `EqualizerScreen` (`lib/screens/equalizer/equalizer_screen.dart:266-397`), và `applyEqualizerState` (`audio_player_service.dart:440-466`).
- **Mức độ hoàn thiện (60%):** EQ 5-band hoạt động trên Android, nhưng có các khoảng trống rõ rệt:
  1. `EqualizerScreen` hardcode 5 band (`60 Hz`–`14 kHz`) và biên độ `-10..+10 dB` (`equalizer_service.dart:16, 21-27`) mà không đọc `AndroidEqualizerParameters.bands` (`minDecibels`/`maxDecibels`/số band thực tế của thiết bị).
  2. **Bass Boost là giả dạng wideband:** `applyEqualizerState` (`456-465`) đẩy `bassBoost * 10.0` dB vào `AndroidLoudnessEnhancer` (khuếch đại toàn dải tần thay vì chỉ tần số trầm).
  3. `EqualizerState.isHardwareSupported` (`equalizer_service.dart:11`) không bao giờ được cập nhật khi `applyEqualizerState` gặp lỗi.
  4. Slider gọi `SharedPreferences` + `MethodChannel` liên tục mỗi tick kéo mà không debounce; `SettingsScreen` restore backup (`settings_screen.dart:1410`) chỉ `invalidate` mà không gọi `applyEqualizerState`.
- **Tận dụng vs Xây mới:** Tận dụng tối đa `EqualizerService`, `EqualizerScreen`, `AndroidEqualizer`; chỉ cần bổ sung `android.media.audiofx.BassBoost` native (hoặc nâng cấp band trầm động) và đọc `AndroidEqualizerParameters`.
- **Dependency bổ sung:** Không cần plugin mới (có thể viết thêm wrapper `BassBoost` qua `MethodChannel` hoặc dùng `AndroidEqualizer` kết hợp native).
- **Ảnh hưởng hiệu năng / APK / Pin:** Debounce slider giảm đáng kể I/O ghi `SharedPreferences`; APK +<30 KB; pin giữ nguyên.
- **Rủi ro tương thích Android:** Thiết bị có 5, 7 hoặc 10 band tùy DSP; cần map linh hoạt từ `AndroidEqualizer.parameters` thay vì giả định mảng độ dài 5.
- **Mức độ phức tạp:** Trung bình.
- **Giá trị thực tế:** Cao.
- **Phân loại ưu tiên:** **P1**.

#### 7. Audio Effects Manager
- **Tồn tại & Bằng chứng:** Có `PlayerEffectsTab` (`lib/screens/player/tabs/player_effects_tab.dart:14-307`) với Presets (`Slowed + Reverb`, `Sped Up`, `Nightcore`, `Deep Slowed`), thanh trượt `SPEED`, `PITCH`, `REVERB` (`eqState?.virtualizer` tại `162, 284`), và `Virtualizer / 3D Audio` tại `equalizer_screen.dart:399-410`.
- **Mức độ hoàn thiện (35%):**
  - `SPEED` và `PITCH` hoạt động thật qua `just_audio` (`playerSvc.setSpeed` / `setPitch`), nhưng **lệch state** với `advancedPlaybackSettingsProvider` (`player_effects_tab.dart:244, 260`).
  - **CRITICAL:** `Virtualizer / 3D Audio` và `REVERB` (kể cả trong preset `Slowed + Reverb`, `Deep Slowed`) là **0% DSP** — chỉ lưu số `virtualizer` vào `SharedPreferences`, còn `AudioPlayerService.applyEqualizerState` (`440-466`) hoàn toàn không đọc `eqState.virtualizer` và không có `AndroidVirtualizer`/`PresetReverb` nào trong toàn bộ dự án.
- **Tận dụng vs Xây mới:** Tận dụng UI `PlayerEffectsTab` và `EqualizerNotifier`; xây mới một **AudioEffectsManager** hợp nhất vòng đời `audioSessionId` (lắng nghe `androidAudioSessionIdStream`) để gắn `AndroidEqualizer`, `BassBoost`, `Virtualizer`, `PresetReverb` qua native `MethodChannel` và đồng bộ `Speed`/`Pitch` về một nguồn state duy nhất.
- **Dependency bổ sung:** Không cần plugin bên thứ ba (dùng `android.media.audiofx.Virtualizer` & `PresetReverb` trên Android SDK).
- **Ảnh hưởng hiệu năng / APK / Pin:** DSP phần cứng nhẹ; APK +<50 KB; pin thấp.
- **Rủi ro tương thích Android:** Một số máy giá rẻ hoặc thiết bị Bluetooth SCO/A2DP trả về lỗi khi attach `Virtualizer`/`PresetReverb` → phải báo trạng thái `isSupported` ra UI thay vì im lặng.
- **Mức độ phức tạp:** Cao.
- **Giá trị thực tế:** Cao (người dùng Pawse đang thấy nút Reverb và Slowed+Reverb trên giao diện chính nhưng bấm không có tác dụng).
- **Phân loại ưu tiên:** **P1**.

---

## 3. Nhóm 2: Music Library (6 hạng mục)

### Bảng tổng hợp Nhóm 2

| # | Hạng mục | Tồn tại? | Hoàn thiện | Hướng triển khai | Dependency bổ sung | Hiệu năng / APK / Pin | Rủi ro Android | Độ phức tạp | Giá trị UX | Ưu tiên |
|---:|---|---|---:|---|---|---|---|---|---|---|
| 8 | Smart Playlist | Có `SmartPlaylistRepository` 5 list (`smart_playlist_repository.dart:30`) | **65%** | Tận dụng & chuyển sang SQL + custom rules | Không | Giảm RAM vì không load all songs vào Dart; APK +0 KB; pin thấp | Không | Trung bình | Cao | **P2** |
| 9 | Listening History & Statistics | Có `HistoryScreen`, `StatisticsScreen`, `PlaybackTracker` | **65%** | Tận dụng & sửa thống kê thời lượng thực + biểu đồ | Không (tự vẽ `CustomPainter` / hoặc `fl_chart`) | Cần index DB để tránh full-table scan; APK +0–0.4 MB; pin thấp | Không | Trung bình | Cao | **P2** |
| 10 | Metadata Editor | Có `EditSongTagsDialog` + `SongDetailsScreen` (`edit_song_tags_dialog.dart:9`) | **50%** | Tận dụng UI, bổ sung ghi tag xuống file + giữ override | Native `TagLib` / `jaudiotagger` (Android) hoặc `audiotags` | Tốn I/O nhẹ lúc bấm Save; APK +0.5–1.5 MB; pin thấp | **Scoped Storage Android 11+**: cần `MediaStore.createWriteRequest` để sửa file ngoài app | Cao | Trung bình | **P2** |
| 11 | Folder Watcher | Chưa có watcher (`getScannedFolders` chỉ đọc path DB) | **10%** | Xây mới bằng `ContentObserver` + `WorkManager` nhẹ | Không (Android `ContentObserver` / `MediaStore` version) | Tránh chạy nền hao pin; APK +<40 KB; pin thấp nếu chỉ check khi mở app | Android 12–15 siết background service & `MANAGE_EXTERNAL_STORAGE` | Trung bình | Trung bình | **P3** |
| 12 | Import/Export Playlist | Chưa có M3U/PLS (chỉ có backup JSON toàn cục) | **0%** | Xây mới parser/writer `.m3u8`/`.pls` | Không (`file_picker`, `share_plus` đã có) | Nhẹ; APK +0 KB; pin thấp | Đường dẫn `/storage/...` vs `content://` khi import từ app khác | Thấp | Trung bình | **P3** |
| 13 | Duplicate Detection | Có `SongRepository.deduplicateSongs` (`song_repository.dart:200`) | **45%** | Tận dụng & sửa logic gộp stats, fingerprint, FK | Không | Nhẹ (chạy trong Isolate/SQL); APK +0 KB; pin thấp | Trùng giữa `content://` và `/storage/...` trên Android 10+ | Trung bình | Cao | **P1** |

### Chi tiết đánh giá từng hạng mục (Nhóm 2)

#### 8. Smart Playlist
- **Tồn tại & Bằng chứng:** `SmartPlaylistRepository` (`lib/repositories/smart_playlist_repository.dart:6-100`) đã cung cấp 5 danh sách: `Top 25 Most Played`, `Recently Added`, `Forgotten Gems`, `Favorites Mix`, `Long Tracks (5+ min)`.
- **Mức độ hoàn thiện (65%):** Logic hoạt động tốt cho bộ lọc cố định, nhưng `getSmartPlaylists()` gọi `_songRepository.getAllSongs()` (`36`) nạp **toàn bộ thư viện vào RAM** rồi mới sort/filter bằng Dart; chưa hỗ trợ rule tùy chỉnh (ví dụ: theo genre, năm phát hành, chưa nghe trong X ngày) và chưa tự động bỏ bài `duration == 0` / stream lỗi.
- **Tận dụng vs Xây mới:** Tận dụng `SmartPlaylistRepository` và UI từ `PlaylistsScreen`; chuyển sang query SQL (`WHERE` + `ORDER BY` + `LIMIT`) trực tiếp trên Drift và thêm bảng `smart_playlist_rules` nếu mở custom rules.
- **Dependency bổ sung:** Không.
- **Ảnh hưởng hiệu năng / APK / Pin:** Giảm đáng kể tiêu thụ RAM và CPU khi thư viện >5,000 bài; APK +0 KB; pin tốt hơn.
- **Rủi ro tương thích Android:** Không có.
- **Mức độ phức tạp:** Trung bình.
- **Giá trị thực tế:** Cao.
- **Phân loại ưu tiên:** **P2**.

#### 9. Listening History & Statistics
- **Tồn tại & Bằng chứng:** Có `HistoryScreen` (`lib/screens/history/history_screen.dart:15-148`), `StatisticsScreen` (`lib/screens/statistics/statistics_screen.dart:11-143`), `HistoryRepository` (`lib/repositories/history_repository.dart:25-190`), `detailedStatisticsProvider` (`lib/providers/advanced_features_provider.dart:134-182`), và `PlaybackTracker` (`lib/core/services/audio/playback_tracker.dart:14-128`).
- **Mức độ hoàn thiện (65%):** Đã chạy được lọc `Today`/`This Week`/`This Month`/`All Time` và top bài/nghệ sĩ/album, nhưng tồn tại nhiều lỗ hổng:
  1. `HistoryRepository.getTotalListeningTimeMs()` (`171-180`) tính `playCount * duration` — sai lệch nếu người dùng nghe 10 giây rồi skip (`PlaybackTracker` ghi `playCount++` ngay lúc vừa `isPlaying` ở `53-57`!).
  2. `getRecentlyPlayedSongs` (`55-74`) lấy `LIMIT 20` *trước khi* khử trùng `songId` và lọc orphan, làm thiếu item hiển thị.
  3. `RecentlyPlayedHistory` thiếu index trên `played_at`/`song_id` và phình to vô hạn theo thời gian.
  4. Chưa phân tích chuỗi ngày nghe (streak), biểu đồ theo giờ/ngày, và chưa theo dõi thời lượng nghe thực tế (`listenedMs`).
- **Tận dụng vs Xây mới:** Tận dụng toàn bộ màn hình & repository hiện có; chỉnh ngưỡng ghi nhận `playCount` (ví dụ nghe >=30s hoặc >=50% bài), ghi `listenedMs`, thêm index + pruning.
- **Dependency bổ sung:** Không bắt buộc (có thể dùng `CustomPainter` cho chart nhẹ, hoặc `fl_chart`).
- **Ảnh hưởng hiệu năng / APK / Pin:** Index + SQL `SUM()` thay cho `select(musicSongs).get()` giúp nhanh hơn nhiều; APK +0 KB (nếu tự vẽ).
- **Rủi ro tương thích Android:** Không.
- **Mức độ phức tạp:** Trung bình.
- **Giá trị thực tế:** Cao.
- **Phân loại ưu tiên:** **P2**.

#### 10. Metadata Editor
- **Tồn tại & Bằng chứng:** Có `showEditSongTagsDialog` (`lib/widgets/edit_song_tags_dialog.dart:9-135`), gọi từ `SongDetailsScreen` (`lib/screens/song_details/song_details_screen.dart:112-126`) và lưu qua `SongRepository.updateSongMetadata` (`lib/repositories/song_repository.dart:234-256`).
- **Mức độ hoàn thiện (50%):** UI chỉnh `Title`, `Artist`, `Album`, `Genre`, `Year`, `Track #` mượt mà nhưng **chỉ sửa trong SQLite**. Hậu quả: kết hợp với bug `InsertMode.insertOrReplace` ở `upsertSongs`, mọi chỉnh sửa bị mất sạch khi rescan, và file gốc trên máy không đổi tag; cũng chưa hỗ trợ sửa `Artwork`, `Album Artist` riêng, `Disc #`.
- **Tận dụng vs Xây mới:** Giữ nguyên UI dialog (tinh chỉnh thêm trường artwork/disc); viết phần native Android tag writer (ví dụ `jaudiotagger`) hoặc giữ cờ `isMetadataEdited` trong SQLite để rescan không ghi đè.
- **Dependency bổ sung:** Native `jaudiotagger` (Android) hoặc package Dart hỗ trợ ghi ID3/Vorbis/MP4.
- **Ảnh hưởng hiệu năng / APK / Pin:** Ghi lại file audio lớn (FLAC) tốn I/O đĩa khi bấm Save; APK tăng ~0.5–1.5 MB nếu nhúng `jaudiotagger`; pin thấp.
- **Rủi ro tương thích Android:** **Cao trên Android 11+ (API 30+)** — Scoped Storage cấm app ghi trực tiếp lên file media ngoài thư mục app nếu không xin `MediaStore.createWriteRequest()` (`IntentSender`) từ người dùng cho từng file.
- **Mức độ phức tạp:** Cao.
- **Giá trị thực tế:** Trung bình (trước mắt sửa bug `upsertSongs` ở `P0 #29` để không mất edit trong DB đã giải quyết 80% bức xúc).
- **Phân loại ưu tiên:** **P2**.

#### 11. Folder Watcher
- **Tồn tại & Bằng chứng:** Chưa có watcher. Hiện chỉ có quét thủ công (`MusicLibraryService.scanDevice`, `music_library_service.dart:75-150`) và liệt kê thư mục từ DB (`SettingsRepository.getScannedFolders`, `settings_repository.dart:349-371` — hiện còn lỗi tính cả `ytm://`, `content://`, `http(s)://` làm folder).
- **Mức độ hoàn thiện (10%):** Mới chỉ có scan thủ công và màn hình xem danh sách thư mục bị lẫn URI.
- **Tận dụng vs Xây mới:** Sửa `getScannedFolders` lọc bỏ URI remote, và xây mới cơ chế phát hiện thay đổi nhẹ bằng kiểm tra `MediaStore.getVersion(context)` / `MediaStore.Audio.Media.DATE_MODIFIED` khi app `resumed` (hoặc `ContentObserver` khi app foreground), kèm danh sách whitelist/blacklist thư mục quét (bỏ qua file ghi âm/ringtone ngắn <15s).
- **Dependency bổ sung:** Không cần plugin ngoài.
- **Ảnh hưởng hiệu năng / APK / Pin:** Nếu dùng `MediaStore.getVersion()` check delta lúc mở app thì hầu như 0 tốn pin; ngược lại `Directory.watch` nền liên tục trên nhiều folder sẽ hao pin và dễ bị OS kill.
- **Rủi ro tương thích Android:** Android 12–15+ hạn chế background file observer; `MediaStore` delta sync lúc app foreground là phương án an toàn nhất.
- **Mức độ phức tạp:** Trung bình.
- **Giá trị thực tế:** Trung bình.
- **Phân loại ưu tiên:** **P3**.

#### 12. Import/Export Playlist
- **Tồn tại & Bằng chứng:** Chưa có import/export chuẩn playlist `.m3u` / `.m3u8` / `.pls`. Hiện `BackupService` (`lib/core/services/backup/backup_service.dart:28-98`) chỉ export/import JSON độc quyền toàn thư viện.
- **Mức độ hoàn thiện (0%):** Chưa hỗ trợ định dạng playlist mở.
- **Tận dụng vs Xây mới:** Tận dụng `PlaylistRepository` (`lib/repositories/playlist_repository.dart:21-100`), `file_picker` (`^12.2.0`) và `share_plus` (`^13.3.0`) đã có sẵn trong `pubspec.yaml:43,46`; viết bộ parser/serializer `.m3u8` chuẩn `#EXTM3U` + `#EXTINF` (map theo `filePath` hoặc fallback theo `fileName` + `title - artist`).
- **Dependency bổ sung:** Không.
- **Ảnh hưởng hiệu năng / APK / Pin:** Rất nhẹ; APK +0 KB; pin không đáng kể.
- **Rủi ro tương thích Android:** File `.m3u` từ máy khác có đường dẫn khác mount point (`/sdcard/` vs `/storage/emulated/0/`) hoặc `content://` URI → cần fuzzy match theo tên file/title để không import rỗng.
- **Mức độ phức tạp:** Thấp.
- **Giá trị thực tế:** Trung bình.
- **Phân loại ưu tiên:** **P3**.

#### 13. Duplicate Detection
- **Tồn tại & Bằng chứng:** Có `SongRepository.deduplicateSongs()` (`lib/repositories/song_repository.dart:200-232`) được gọi từ `SettingsScreen._deduplicateSongs` (`settings_screen.dart:673-676`).
- **Mức độ hoàn thiện (45%):** Hiện chỉ kiểm tra trùng chuỗi `filePath.trim().toLowerCase()`, dẫn đến nhiều lỗi:
  1. Bỏ sót bản trùng giữa `content://media/...` và `/storage/emulated/0/...` trỏ cùng 1 bài, hoặc 2 file trùng nội dung khác thư mục (tùy chọn so khớp `title + artist + duration + fileSize`).
  2. Không cộng dồn `playCount` từ bản bị xóa sang bản giữ lại, thậm chí bản `playCount` thấp hơn nhưng `isFavorite == true` lại ghi đè làm mất `playCount` cao hơn (`212`).
  3. Xóa bản trùng nhưng không cập nhật/dọn `PlaylistEntries`, `RecentlyPlayedHistory`, `PlaybackPositions` (gây mất bài trong playlist và để lại orphan).
- **Tận dụng vs Xây mới:** Tận dụng `SongRepository.deduplicateSongs()` và UI xác nhận ở `SettingsScreen`; nâng cấp thành màn hình preview nhóm bài trùng, gộp `playCount`/`isFavorite`/`playlist_entries` trong một SQL transaction và thêm `UNIQUE(file_path)` (chuẩn hóa) cho local tracks.
- **Dependency bổ sung:** Không.
- **Ảnh hưởng hiệu năng / APK / Pin:** Tốn CPU nhẹ khi nhóm theo key; APK +0 KB; pin thấp.
- **Rủi ro tương thích Android:** Cần phân biệt chuẩn đường dẫn `content://` từ Android 10+ so với đường dẫn thật để tránh xóa nhầm hoặc bỏ sót.
- **Mức độ phức tạp:** Trung bình.
- **Giá trị thực tế:** Cao.
- **Phân loại ưu tiên:** **P1**.

---

## 4. Nhóm 3: User Experience (6 hạng mục)

### Bảng tổng hợp Nhóm 3

| # | Hạng mục | Tồn tại? | Hoàn thiện | Hướng triển khai | Dependency bổ sung | Hiệu năng / APK / Pin | Rủi ro Android | Độ phức tạp | Giá trị UX | Ưu tiên |
|---:|---|---|---:|---|---|---|---|---|---|---|
| 14 | Dynamic Theme từ album artwork | Có trong `PlayerScreen` (`player_screen.dart:61-116`) | **70%** | Tận dụng & thêm LRU cache + giảm rebuild | Không (`ColorScheme.fromImageProvider` built-in) | Giảm decode ảnh lặp lại nếu cache theo path; APK +0 KB; pin tốt hơn | Không | Thấp | Cao | **P2** |
| 15 | Artwork Transition | Có `AnimatedArtworkSwitcher` (`artwork_image.dart:163-235`) | **65%** | Tận dụng & sửa double-fade + carryover bug | Không | Giảm double-fade và lag chuyển bài; APK +0 KB; pin tốt hơn | Không | Thấp | Cao | **P1** |
| 16 | Mini Player to Full Player Transition | Có `AppRouter.buildPlayerPage` + `Hero` (`mini_player.dart:132`) | **55%** | Tận dụng & **vá khẩn cấp crash trùng Hero tag** | Không | Loại bỏ crash Flutter + bỏ double `AnimatedSwitcher`; APK +0 KB; pin trung tính | Không | Thấp | Rất cao | **P0** |
| 17 | Gesture Controls | Có swipe ngang + swipe lên MiniPlayer (`player_screen.dart:139, 493`) | **50%** | Tận dụng & bổ sung swipe xuống đóng, seek drag-buffer | Không | Giảm spam `seek()` lên ExoPlayer khi kéo slider; APK +0 KB; pin tốt hơn | Xung đột gesture back Android 14+ (predictive back) nếu đặt ở mép màn hình | Thấp | Cao | **P2** |
| 18 | Skeleton Loading | Có `ShimmerSkeleton` (`loading_skeletons.dart:3-190`) | **65%** | Tận dụng, thay spinner còn sót & hỗ trợ `reduceMotion` | Không | Tắt `ShaderMask` repeat khi `reduceMotion` giúp tiết kiệm GPU; APK +0 KB | Không | Thấp | Trung bình | **P2** |
| 19 | Empty State & Error State | Có `EmptyStateView` & `ErrorStateView` (`empty_state_view.dart`, `error_state_view.dart`) | **70%** | Tận dụng, nối báo lỗi playback/YTM 401 ra ngoài `PlayerScreen` | Không | APK +0 KB; pin trung tính | Không | Thấp | Rất cao | **P1** |

### Chi tiết đánh giá từng hạng mục (Nhóm 3)

#### 14. Dynamic Theme từ album artwork
- **Tồn tại & Bằng chứng:** `PlayerScreen._updateDynamicAccent` (`lib/screens/player/player_screen.dart:61-116`) dùng `ColorScheme.fromImageProvider` trích xuất `_dynamicAccent` và `_dominantBackdropColor`.
- **Mức độ hoàn thiện (70%):** Hoạt động đẹp bên trong `PlayerScreen`, nhưng: (1) `PlayerScreen.build` (`249-253`) đặt lịch `addPostFrameCallback` ở mọi lần rebuild thay vì chỉ khi `artworkPath` đổi; (2) không có cache LRU theo `artworkPath` nên tua qua lại giữa 2 bài vẫn tính lại palette; (3) chưa đồng bộ màu sắc sang `MiniPlayer` (hoặc tùy chọn theme toàn app).
- **Tận dụng vs Xây mới:** Tận dụng `ColorScheme.fromImageProvider` và logic lerp màu hiện có; bọc thành Riverpod provider có LRU cache (ví dụ 20–30 entry) và dùng `ResizeImage(..., width: 64, height: 64)` khi trích xuất màu để tiết kiệm CPU.
- **Dependency bổ sung:** Không.
- **Ảnh hưởng hiệu năng / APK / Pin:** Thu nhỏ ảnh xuống 64×64 trước khi chạy quantizer + cache giúp nhanh hơn đáng kể; APK +0 KB; pin cải thiện.
- **Rủi ro tương thích Android:** Không.
- **Mức độ phức tạp:** Thấp.
- **Giá trị thực tế:** Cao.
- **Phân loại ưu tiên:** **P2**.

#### 15. Artwork Transition
- **Tồn tại & Bằng chứng:** Có `AnimatedArtworkSwitcher` (`lib/widgets/artwork_image.dart:163-235`) và `ArtworkImage` (`10-159`).
- **Mức độ hoàn thiện (65%):** Đã có fade + scale mượt khi đổi bài, nhưng mắc 3 vấn đề:
  1. `AnimatedArtworkSwitcher` gán `ValueKey` mới mỗi lần đổi bài (`200-202`), làm vô hiệu hóa `Image.gaplessPlayback: true` (`58, 78`); với ảnh chưa cache, `ArtworkImage._buildFrameWithFade` (`114-136`) hiện placeholder trong pha crossfade của `AnimatedSwitcher` rồi lại chạy thêm một lần fade 220ms nữa (**double-fade**).
  2. Không đọc `appearance.reduceMotion` (chỉ đọc `MediaQuery.disableAnimationsOf(context)` tại `38, 195`).
  3. Khi đổi bài trên `PlayerScreen`, bug carryover vị trí từ `AudioPlayerService._loadIndex` (`846-853`) sang `SmoothPlaybackPositionScope` (`smooth_playback_position.dart:313-331`) làm lyrics nhảy thoáng qua vị trí bài cũ.
- **Tận dụng vs Xây mới:** Tận dụng `AnimatedArtworkSwitcher` + `ArtworkImage`; sửa logic key/fade để chỉ fade 1 lớp và nối `appearance.reduceMotion`.
- **Dependency bổ sung:** Không.
- **Ảnh hưởng hiệu năng / APK / Pin:** Giảm số lần composite opacity chồng nhau; APK +0 KB.
- **Rủi ro tương thích Android:** Không.
- **Mức độ phức tạp:** Thấp.
- **Giá trị thực tế:** Cao.
- **Phân loại ưu tiên:** **P1**.

#### 16. Mini Player to Full Player Transition
- **Tồn tại & Bằng chứng:** `AppRouter.buildPlayerPage` (`lib/core/routes/app_router.dart:78-123`), `AppShell` (`app_router.dart:419-435`), `MiniPlayer` (`lib/widgets/mini_player.dart:15-61, 132`), `SongListTile` (`lib/widgets/song_list_tile.dart:35`), `PlayerScreen` (`player_screen.dart:433`).
- **Mức độ hoàn thiện (55%):** Dù hiệu ứng slide/scale nhìn đẹp, hiện có **BUG CRASH NGHIÊM TRỌNG**:
  1. Cả `SongListTile` (`song_list_tile.dart:35`) và `MiniPlayer` (`mini_player.dart:132`) đều khai báo `Hero(tag: 'artwork-${song.id}')`. Khi người dùng ở `SearchScreen` hoặc `FavoritesScreen` (nằm trong `AppShell` có `MiniPlayer` luôn hiển thị) và bấm mở `PlayerScreen` khi bài đang phát cũng nằm trong danh sách đó, Flutter ném exception **Duplicate Hero tag**!
  2. `AppShell` (`app_router.dart:419-435`) và `MiniPlayer` (`mini_player.dart:25-60`) lồng **2 `AnimatedSwitcher`** vào nhau, khiến transition lần đầu xuất hiện bị nuốt mất pha fade/slide bên trong; trong khi `PlaylistDetailScreen` (`playlist_detail_screen.dart:909-915`) lại render thẳng `MiniPlayer()` không qua transition exit.
  3. Cả `AppRouter` lẫn `MiniPlayer` đều **bỏ qua `appearance.reduceMotion`**.
- **Tận dụng vs Xây mới:** Tận dụng `AppRouter.buildPlayerPage` & `MiniPlayer`; tách Hero tag theo nguồn (`mini-artwork-${song.id}` hoặc chỉ gắn `Hero` cho `MiniPlayer` → `PlayerScreen`, bỏ `Hero` trên `SongListTile`), bỏ `AnimatedSwitcher` dư thừa, và nối `AppMotion.shouldReduceMotion`.
- **Dependency bổ sung:** Không.
- **Ảnh hưởng hiệu năng / APK / Pin:** Loại bỏ crash & giảm animation dư thừa; APK +0 KB.
- **Rủi ro tương thích Android:** Không.
- **Mức độ phức tạp:** Thấp.
- **Giá trị thực tế:** Rất cao (tránh crash trực tiếp trong luồng nghe nhạc phổ biến nhất).
- **Phân loại ưu tiên:** **P0**.

#### 17. Gesture Controls
- **Tồn tại & Bằng chứng:** `MiniPlayer` hỗ trợ vuốt ngang Next/Prev và vuốt lên mở Player (`mini_player.dart:95-112`); `PlayerScreen` hỗ trợ vuốt ngang trên hero artwork / track pill / driving mode (`player_screen.dart:139-152, 493, 542, 1153`); `PlayerProgressBar` dùng `Slider` (`player_screen.dart:1837-1842`).
- **Mức độ hoàn thiện (50%):** Còn thiếu các cử chỉ chuẩn của music player hiện đại và có vấn đề UX khi tua:
  1. `PlayerScreen` chưa hỗ trợ **vuốt xuống để thu gọn về MiniPlayer** (phải bấm nút back/chevron trên cùng).
  2. Chưa có **double-tap tua ±10s** hoặc nhấn giữ điều khiển nhanh.
  3. `PlayerProgressBar` gọi `playerSvc.seek(...)` ở **mỗi frame `onChanged`** (`1840-1841`) thay vì giữ vị trí kéo cục bộ và chỉ `seek` tại `onChangeEnd`, gây giật thumb (rubber-banding) và flood ExoPlayer seek.
- **Tận dụng vs Xây mới:** Tận dụng `GestureDetector` và `PlayerProgressBar` hiện tại; thêm local `_dragValue` cho `Slider` và `onVerticalDragEnd` đóng `PlayerScreen` (khi ở Tab 0).
- **Dependency bổ sung:** Không.
- **Ảnh hưởng hiệu năng / APK / Pin:** Giảm hàng chục lệnh `seek()` thừa tới ExoPlayer khi kéo thanh tiến trình; APK +0 KB; pin tốt hơn.
- **Rủi ro tương thích Android:** Tránh đặt gesture vuốt ngang sát mép màn hình để không đụng Back Gesture hệ thống trên Android 10–15+.
- **Mức độ phức tạp:** Thấp.
- **Giá trị thực tế:** Cao.
- **Phân loại ưu tiên:** **P2**.

#### 18. Skeleton Loading
- **Tồn tại & Bằng chứng:** `ShimmerSkeleton`, `SkeletonBox`, `SongListTileSkeleton`, `SongListSkeleton`, `CardGridSkeleton` (`lib/widgets/loading_skeletons.dart:3-190`) đã được dùng ở `HomeScreen`, `LibraryScreen`, `HistoryScreen`, `SearchScreen`, `PlaylistsScreen`, `FavoritesScreen`.
- **Mức độ hoàn thiện (65%):** Nền tảng tốt, nhưng: (1) `StatisticsScreen` (`44`), `SongDetailsScreen` (`87`), `PlayerLyricsTab` (`115`) vẫn dùng `CircularProgressIndicator`; (2) `ShimmerSkeleton` (`15-61`) chạy `AnimationController.repeat()` và `ShaderMask` **mà không kiểm tra `appearance.reduceMotion` hay `MediaQuery.disableAnimationsOf`** — vi phạm lời hứa Accessibility trong Settings.
- **Tận dụng vs Xây mới:** Tận dụng `loading_skeletons.dart`; thêm nhánh tĩnh (không `ShaderMask` / không repeat) khi `reduceMotion == true`, và thay nốt spinner ở 3 màn hình còn lại.
- **Dependency bổ sung:** Không.
- **Ảnh hưởng hiệu năng / APK / Pin:** Ngừng `ShaderMask` animated khi `reduceMotion` bật giúp giảm GPU fill rate; APK +0 KB.
- **Rủi ro tương thích Android:** Không.
- **Mức độ phức tạp:** Thấp.
- **Giá trị thực tế:** Trung bình.
- **Phân loại ưu tiên:** **P2**.

#### 19. Empty State & Error State
- **Tồn tại & Bằng chứng:** Có `EmptyStateView` với 6 factory chuẩn (`library`, `favorites`, `playlists`, `search`, `history`, `lyrics` tại `lib/widgets/empty_state_view.dart:24-96`) và `ErrorStateView` (`lib/widgets/error_state_view.dart:4-86`).
- **Mức độ hoàn thiện (70%):** Hai widget tái sử dụng thiết kế tốt, nhưng **kết nối thực tế ở cấp luồng dữ liệu bị đứt gãy**:
  1. Chỉ duy nhất `PlayerScreen` (`player_screen.dart:232-241`) lắng nghe `PlayerStateModel.lastError`. Khi bấm phát bài bị xóa/hỏng hoặc `ytm://` lỗi từ `HomeScreen`, `LibraryScreen`, `SearchScreen`, `MiniPlayer`, lỗi bị im lặng hoàn toàn.
  2. `YouTubeInnerTubeService._post` (`youtube_innertube_service.dart:99-105`) đánh dấu `isAuthExpired: true` khi gặp HTTP 401/403, nhưng **không caller nào bắt** (`online_music_provider.dart:109-126, 202, 224` và `youtube_backend.dart:216` nuốt lỗi `catch (_) {}`), khiến UI hiện danh sách rỗng hoặc giả như vẫn đang đăng nhập.
  3. `LibraryScreen` khi bị từ chối quyền vĩnh viễn (`isPermanentlyDenied`) chưa có nút "Mở Cài đặt" như `SettingsScreen:792`.
  4. `EmptyStateView` (`102-115`) luôn chạy `TweenAnimationBuilder` mà không check `reduceMotion`.
- **Tận dụng vs Xây mới:** Giữ nguyên `EmptyStateView` & `ErrorStateView`; đặt listener `lastError` + auth-expired banner tại `AppShell` (`app_router.dart`), sửa `EmptyStateView` hỗ trợ `reduceMotion`.
- **Dependency bổ sung:** Không.
- **Ảnh hưởng hiệu năng / APK / Pin:** Không đáng kể; APK +0 KB.
- **Rủi ro tương thích Android:** Cải thiện trải nghiệm xin quyền `READ_MEDIA_AUDIO` trên Android 13–15+ khi user lỡ chọn "Don't ask again".
- **Mức độ phức tạp:** Thấp.
- **Giá trị thực tế:** Rất cao.
- **Phân loại ưu tiên:** **P1**.

---

## 5. Nhóm 4: Performance (6 hạng mục)

### Bảng tổng hợp Nhóm 4

| # | Hạng mục | Tồn tại? | Hoàn thiện | Hướng triển khai | Dependency bổ sung | Hiệu năng / APK / Pin | Rủi ro Android | Độ phức tạp | Giá trị UX | Ưu tiên |
|---:|---|---|---:|---|---|---|---|---|---|---|
| 20 | Lazy Loading | Dùng `ListView.builder` ở vài nơi, nhưng **`LibraryScreen` dùng `Column`!** | **35%** | Tận dụng Drift pagination + đổi sang `SliverList.builder` | Không | Giảm giật/freeze UI khi >1,000–5,000 bài; APK +0 KB; pin tốt hơn | Máy RAM 3–4 GB dễ OOM/ANR nếu build 5,000 tile một lúc | Trung bình | Rất cao | **P1** |
| 21 | Image Caching | Có `imageCache` cap (`main.dart:11`) + `ArtworkImage` downsample | **75%** | Tận dụng `ArtworkImage`, sửa chỗ bỏ sót + disk cache YTM | Không (hoặc `cached_network_image` nếu muốn disk cache có TTL) | Giảm decode lặp ảnh mạng & RAM bitmap; APK +0–0.3 MB; pin tốt hơn | Không | Thấp | Cao | **P1** |
| 22 | Database Query Optimization | Có WAL + 8 index (`app_database.dart:126-142`) | **45%** | Tận dụng WAL & Drift; vá FK, index bảng phụ, SQL agg, transactions | Không | Tăng tốc truy vấn lớn gấp nhiều lần, hết lỗi orphan; APK +0 KB; pin tốt hơn | Tránh lỗi lock/race trên SQLite | Trung bình | Rất cao | **P0** |
| 23 | Memory Management | Có cap `imageCache` 80 MB, nhưng scan sync & kéo full table vào RAM | **50%** | Chuyển I/O sang Isolate, giảm nhân bản `List<Song>`, tách rebuild `PlayerScreen` | Không | Giảm đỉnh RAM & tránh UI freeze khi scan/scroll; APK +0 KB; pin tốt hơn | Tránh LowMemoryKiller trên Android cấu hình thấp | Trung bình | Cao | **P1** |
| 24 | Battery Optimization | Có `PlaybackTracker` 5s, nhưng nhiều `BackdropFilter` chồng & blur per-line | **45%** | Tối ưu GPU `saveLayer`, cache `resolveWordsForRange`, dừng ticker khi ẩn | Không | Giảm GPU/CPU liên tục khi phát nhạc + xem lyrics; APK +0 KB; **giảm hao pin & nóng máy** | GPU Adreno/Mali tầm trung dễ drop frame với multi-`BackdropFilter` | Trung bình | Cao | **P2** |
| 25 | Background Task Optimization | Có `JustAudioBackground` & `AudioService` manifest | **40%** | Chuyển sang native playlist `AudioSource`, thêm `POST_NOTIFICATIONS` & dọn race | Không | Sửa Next/Prev lockscreen/BT, tránh leak socket proxy; APK +0 KB; pin ổn định hơn | **Android 13+ `POST_NOTIFICATIONS`**, Android 14+ foreground service mediaPlayback | Cao | Rất cao | **P0** |

### Chi tiết đánh giá từng hạng mục (Nhóm 4)

#### 20. Lazy Loading
- **Tồn tại & Bằng chứng:** Một số màn hình (`HistoryScreen:80`, `LibraryScreen._buildFollowedArtistsSection:661`) có dùng `ListView.builder`/`ListView.separated`, nhưng **tại tab chính của `LibraryScreen`** (`lib/screens/library/library_screen.dart:912-925, 948-1006, 1037-1051`), toàn bộ danh sách Artists, Albums và **tất cả Songs (`_buildSongsFilterView`)** đều được render bằng **`Column(children: [...])`** không có virtualization! Ngoài ra `SongRepository.getAllSongs()` (`song_repository.dart:13-21`) và `librarySongsProvider` (`music_library_provider.dart:6-9`) luôn tải 100% bảng `music_songs` lên một lượt.
- **Mức độ hoàn thiện (35%):** Hoạt động được với vài trăm bài, nhưng sẽ khựng/đơ frame nghiêm trọng khi thư viện đạt 3,000–10,000+ bài.
- **Tận dụng vs Xây mới:** Tận dụng `CustomScrollView` + `SliverList.builder` / `SliverGrid.builder` và bổ sung `limit`/`offset` (keyset pagination) vào `SongRepository`/`AlbumRepository`/`ArtistRepository`.
- **Dependency bổ sung:** Không.
- **Ảnh hưởng hiệu năng / APK / Pin:** Giảm số widget tree node từ $O(N)$ xuống $O(1)$ theo viewport (~10–15 item); APK +0 KB; pin tốt hơn rõ rệt khi cuộn thư viện.
- **Rủi ro tương thích Android:** Máy Android tầm trung (RAM 3–4 GB) sẽ không bị spike memory lúc mở tab Songs.
- **Mức độ phức tạp:** Trung bình.
- **Giá trị thực tế:** Rất cao.
- **Phân loại ưu tiên:** **P1**.

#### 21. Image Caching
- **Tồn tại & Bằng chứng:** `main.dart:11-12` giới hạn `PaintingBinding.instance.imageCache` ở `250` ảnh / `80 MB`; `ArtworkImage` (`lib/widgets/artwork_image.dart:41-46, 59-60, 79-80`) downsample ảnh bằng `cacheWidth`/`cacheHeight` (`64..1024 px`).
- **Mức độ hoàn thiện (75%):** Phần lõi đã làm rất tốt (`ArtworkImage`), chỉ còn vài điểm lọt lưới:
  1. `SearchScreen` (`search_screen.dart:602`) dùng `FileImage(File(artist.artworkPath!))` trực tiếp trong `CircleAvatar` không resize.
  2. `PlayerScreen._upgradeArtworkUrl` (`player_screen.dart:41-53`) luôn nâng URL YouTube lên `=w1200-h1200-l90-rj`, trong khi `ArtworkImage` lại clamp ở `320 * dpr` (960px trên 3x), gây tải ảnh lớn hơn mức cần thiết.
  3. Ảnh mạng YouTube chỉ cache trên RAM (`ImageCache`), mất sạch khi tắt app hoặc offline; trong khi `SettingsRepository.clearArtworkCache()` (`settings_repository.dart:415-428`) chỉ quét xóa `.jpg`/`.png` ở `getTemporaryDirectory()`.
- **Tận dụng vs Xây mới:** Tận dụng `ArtworkImage`; thay `SearchScreen:602` bằng `ArtworkImage` hoặc `ResizeImage`; bổ sung disk cache có giới hạn dung lượng (ví dụ 100 MB LRU) cho ảnh thumbnail mạng để dùng offline.
- **Dependency bổ sung:** Không bắt buộc (có thể thêm disk cache nhẹ hoặc `flutter_cache_manager`).
- **Ảnh hưởng hiệu năng / APK / Pin:** Tiết kiệm dữ liệu di động và giảm giải mã ảnh mạng lặp lại; APK +0–0.3 MB; pin tốt hơn.
- **Rủi ro tương thích Android:** Kiểm soát kích thước disk cache để không phình bộ nhớ máy.
- **Mức độ phức tạp:** Thấp.
- **Giá trị thực tế:** Cao.
- **Phân loại ưu tiên:** **P1**.

#### 22. Database Query Optimization
- **Tồn tại & Bằng chứng:** `AppDatabase` (`lib/core/services/database/app_database.dart:10-150`) đã bật `PRAGMA journal_mode = WAL`, `synchronous = NORMAL`, `foreign_keys = ON` và 8 index trên `MusicSongs`. Tuy nhiên:
  1. `PlaylistEntries`, `RecentlyPlayedHistory`, `PlaybackPositions` (`72-100`) **không có khóa ngoại (`ON DELETE CASCADE`)** và `RecentlyPlayedHistory` **không có bất kỳ index nào** (`played_at`, `song_id`).
  2. `AlbumRepository.getAlbums()` (`album_repository.dart:40`), `ArtistRepository.getArtists()` (`artist_repository.dart:41`), `SmartPlaylistRepository.getSmartPlaylists()` (`smart_playlist_repository.dart:36`), `HistoryRepository.getTotalListeningTimeMs()` (`history_repository.dart:172`), `detailedStatisticsProvider` (`advanced_features_provider.dart:141`) đều đọc **full table `music_songs`** về Dart xử lý thay vì SQL `GROUP BY` / `SUM` / `ORDER BY`.
  3. `AlbumRepository.getAlbumDetails` / `ArtistRepository.getArtistDetails` lệch key trim; `searchSongs`/`searchAlbums`/`searchArtists` không escape `%` và `_` trong `LIKE` (`song_repository.dart:120`, `album_repository.dart:78`).
  4. `PlaybackTracker._recordSongPlayed`, `PlaylistRepository.addSongToPlaylist`, `FavoritesRepository.toggleFavorite` thực hiện đọc-sửa-ghi ngoài transaction.
  5. `HistoryRepository.getRecentlyPlayedSongs` (`55-74`) và `PlaybackPositionRepository.getRecentlyPlayedWithPositions` (`playback_position_repository.dart:48-79`) dùng `.limit()` **trước khi** deduplicate / join `musicSongs`.
- **Mức độ hoàn thiện (45%):** Có WAL nền tốt, nhưng thiếu quan hệ FK, thiếu index bảng lịch sử, và chưa đẩy aggregation xuống SQL.
- **Tận dụng vs Xây mới:** Tận dụng `AppDatabase` + Drift; bổ sung migration v3 sửa FK/index, viết lại các hàm thống kê/album/artist bằng SQL `selectOnly`/`GROUP BY` và bọc transaction cho các thao tác nhiều bước.
- **Dependency bổ sung:** Không (chạy `build_runner` cập nhật `app_database.g.dart`).
- **Ảnh hưởng hiệu năng / APK / Pin:** Truy vấn tìm kiếm/lịch sử/album nhanh hơn rất nhiều trên thư viện >5,000 bài, hết dữ liệu rác; APK +0 KB; pin cải thiện.
- **Rủi ro tương thích Android:** Cần migration test kỹ để không làm mất dữ liệu bảng cũ khi tạo FK mới trong SQLite (`ALTER TABLE` tạo bảng tạm copy dữ liệu).
- **Mức độ phức tạp:** Trung bình.
- **Giá trị thực tế:** Rất cao (tránh hỏng toàn vẹn dữ liệu playlist/history).
- **Phân loại ưu tiên:** **P0**.

#### 23. Memory Management
- **Tồn tại & Bằng chứng:** Đã giới hạn `imageCache` (`main.dart:11-12`), dùng `.distinct()` ở `player_provider.dart` và `RepaintBoundary` ở `LyricsMotionEngine`. Tuy nhiên:
  1. `MusicLibraryService.scanDevice()` & `_mapNativeMediaStoreTracks` (`music_library_service.dart:127, 143, 212, 237`) chạy `File.existsSync()` / `lengthSync()` đồng bộ trên **main isolate** gây lag UI khi quét thư viện lớn.
  2. `PlayerScreen.build` (`player_screen.dart:215-225`) `ref.watch` cả `isPlayingProvider`, `shuffleModeProvider`, `repeatModeProvider` ở cấp root `build()`, khiến toàn bộ tree (gồm `ImageFiltered` blur và `ShaderMask`) rebuild mỗi lần bấm Play/Pause.
  3. `detailedStatisticsProvider` + `SmartPlaylistRepository` + `LibraryScreen` giữ nhiều bản copy `List<Song>` trong RAM cùng lúc.
  4. `YouTubeMusicService._ytClient` (`youtube_music_service.dart:69-70`) và `_probeClient` (`53`) không có lifecycle cleanup tập trung; `YouTubeStreamProxy._streams` cần giới hạn chặt dung lượng/entry khi stream dài.
- **Mức độ hoàn thiện (50%):** Có nền tảng giữ bộ nhớ ảnh tốt nhưng quản lý I/O scan, scope rebuild và bản sao dữ liệu thư viện còn lỏng lẻo.
- **Tận dụng vs Xây mới:** Đẩy kiểm tra file scan sang `Isolate.run`, cô lập `Consumer` cho nút Play/Shuffle/Repeat trong `PlayerScreen`, tránh giữ `List<Song>` trùng lặp giữa các provider.
- **Dependency bổ sung:** Không.
- **Ảnh hưởng hiệu năng / APK / Pin:** Giảm peak heap & GC pause; APK +0 KB; pin tốt hơn.
- **Rủi ro tương thích Android:** Giảm nguy cơ bị LMK (Low Memory Killer) bắn app khi chạy nền trên máy RAM thấp.
- **Mức độ phức tạp:** Trung bình.
- **Giá trị thực tế:** Cao.
- **Phân loại ưu tiên:** **P1**.

#### 24. Battery Optimization
- **Tồn tại & Bằng chứng:** `SmoothPlaybackPositionController` (`smooth_playback_position.dart:178-191`) đã biết dừng `Ticker` ngay khi pause/buffering, và `LyricsMotionEngine` cô lập `ValueListenableBuilder` vào 1 dòng active. Tuy nhiên còn nhiều điểm tiêu tốn GPU/CPU/I/O thừa:
  1. **Chồng lớp `BackdropFilter` `saveLayer`:** `AppShell` (`app_router.dart:416-447`) xếp 2 `GlassContainer` (`sigma: 16.0`) trên list cuộn; bên trong `MiniPlayer`, `_MiniPlayerProgressLine` (`mini_player.dart:359-371`) animate liên tục bên trong `BackdropFilter` mà không có `RepaintBoundary` tách riêng. `PlayerScreen` chồng tới 5–6 `ImageFiltered`/`BackdropFilter`/`ShaderMask` cùng lúc (`player_screen.dart:346, 418, 683, 885`, `player_lyrics_tab.dart:312`).
  2. **`LyricsMotionEngine` per-tick cost:** Mỗi tick 60fps trên dòng active đều gọi lại `line.resolveWordsForRange(lineEnd)` (chạy `RegExp` trong `lrc_parser.dart:73`) và tạo 2 `Shadow` blur bán kính tới 24px (`lyrics_motion_engine.dart:579, 670-684`); đồng thời bọc các dòng không active bằng `ImageFiltered(sigmaX: 0.6..2.0)` (`505-510`).
  3. `PlaybackTracker` chạy timer 5s ghi SQLite định kỳ (chưa tắt khi seek liên tục), và `AppDatabase.beforeOpen` (`app_database.dart:129`) chạy lại 8 lệnh `CREATE INDEX IF NOT EXISTS` mỗi lần mở app.
  4. `AudioVisualizerBars` (`audio_visualizer_bars.dart:22-91`) & `ShimmerSkeleton` chạy animation liên tục kể cả khi `reduceMotion` bật.
- **Mức độ hoàn thiện (45%):** Chưa được đo bằng Flutter DevTools thực tế (`NOT TESTED`), nhưng phân tích tĩnh cho thấy GPU overdraw và CPU ticker cost còn cao.
- **Tận dụng vs Xây mới:** Tối ưu cục bộ trong các widget sẵn có: thêm `RepaintBoundary` cho `_MiniPlayerProgressLine`, cache kết quả tách từ trong `LyricsMotionEngine` một lần theo `line`, giảm số `BackdropFilter` lồng nhau (dùng nền translucent tint thay thế ở các pill phụ), và tắt hoàn toàn blur/visualizer khi `reduceMotion` bật.
- **Dependency bổ sung:** Không.
- **Ảnh hưởng hiệu năng / APK / Pin:** Giảm mạnh GPU render time & nhiệt lượng máy; APK +0 KB; cải thiện trực tiếp thời lượng pin khi nghe nhạc có lời.
- **Rủi ro tương thích Android:** Rất hiệu quả trên các máy GPU Mali/Adreno tầm trung.
- **Mức độ phức tạp:** Trung bình.
- **Giá trị thực tế:** Cao.
- **Phân loại ưu tiên:** **P2**.

#### 25. Background Task Optimization
- **Tồn tại & Bằng chứng:** `AndroidManifest.xml:5,7-9,50-65` khai báo `WAKE_LOCK`, `FOREGROUND_SERVICE`, `FOREGROUND_SERVICE_MEDIA_PLAYBACK`, `AudioService`, `MediaButtonReceiver`; `MainActivity.kt:28` kế thừa `AudioServiceActivity`; `main.dart:14-18` khởi tạo `JustAudioBackground.init`.
- **Mức độ hoàn thiện (40%):** Nền tảng manifest đúng chuẩn, nhưng vận hành thực tế còn các lỗi nghiêm trọng:
  1. **Nút Next / Previous trên Notification, Lock Screen và Bluetooth bị liệt** vì `_loadIndex` chỉ nạp 1 `AudioSource.uri` (`audio_player_service.dart:797-803`) nên `just_audio_background` luôn thấy `hasNext == false, hasPrevious == false`.
  2. **Thiếu xin quyền runtime `POST_NOTIFICATIONS`** trên Android 13+: `settings_provider.dart:228` chỉ check trạng thái, không có chỗ nào gọi `Permission.notification.request()`.
  3. `enableNotification` (`settings_screen.dart:420-427`) là dead setting (không kiểm soát được notification).
  4. `AudioSession.interruptionEventStream` (`audio_player_service.dart:311-316`) không hỗ trợ `AudioInterruptionType.duck` (hạ âm lượng thay vì pause) và không tự resume sau cuộc gọi/âm báo ngắn (`!event.begin`).
  5. Race condition lúc khởi động `_init()` vs `playQueue()`, `_loadIndex` vs `clearQueue()` / `pause()`, thiếu `onError` trên các stream `just_audio`, và `YouTubeStreamProxy` thiếu timeout đọc chunk upstream (dễ treo socket nền).
- **Tận dụng vs Xây mới:** Tận dụng `just_audio_background` + `audio_session` sẵn có; sửa `AudioPlayerService` dùng playlist source hoặc custom handler/callback đồng bộ queue, thêm xử lý ducking/resume, request `POST_NOTIFICATIONS`, và sửa race/stream `onError`.
- **Dependency bổ sung:** Không.
- **Ảnh hưởng hiệu năng / APK / Pin:** Hết treo socket ngầm và tránh wake-up vô ích; APK +0 KB; ổn định pin nền.
- **Rủi ro tương thích Android:** Bắt buộc tuân thủ **Android 13+ `POST_NOTIFICATIONS`**, **Android 14+ `FOREGROUND_SERVICE_MEDIA_PLAYBACK`**, và **Bluetooth AVRCP**.
- **Mức độ phức tạp:** Cao.
- **Giá trị thực tế:** Rất cao (lỗi cốt lõi của một trình phát nhạc Android).
- **Phân loại ưu tiên:** **P0**.

---

## 6. Nhóm 5: Reliability (6 hạng mục)

### Bảng tổng hợp Nhóm 5

| # | Hạng mục | Tồn tại? | Hoàn thiện | Hướng triển khai | Dependency bổ sung | Hiệu năng / APK / Pin | Rủi ro Android | Độ phức tạp | Giá trị UX | Ưu tiên |
|---:|---|---|---:|---|---|---|---|---|---|---|
| 26 | Crash Reporting | Chưa có | **0%** | Xây mới global error boundary + crash log cục bộ / opt-in | Tùy chọn `sentry_flutter` (hoặc local crash file trước) | Rất nhẹ; APK +0 KB (local) hoặc +1–2 MB (Sentry); pin không đáng kể | Cần cẩn thận không gửi cookie/token/URL nhạy cảm | Thấp | Cao | **P1** |
| 27 | Logging | Chỉ có ~7 `debugPrint` rời rạc (`youtube_stream_proxy.dart`, `audio_player_service.dart`) | **15%** | Xây mới `AppLogger` có level, redact URL/cookie & strip ở release | Không (hoặc `logger`) | Giảm overhead string log ở release; APK +0 KB; pin tốt hơn | Tránh lộ URL `googlevideo.com` (`ip=`/`sig=`) ra `logcat` ở bản release | Thấp | Trung bình | **P2** |
| 28 | Backup & Restore | Có `BackupService` (`backup_service.dart:23-177`) | **55%** | Tận dụng & bổ sung đủ trường + fix merge position | Không | Nhẹ; APK +0 KB; pin thấp | `Documents` tích tụ file JSON cũ nếu không dọn | Thấp | Cao | **P1** |
| 29 | Database Migration Safety | Có `MigrationStrategy` (`app_database.dart:117-131`), nhưng `upsertSongs` ghi đè | **35%** | Sửa gấp `upsertSongs` + `removeMissingSongs` + nâng schema v3 có test | Không | Tránh chạy `CREATE INDEX` lặp mỗi lần mở app; APK +0 KB | **Mất toàn bộ dữ liệu thư viện** nếu `removeMissingSongs` chạy khi bị thu hồi quyền | Trung bình | Rất cao | **P0** |
| 30 | Offline First | Chạy local DB, nhưng YTM download/restore & error còn lỗi | **50%** | Tận dụng Drift + thư mục `downloads/`; sửa `.part`, verify size, không auto-fetch khi offline | Không | Tiết kiệm pin/mạng khi offline; APK +0 KB | Xử lý mất mạng đột ngột hoặc file tải dở | Trung bình | Rất cao | **P0** |
| 31 | Regression Testing | Có 22 file test (183 tests, 58.63% coverage), 0 `integration_test` | **45%** | Tận dụng bộ test có sẵn; vá mock channel, viết test cho vùng 0–10% | Tùy chọn `integration_test` (SDK), `mocktail` | Không ảnh hưởng APK release hay pin | Không | Trung bình | Rất cao | **P0** |

### Chi tiết đánh giá từng hạng mục (Nhóm 5)

#### 26. Crash Reporting
- **Tồn tại & Bằng chứng:** `lib/main.dart:7-25` không có `FlutterError.onError`, `PlatformDispatcher.instance.onError`, hay `runZonedGuarded`. Không có package crash analytics nào trong `pubspec.yaml:30-56`.
- **Mức độ hoàn thiện (0%):** Hoàn toàn chưa có cơ chế bắt lỗi toàn cục. Nhiều khối `catch (_) {}` im lặng (`PlaybackTracker:91,117`, `YouTubeBackend:216`, `online_music_provider.dart:109-126`) che giấu hoàn toàn lỗi production.
- **Tận dụng vs Xây mới:** Xây mới `ErrorReporter` trong `main.dart` ghi lại crash stacktrace đã lọc thông tin nhạy cảm (cookie, `googlevideo.com` URL) ra file log cục bộ cho người dùng gửi bug report, hoặc tích hợp opt-in `sentry_flutter` nếu muốn thu thập tự động.
- **Dependency bổ sung:** Không bắt buộc nếu làm local crash file + export từ Settings; tùy chọn `sentry_flutter` nếu dùng cloud telemetry.
- **Ảnh hưởng hiệu năng / APK / Pin:** Chỉ kích hoạt khi có uncaught exception; APK +0 KB (local) hoặc +1–2 MB (Sentry); pin gần như 0%.
- **Rủi ro tương thích Android:** Phải đảm bảo scrub sạch `SAPISID`/cookie/signed URL trước khi lưu hoặc gửi.
- **Mức độ phức tạp:** Thấp.
- **Giá trị thực tế:** Cao.
- **Phân loại ưu tiên:** **P1**.

#### 27. Logging
- **Tồn tại & Bằng chứng:** Chỉ có 7 lệnh `debugPrint` trong `audio_player_service.dart:405,873,877` và `youtube_stream_proxy.dart:45,145,214,285`. Các file auth/InnerTube không log bí mật (điểm cộng!), nhưng `debugPrint` **không bị strip trong release APK** và `audio_player_service.dart:877` / `youtube_stream_proxy.dart:285` in nguyên `$e` có thể chứa URL `googlevideo.com` kèm query `ip=`/`sig=`.
- **Mức độ hoàn thiện (15%):** Chưa có log level (`debug`/`info`/`warn`/`error`), chưa có ring-buffer file log để debug lỗi thực địa (như lỗi YTM 403/502, scan MediaStore, cập nhật APK).
- **Tận dụng vs Xây mới:** Xây mới `AppLogger` nhẹ (vài chục dòng Dart) gói quanh `kDebugMode` + redact regex URL nhạy cảm + rotating file log nhỏ (tối đa ~1–2 MB).
- **Dependency bổ sung:** Không.
- **Ảnh hưởng hiệu năng / APK / Pin:** Hầu như 0%; APK +0 KB.
- **Rủi ro tương thích Android:** Không lộ token/IP ra `adb logcat` trên bản release.
- **Mức độ phức tạp:** Thấp.
- **Giá trị thực tế:** Trung bình.
- **Phân loại ưu tiên:** **P2**.

#### 28. Backup & Restore
- **Tồn tại & Bằng chứng:** `BackupService` (`lib/core/services/backup/backup_service.dart:13-177`) xuất/nhập JSON gồm `favorites`, `playlists`, `equalizer` qua `FilePicker` và `SharePlus`, gắn vào `SettingsScreen:685-696`.
- **Mức độ hoàn thiện (55%):** Tính năng lõi chạy được trong transaction, nhưng còn thiếu và có lỗi mất dữ liệu:
  1. Bỏ sót `playCount`, `lastPlayed`, `RecentlyPlayedHistory`, `PlaybackPositions`, `Playlists.cover`, `Playlists.createdAt`, cài đặt `PlaybackSettings` / `AppearanceSettings`, và file lời bài hát `.lrc` cục bộ.
  2. Không kiểm tra trường `version` khi restore (`60`).
  3. Dùng `InsertMode.insertOrIgnore` cho `playlists` (`141`) và `playlistEntries` (`156`) với `position = 0..n` (`146`) → nếu playlist đã tồn tại, khôi phục sẽ làm sai/trùng thứ tự `position`.
  4. `exportAndShareBackup()` (`68-85`) tạo file `paws_music_backup_<ts>.json` trong `ApplicationDocumentsDirectory` và không bao giờ dọn dẹp; sau khi restore EQ từ `SettingsScreen:1410` không gọi `applyEqualizerState()`.
- **Tận dụng vs Xây mới:** Tận dụng `BackupService`; nâng lên schema backup `version: 2`, xuất vào thư mục cache tạm (hoặc dọn file cũ), thêm kiểm tra schema/version và gộp `playlistEntries` theo `MAX(position) + 1`.
- **Dependency bổ sung:** Không.
- **Ảnh hưởng hiệu năng / APK / Pin:** Rất nhẹ; APK +0 KB; pin không đáng kể.
- **Rủi ro tương thích Android:** Xử lý path thay đổi khi restore sang máy mới (fallback match theo `fileName + title + artist` nếu `filePath` đổi).
- **Mức độ phức tạp:** Thấp.
- **Giá trị thực tế:** Cao.
- **Phân loại ưu tiên:** **P1**.

#### 29. Database Migration Safety
- **Tồn tại & Bằng chứng:** `AppDatabase.migration` (`lib/core/services/database/app_database.dart:117-131`), `SongRepository.upsertSongs` (`song_repository.dart:31-69`), `SongRepository.removeMissingSongs` (`169-198`), `SettingsRepository.removeMissingSongs` (`settings_repository.dart:373-406`).
- **Mức độ hoàn thiện (35%):** Rủi ro mất dữ liệu người dùng ở mức **CRITICAL/HIGH**:
  1. **Rescan xóa sạch thống kê & chỉnh sửa:** `upsertSongs` dùng `InsertMode.insertOrReplace` (`song_repository.dart:65`) kết hợp `MusicLibraryService` tạo `Song` mới với `playCount: 0, isFavorite: false, lastPlayed: null` → mọi lần bấm "Scan Music" xóa sạch lượt nghe, yêu thích, ảnh bìa và tag người dùng đã sửa!
  2. **`removeMissingSongs()` có thể xóa trắng thư viện:** Không kiểm tra quyền `Permission.audio`/`Permission.storage` trước khi gọi `!File(filePath).existsSync()` (`song_repository.dart:183`). Nếu Android thu hồi quyền hoặc thẻ nhớ chưa mount, toàn bộ bài hát local bị xóa khỏi DB.
  3. `AppDatabase.onUpgrade` (`122-124`) không kiểm tra tham số `from`/`to`, còn `beforeOpen` (`129`) chạy lại 8 lệnh `CREATE INDEX` mỗi lần mở app.
- **Tận dụng vs Xây mới:** Giữ WAL SQLite; sửa `upsertSongs` dùng `ON CONFLICT(id) DO UPDATE` giữ nguyên `playCount`, `isFavorite`, `lastPlayed`, `dateAdded`, `artworkPath` (và giữ metadata nếu đã edit); thêm guard kiểm tra quyền ở `removeMissingSongs()`; tách `migration v2 -> v3` chuẩn chỉnh để thêm FK `ON DELETE CASCADE` và index cho bảng phụ.
- **Dependency bổ sung:** Không.
- **Ảnh hưởng hiệu năng / APK / Pin:** Không chạy `CREATE INDEX` thừa lúc khởi động giúp mở DB nhanh hơn; APK +0 KB.
- **Rủi ro tương thích Android:** Bắt buộc có unit test migration `v1 -> v2 -> v3` trên `NativeDatabase.memory()` để bảo đảm an toàn tuyệt đối khi cập nhật bản app cho người dùng cũ.
- **Mức độ phức tạp:** Trung bình.
- **Giá trị thực tế:** Rất cao (bảo vệ toàn bộ dữ liệu thư viện của người dùng).
- **Phân loại ưu tiên:** **P0**.

#### 30. Offline First
- **Tồn tại & Bằng chứng:** Toàn bộ thư viện local chạy SQLite (`AppDatabase`), hỗ trợ tải nhạc YouTube về `downloads/` qua `YouTubeMusicService.downloadTrackToLocal` (`youtube_music_service.dart:505-560`), lưu lyrics cache cục bộ (`LyricsRepository`). Tuy nhiên:
  1. `downloadTrackToLocal` **không có timeout** request/stream, ghi trực tiếp vào file đích `$videoId.$ext` thay vì `.part`, và **không kiểm tra `actualSize == contentLength`** (`528-536`). Rớt mạng giữa chừng tạo ra file lỗi nằm vĩnh viễn trong mục "Downloaded Songs".
  2. `AudioPlayerService._restoreQueueState` (`audio_player_service.dart:1056-1077`) tự gọi `_loadIndex` cho bài `ytm://` ngay khi mở app dù đang offline; khi thất bại, bài giữ trạng thái `ProcessingState.idle` và bấm `play()` không retry `_loadIndex` (`397-407`).
  3. `PlaybackTracker` ghi `ytm_<videoId>` vào `recentlyPlayedHistory` và `playbackPositions` ngay cả khi bài không tồn tại trong `musicSongs`, làm trôi danh sách "Continue Listening" offline (`playback_position_repository.dart:48-79`).
  4. `LyricsRepository.getLyricsForSong` (`lyrics_repository.dart:51-57`) không liệt kê `content://` là remote nên đi tìm file `.lrc` cục bộ sai đường dẫn.
- **Mức độ hoàn thiện (50%):** Nền tảng offline local tốt, nhưng luồng tải về và chuyển tiếp online↔offline chưa an toàn.
- **Tận dụng vs Xây mới:** Tận dụng mẫu tải `.part` + kiểm tra dung lượng (tương tự `AppUpdateService` đã làm tốt!), sửa `play()` tự retry `_loadIndex` nếu player đang `idle`, và không eager-resolve `ytm://` khi khôi phục queue lúc khởi động.
- **Dependency bổ sung:** Không (tùy chọn `connectivity_plus` nếu muốn hiển thị trạng thái offline chủ động).
- **Ảnh hưởng hiệu năng / APK / Pin:** Tránh gọi mạng vô ích mỗi lần mở app giúp tiết kiệm pin và 4G; APK +0 KB.
- **Rủi ro tương thích Android:** An toàn trên mọi Android 10–15+.
- **Mức độ phức tạp:** Trung bình.
- **Giá trị thực tế:** Rất cao.
- **Phân loại ưu tiên:** **P0**.

#### 31. Regression Testing
- **Tồn tại & Bằng chứng:** Hiện có 22 file test trong `test/`, `183/183` tests pass, tổng độ phủ **58.63%** (`8,549/14,581` dòng), **0 test** trong `integration_test/`. Nhiều module trọng yếu gần như chưa được kiểm thử hoặc test bị che bởi mock lỗi:
  - `music_library_service.dart`: **0.7%** (`1/140`), `add_song_to_playlist_sheet.dart`: **0.0%** (`0/57`), `lyrics_repository.dart`: **6.4%** (`5/78`), `online_music_provider.dart`: **9.3%** (`11/118`), `android_update_bridge.dart`: **10.3%** (`3/29`), `playback_tracker.dart`: **36.0%**, `app_database.dart`: **34.7%**, `youtube_music_service.dart`: **33.5%**.
  - Các test audio (`unit_test.dart:64-71`, `edge_cases_test.dart:72-78`, `audit_regression_test.dart:157-166`) chỉ mock `com.ryanheise.just_audio.methods` (`init`), thiếu per-instance channel `com.ryanheise.just_audio.methods.<id>` nên ném 9 `MissingPluginException` trong `_loadIndex` (bị nuốt).
  - `flow_integration_test.dart:179-302` chứa test tautology (tự tạo `PlayerStateModel` rồi assert `copyWith`, không gọi `AudioPlayerService`); `edge_cases_test.dart:166-184` ghi tên `10,000 songs` nhưng chỉ insert `1,000` bài.
- **Mức độ hoàn thiện (45%):** Đã có bộ khung test tốt cho `LrcParser`, `AppMotion`, `EqualizerScreen`, `AppUpdateService` (mock bridge), nhưng vùng dữ liệu/audio/library/YTM thực tế còn hổng rất lớn.
- **Tận dụng vs Xây mới:** Sửa harness mock `just_audio` đầy đủ instance channel, viết regression test khóa chặt các bug đã tìm thấy (`upsertSongs` rescan, `Hero` tag trùng, `PlaybackTracker`, `AppDatabase` migration, `Playlist`/`History` orphan, `AudioPlayerService` race & shuffle, `YouTubeBackend(forceRefresh: true)`).
- **Dependency bổ sung:** `integration_test` (có sẵn trong Flutter SDK) cho E2E trên emulator/device.
- **Ảnh hưởng hiệu năng / APK / Pin:** Không ảnh hưởng APK release hay runtime.
- **Rủi ro tương thích Android:** Bổ sung instrumented test trên `MainActivity.kt` cho `verifyApkInternal` & `scanDeviceAudio` sẽ giảm rủi ro hỏng trên các bản Android mới.
- **Mức độ phức tạp:** Trung bình.
- **Giá trị thực tế:** Rất cao (chặn tái phát bug khi triển khai P0–P2).
- **Phân loại ưu tiên:** **P0**.

---

## 7. Những thành phần hoạt động tốt — Không nên viết lại (Keep & Refine)

Để tối ưu ROI kỹ thuật và tránh đập đi xây lại những phần vốn đã có thiết kế tốt trong Pawse, nhóm phát triển **KHÔNG NÊN** viết lại các thành phần sau (chỉ tinh chỉnh đúng chỗ hở):

| Thành phần | Bằng chứng mã nguồn | Lý do nên giữ nguyên & Chỉ cần tinh chỉnh |
|---|---|---|
| **`GlassContainer`** | `lib/widgets/glass_container.dart:10-126` | Kiến trúc highlight/gradient/border thích ứng sáng-tối rất sạch, đã đọc `appearance.useGlassEffect` và `glassBlur`. Chỉ cần tắt `BackdropFilter` khi `reduceMotion == true` và hạn chế xếp 2+ `GlassContainer` chồng lên nhau trên cùng 1 khung hình cuộn. |
| **`LyricsMotionEngine` & `SmoothPlaybackPositionController`** | `lib/screens/lyrics/widgets/lyrics_motion_engine.dart:22-829`, `lib/core/animation/smooth_playback_position.dart:15-335` | Thiết kế 60fps cực kỳ chuẩn: `ValueListenableBuilder` cô lập duy nhất 1 dòng đang hát, bọc `RepaintBoundary` từng dòng, tự dừng ticker khi pause/buffering, hỗ trợ song song word-level `<mm:ss.xx>` và time-proportional. Chỉ cần cache `resolveWordsForRange` theo dòng và sửa reset `position: Duration.zero` khi đổi bài. |
| **`AppUpdateService` core checks (9 bước)** | `lib/core/services/update/app_update_service.dart:260-425`, `android/app/src/main/kotlin/.../MainActivity.kt` | Luồng xác minh 9 bước (HTTPS → kiểm tra dung lượng → HTTP 200 → hủy chunk → size >=90% → `Isolate.run` SHA-256 → packageName → chữ ký chứng chỉ → versionCode) được thiết kế bài bản. **Không viết lại luồng này** — chỉ cần vá chỗ fail-open (`versionCode == null`, `availableBytes == null`), bỏ debug-signing ở `build.gradle.kts:32` sang release keystore thật, thêm chữ ký manifest (Ed25519) và khóa bypass nút đóng khi mandatory update lỗi. |
| **WAL SQLite (`AppDatabase`)** | `lib/core/services/database/app_database.dart:126-142` | Đã cấu hình chuẩn `WAL`, `synchronous = NORMAL`, `foreign_keys = ON` và 8 index chính cho `MusicSongs`. Chỉ nâng cấp bằng migration `v2 -> v3` bổ sung FK `ON DELETE CASCADE` và index cho các bảng phụ. |
| **Smart Mixes & Smart Playlists** | `lib/repositories/smart_playlist_repository.dart:30-100`, `lib/screens/radio/radio_screen.dart:152-316` | Bộ 5 Smart Playlists và 6 Radio Mix Presets kết hợp đài Radio dựng sẵn đáp ứng tốt nhu cầu nghe nhanh. Chỉ cần chuyển phần truy vấn `SmartPlaylistRepository` sang SQL để tiết kiệm RAM. |
| **Tag Editor UI** | `lib/widgets/edit_song_tags_dialog.dart:9-135`, `lib/screens/song_details/song_details_screen.dart:112-126` | Form chỉnh sửa gọn, validate đầy đủ, invalidate đúng provider sau khi lưu. Chỉ cần sửa `upsertSongs` không ghi đè mất tag đã sửa khi rescan. |
| **`ArtworkImage` & `imageCache` cap** | `lib/widgets/artwork_image.dart:10-159`, `lib/main.dart:11-12` | Đã có `cacheWidth`/`cacheHeight` clamp `64..1024px`, `gaplessPlayback: true`, giới hạn `250` ảnh / `80 MB`. Chỉ thay các chỗ hiếm hoi gọi `FileImage` thô (như `SearchScreen:602`) sang dùng `ArtworkImage` và sửa double-fade trong `AnimatedArtworkSwitcher`. |
| **`EmptyStateView` & `ErrorStateView`** | `lib/widgets/empty_state_view.dart:4-187`, `lib/widgets/error_state_view.dart:4-86` | API factory rõ ràng, sạch thông điệp lỗi `Exception: `, giữ nguyên cấu trúc và chỉ bổ sung kiểm tra `reduceMotion` ở `EmptyStateView`. |
| **Motion Foundation (`AppMotion` & `SpringMotion`)** | `lib/core/animation/app_motion.dart:7-142`, `lib/core/animation/spring_motion.dart:10-308` | Đã viết sẵn chuẩn `SpringSimulation` bảo toàn vận tốc và tuân thủ `reduceMotion`, nhưng đang bị bỏ quên trong `lib/` (chỉ test dùng). Tận dụng luôn thay cho các `_TactilePressScale` tự chế rời rạc. |

---

## 8. Lộ trình triển khai ưu tiên (Execution Roadmap: P0 → P1 → P2 → P3)

> **Lưu ý phát hành bảo mật ngoài 31 mục Product Audit:** Trước khi phát hành bản chính thức, song song với Phase P0 cần chuyển `buildTypes.release` trong `android/app/build.gradle.kts:32` từ `signingConfigs.getByName("debug")` sang keystore release bảo mật, chuyển lưu session YouTube (`ytm_account_session_v1`) từ `SharedPreferences` sang Android Keystore / `flutter_secure_storage`, và đặt `android:allowBackup="false"` trong `AndroidManifest.xml`.

### Phase 1 — P0: Chặn Crash, Mất Dữ Liệu & Lỗi Phát Nhạc Cốt Lõi (Pre-Release Blocker)
1. **`#16` Vá crash `Hero` tag & Transition MiniPlayer → Player:** Tách `Hero` tag duy nhất giữa `SongListTile` và `MiniPlayer`, bỏ `AnimatedSwitcher` lồng đôi, đồng bộ `AppMotion.shouldReduceMotion` trên `AppRouter`/`MiniPlayer`.
2. **`#29` & `#22` An toàn dữ liệu & Tối ưu SQLite:**
   - Sửa `SongRepository.upsertSongs` không ghi đè `playCount`, `isFavorite`, `lastPlayed`, `dateAdded`, `artworkPath` khi rescan.
   - Thêm kiểm tra quyền đọc audio trước khi `removeMissingSongs()` chạy.
   - Nâng `AppDatabase` lên `schemaVersion: 3` với FK `ON DELETE CASCADE`, index cho `RecentlyPlayedHistory` & `PlaybackPositions`, chuyển thống kê/album/artist sang SQL aggregation, bọc transaction cho `PlaybackTracker` / `PlaylistRepository.addSongToPlaylist` / `FavoritesRepository.toggleFavorite`, sửa thứ tự `LIMIT` sau deduplicate ở `HistoryRepository` & `PlaybackPositionRepository`, escape ký tự `LIKE`.
3. **`#25` Sửa nền tảng phát nhạc nền & Notification:**
   - Đồng bộ toàn bộ hàng đợi với `just_audio` / `just_audio_background` để nút Next/Prev hoạt động trên Notification, Lock Screen và Bluetooth AVRCP.
   - Xin quyền runtime `POST_NOTIFICATIONS` trên Android 13+; nối `enableNotification`, `resumePlayback`, `autoPlay`, `defaultShuffle` (sửa `setQueue` tôn trọng `ShuffleMode.on`).
   - Sửa race `_init()` / `_loadIndex` / `clearQueue()` / `pause()`; bổ sung `onError` trên streams của `_player` và hỗ trợ ducking + auto-resume trong `AudioSession`.
4. **`#30` Gia cố Offline-First:** Sửa `downloadTrackToLocal` dùng file `.part` + timeout + check `contentLength`; không tự resolve `ytm://` khi mới mở app; cho phép `play()` retry `_loadIndex` nếu nguồn đang `idle`; sửa `YouTubeBackend.resolveStream(forceRefresh: true)` xóa xuyên qua cả `YouTubeMusicService._streamCache` và thêm timeout đọc chunk cho `YouTubeStreamProxy`.
5. **`#31` Bộ Regression Test khóa bug:** Sửa mock per-instance channel `just_audio` trong `test/` (loại bỏ 9 `MissingPluginException`), xóa/thay test giả ở `flow_integration_test.dart`, thêm test cho `MusicLibraryService`, `LyricsRepository`, `AppDatabase` migration, `AudioPlayerService` races, `YouTubeBackend` cache refresh, và thiết lập smoke `integration_test/` trên emulator.

### Phase 2 — P1: Nâng Cấp Quan Trọng Về Hiệu Năng, Âm Thanh & Độ Tin Cậy
1. **`#20` & `#23` Virtualization & Memory cho thư viện lớn (5,000+ bài):** Đổi `Column` trong `LibraryScreen` (`_buildSongsFilterView`, `_buildAlbumsFilterView`, `_buildArtistsFilterView`) sang `SliverList.builder` / `SliverGrid.builder` kết hợp SQL pagination; đẩy `File.existsSync()`/`lengthSync()` lúc scan sang `Isolate.run`; cô lập rebuild trong `PlayerScreen`.
2. **`#1`, `#6`, `#7` Âm thanh thực chất (Gapless + EQ + Effects):**
   - Nối `ConcatenatingAudioSource` bật Gapless thật cho bài local và bỏ toggle giả.
   - Đọc `AndroidEqualizerParameters` động theo thiết bị thay vì hardcode 5 band; thay `BassBoost` giả bằng `android.media.audiofx.BassBoost` thật; debounce slider EQ.
   - Nối DSP thật (`Virtualizer`/`PresetReverb` qua `MethodChannel`) cho `Virtualizer / 3D Audio` và `REVERB` trong `PlayerEffectsTab`, đồng bộ `Speed`/`Pitch` với `advancedPlaybackSettingsProvider`.
3. **`#15` & `#21` Artwork mượt & Cache ảnh mạng:** Sửa double-fade trong `AnimatedArtworkSwitcher`, sửa carryover vị trí `SmoothPlaybackPositionScope`, thay `FileImage` thô ở `SearchScreen:602` bằng `ArtworkImage`, bổ sung disk cache có giới hạn cho thumbnail YTM.
4. **`#13`, `#19`, `#26`, `#28` Hoàn thiện độ tin cậy thư viện & chẩn đoán:**
   - Nâng cấp `deduplicateSongs` gộp `playCount`/`isFavorite`/playlist entries an toàn.
   - Đưa listener `PlayerStateModel.lastError` và cảnh báo YTM hết phiên 401/403 lên `AppShell`; thêm nút mở Settings khi từ chối quyền vĩnh viễn.
   - Thêm global error handler (`FlutterError.onError`, `PlatformDispatcher.instance.onError`) với bộ lọc ẩn cookie/URL ký.
   - Nâng cấp `BackupService` v2 sao lưu đủ `playCount`, `lastPlayed`, lịch sử, vị trí phát dở, local `.lrc` và sửa lỗi trùng `position` khi merge playlist.

### Phase 3 — P2: Tinh Chỉnh Trải Nghiệm Cao Cấp & Tối Ưu Pin
1. **`#24` Tối ưu GPU & Pin:** Giảm số `BackdropFilter` lồng nhau trên `PlayerScreen` / `LyricsScreen` / `AppShell`, bọc `RepaintBoundary` cho `_MiniPlayerProgressLine`, cache tách từ `resolveWordsForRange` trong `LyricsMotionEngine`, tắt blur/visualizer/shimmer khi `appearance.reduceMotion == true`.
2. **`#14`, `#17`, `#18` Đánh bóng UX:** Cache `ColorScheme.fromImageProvider` theo `artworkPath` trên ảnh 64×64; thêm swipe-down đóng `PlayerScreen`, double-tap tua ±10s, và local drag-state cho `PlayerProgressBar` (`onChangeEnd` mới `seek`); thay các `CircularProgressIndicator` còn sót bằng `Skeleton`.
3. **`#2`, `#3`, `#4` Nâng tầm Audio:** Dual-player hoặc trigger cuối bài cho Crossfade thật và lưu cài đặt crossfade; thêm Auto-Queue cuối hàng đợi; đọc tag ReplayGain thật và lưu cấu hình Normalization.
4. **`#8`, `#9`, `#10`, `#27` Nâng cấp Library & Diagnostics:** Chuyển `SmartPlaylistRepository` sang SQL + thêm rule tùy chỉnh; tách `listenedMs` thực tế + biểu đồ thói quen nghe nhạc; cân nhắc ghi tag file thật trên Android qua `MediaStore.createWriteRequest`; chuẩn hóa `AppLogger` có redact bí mật.

### Phase 4 — P3: Tính Năng Mở Rộng Tương Lai
1. **`#5` Limiter:** Tích hợp `DynamicsProcessing` (API 28+) chống méo tiếng khi boost gain lớn.
2. **`#11` Folder Watcher thông minh:** Kiểm tra delta `MediaStore.getVersion()` khi app mở/resume kèm whitelist/blacklist thư mục.
3. **`#12` Import/Export Playlist `.m3u` / `.m3u8` / `.pls`:** Tương thích chuyển đổi playlist với các trình phát nhạc khác.
