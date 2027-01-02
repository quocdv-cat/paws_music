import 'dart:async';
import 'dart:io';

import 'package:audio_service/audio_service.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:just_audio/just_audio.dart' show ProcessingState;
import 'package:permission_handler/permission_handler.dart';

import 'core/constants/app_constants.dart';
import 'core/routes/app_router.dart';
import 'core/services/audio/audio_player_service.dart';
import 'core/services/audio/paws_audio_handler.dart';
import 'core/services/connect/connect_deep_link_service.dart';
import 'core/services/youtube/network_handoff_bridge.dart';
import 'core/services/youtube/youtube_auth_service.dart';
import 'core/services/youtube/youtube_backend.dart';
import 'core/services/youtube/youtube_innertube_service.dart';
import 'core/services/youtube/youtube_music_service.dart';
import 'core/theme/app_theme.dart';
import 'models/song.dart';
import 'providers/connect_provider.dart';
import 'providers/database_provider.dart';
import 'providers/download_progress_provider.dart';
import 'providers/library_provider.dart';
import 'providers/online_music_provider.dart';
import 'providers/player_provider.dart';
import 'providers/settings_provider.dart';
import 'repositories/settings_repository.dart';
import 'widgets/artwork_image.dart';
import 'widgets/connect_device_sheet.dart';

/// Pure, unit-testable guard evaluating whether a cross-device YouTube Music
/// `ServerQueue` should be offered for handoff on this device.
class ServerQueueHandoffGuard {
  const ServerQueueHandoffGuard._();

  static const Duration checkCooldown = Duration(seconds: 60);
  static const Duration antiSelfPullThreshold = Duration(seconds: 60);

  /// Returns `true` when the player is idle (not playing, loading, buffering,
  /// or transitioning between tracks).
  static bool isPlayerIdle(PlayerStateModel state) {
    return !state.isPlaying &&
        !state.isTransitioningTrack &&
        state.processingState != ProcessingState.loading &&
        state.processingState != ProcessingState.buffering;
  }

  /// Returns `true` when [cooldown] (default 60s) has elapsed since
  /// [lastCheckedAt] (or if no prior check occurred).
  static bool isCheckCooldownElapsed({
    required DateTime? lastCheckedAt,
    required DateTime now,
    Duration cooldown = checkCooldown,
  }) {
    if (lastCheckedAt == null) return true;
    return now.difference(lastCheckedAt) >= cooldown;
  }

  /// Normalizes a [Song] into a cross-device comparison key (using `videoId`
  /// for `ytm://` / `ytm_` tracks, otherwise `song.id`).
  static String? trackIdentityKey(Song? song) {
    if (song == null) return null;
    final vid = YouTubeMusicService.extractVideoId(song.filePath);
    if (vid != null && vid.isNotEmpty) return 'ytm:$vid';
    if (song.id.startsWith('ytm_') && song.id.length > 4) {
      return 'ytm:${song.id.substring(4)}';
    }
    final id = song.id.trim();
    return id.isEmpty ? null : id;
  }

  /// Evaluates all 5 cross-device handoff rules:
  /// 1. Signed into YTM (`session != null && session.isValid`)
  /// 2. `ytmServerQueueHandoff` setting enabled
  /// 3. Player is idle (not playing, loading, or buffering)
  /// 4. Check cooldown >= 60s since [lastCheckedAt]
  /// 5. [serverQueue] has tracks, `watchedAt` is strictly newer than
  ///    [lastLocalPlaybackAt] by > 60s, and selected track differs from
  ///    `playerState.currentSong`.
  static bool shouldOfferServerQueueHandoff({
    required YouTubeAccountSession? session,
    required bool handoffEnabled,
    required PlayerStateModel playerState,
    required YtmServerQueue? serverQueue,
    required DateTime? lastLocalPlaybackAt,
    required DateTime? lastCheckedAt,
    required DateTime now,
    Duration cooldown = checkCooldown,
    Duration minNewerThanLocal = antiSelfPullThreshold,
  }) {
    if (session == null || !session.isValid) return false;
    if (!handoffEnabled) return false;
    if (!isPlayerIdle(playerState)) return false;
    if (!isCheckCooldownElapsed(
      lastCheckedAt: lastCheckedAt,
      now: now,
      cooldown: cooldown,
    )) {
      return false;
    }
    if (serverQueue == null || serverQueue.tracks.isEmpty) return false;
    final watchedAt = serverQueue.watchedAt;
    if (watchedAt == null) return false;

    if (lastLocalPlaybackAt != null) {
      final delta = watchedAt.toUtc().difference(lastLocalPlaybackAt.toUtc());
      if (delta <= minNewerThanLocal) {
        return false;
      }
    }

    final clampedIdx = serverQueue.selectedIndex.clamp(
      0,
      serverQueue.tracks.length - 1,
    );
    final selectedTrack = serverQueue.tracks[clampedIdx];
    final selectedKey = trackIdentityKey(selectedTrack);
    final currentKey = trackIdentityKey(playerState.currentSong);
    if (selectedKey != null &&
        currentKey != null &&
        selectedKey == currentKey) {
      return false;
    }

    return true;
  }
}

class App extends ConsumerStatefulWidget {
  const App({super.key});

  @override
  ConsumerState<App> createState() => _AppState();
}

class _AppState extends ConsumerState<App> with WidgetsBindingObserver {
  final GlobalKey<ScaffoldMessengerState> _scaffoldMessengerKey =
      GlobalKey<ScaffoldMessengerState>();
  StreamSubscription<bool>? _notificationClickSub;
  StreamSubscription<String>? _deepLinkSub;
  DateTime? _lastServerQueueCheckAt;
  String? _lastOfferedServerQueueSignature;
  bool _checkingServerQueue = false;
  bool _handlingDeepLink = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    if (!kIsWeb && !Platform.environment.containsKey('FLUTTER_TEST')) {
      try {
        _notificationClickSub = AudioService.notificationClicked.listen((
          clicked,
        ) {
          if (!mounted || !clicked) return;
          final song = ref
              .read(audioPlayerServiceProvider)
              .currentState
              .currentSong;
          if (song == null) return;
          final currentPath =
              AppRouter.router.routerDelegate.currentConfiguration.uri.path;
          if (currentPath != AppRoutes.player) {
            AppRouter.router.push(AppRoutes.player);
          }
        });
      } catch (_) {}
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      unawaited(_runStartupTasks());
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      if (!kIsWeb && !Platform.environment.containsKey('FLUTTER_TEST')) {
        unawaited(ref.read(ytmAccountProvider.notifier).rotateCookiesIfDue());
        unawaited(_checkServerQueueHandoff());
      }
    } else if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden) {
      _trimImageCaches();
    }
  }

  @override
  void didHaveMemoryPressure() {
    _trimImageCaches();
  }

  void _trimImageCaches() {
    try {
      PaintingBinding.instance.imageCache.clear();
      PaintingBinding.instance.imageCache.clearLiveImages();
    } catch (_) {}
    ArtworkImage.clearContentArtworkCache();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _notificationClickSub?.cancel();
    _deepLinkSub?.cancel();
    super.dispose();
  }

  Future<void> _installDeepLinkListener() async {
    if (!mounted || kIsWeb) return;
    final service = ref.read(connectDeepLinkServiceProvider);
    _deepLinkSub ??= service.incomingUriStream.listen(
      (uri) => unawaited(_handleConnectDeepLink(uri)),
    );
    await service.start();
  }

  Future<void> _handleConnectDeepLink(String rawUri) async {
    if (!mounted || _handlingDeepLink) return;
    _handlingDeepLink = true;
    try {
      final service = ref.read(connectDeepLinkServiceProvider);
      final validation = await service.validate(rawUri);
      if (!mounted) return;
      final strings = ref.read(appStringsProvider);

      if (!validation.isValid) {
        final messenger = _scaffoldMessengerKey.currentState;
        if (messenger != null) {
          messenger.hideCurrentSnackBar();
          messenger.showSnackBar(
            SnackBar(
              behavior: SnackBarBehavior.floating,
              content: Text(
                validation.errorCode == ConnectDeepLinkErrorCode.expired
                    ? strings.connectDeepLinkExpired
                    : strings.connectDeepLinkInvalid,
              ),
            ),
          );
        }
        return;
      }

      final currentPath =
          AppRouter.router.routerDelegate.currentConfiguration.uri.path;
      if (currentPath == AppRoutes.splash) {
        AppRouter.router.go(AppRoutes.home);
        await Future<void>.delayed(const Duration(milliseconds: 50));
      }
      if (!mounted) return;
      final navContext =
          AppRouter.router.routerDelegate.navigatorKey.currentContext;
      if (navContext == null || !navContext.mounted) return;
      await showConnectDeviceSheet(
        navContext,
        initialPairingUri: rawUri,
        autoPromptPairConfirmation: true,
      );
    } catch (_) {
      // Never leak raw URI or crash on malformed deep links.
    } finally {
      _handlingDeepLink = false;
    }
  }

  Future<void> _runStartupTasks() async {
    if (!mounted) return;
    try {
      final playerService = ref.read(audioPlayerServiceProvider);
      playerService.smartQueueResolver = _resolveSmartQueueTracks;
      playerService.onLocalPlaybackTimestampUpdated = (ts) =>
          ref.read(settingsRepositoryProvider).setYtmLastLocalPlaybackAt(ts);
      playerService.queueSongHydrator = (ids) async {
        final songs = await ref.read(songRepositoryProvider).getSongsByIds(ids);
        return {for (final s in songs) s.id: s};
      };
      await playerService.ensureInitialized();
      if (!mounted) return;
      PawsMediaSessionService.attachBrowseDelegate(
        _RepositoryMediaBrowseDelegate(
          historyRepository: ref.read(historyRepositoryProvider),
          favoritesRepository: ref.read(favoritesRepositoryProvider),
          songRepository: ref.read(songRepositoryProvider),
          playlistRepository: ref.read(playlistRepositoryProvider),
        ),
      );
      ref.read(playbackTrackerProvider);
      ref.read(discordRpcServiceProvider);
      NetworkHandoffBridge.instance.install();
      unawaited(_installDeepLinkListener());
      unawaited(YouTubeBackend.instance.cleanupOrphanPartFiles());

      final settings = await ref
          .read(settingsRepositoryProvider)
          .getPlaybackSettings();
      if (!mounted) return;

      await playerService.applyPlaybackSettings(
        resumePlayback: settings.resumePlayback,
        autoPlay: settings.autoPlay,
        rememberQueue: settings.rememberQueue,
        defaultShuffle: settings.defaultShuffle,
        defaultRepeat: settings.defaultRepeat,
        enableNotification: settings.enableNotification,
        markUserInteraction: false,
      );
      if (!mounted) return;

      if (settings.rememberQueue && !playerService.hasUserInteraction) {
        await playerService.restorePersistedQueueIfNeeded();
      }
      if (!mounted) return;

      if (settings.rememberQueue &&
          settings.resumePlayback &&
          !playerService.hasUserInteraction) {
        final song = playerService.currentState.currentSong;
        if (song != null) {
          int? fallbackPositionMs;
          if (playerService.currentState.position == Duration.zero) {
            try {
              fallbackPositionMs = await ref
                  .read(playbackPositionRepositoryProvider)
                  .getPosition(song.id);
            } catch (_) {}
          }
          if (!mounted) return;
          await playerService.resumeOnStartup(
            fallbackPositionMs: fallbackPositionMs,
          );
        }
      }

      if (!kIsWeb && !Platform.environment.containsKey('FLUTTER_TEST')) {
        unawaited(_checkServerQueueHandoff());
      }

      if (!kIsWeb &&
          Platform.isAndroid &&
          !Platform.environment.containsKey('FLUTTER_TEST') &&
          settings.enableNotification) {
        await _requestNotificationPermissionGracefully();
      }
    } catch (_) {
      // Ignore startup errors in unit/widget test environments without platform channels.
    }
  }

  Future<List<Song>> _resolveSmartQueueTracks(
    Song currentSong,
    List<Song> currentQueue,
  ) async {
    final existingIds = currentQueue.map((s) => s.id).toSet();
    final existingPaths = currentQueue.map((s) => s.filePath).toSet();
    final isOnlineSeed =
        YouTubeMusicService.extractVideoId(currentSong.filePath) != null;

    if (isOnlineSeed) {
      try {
        final related = await ref
            .read(youtubeBackendProvider)
            .getRelatedTracksForSong(currentSong, limit: 15);
        final filtered = related
            .where(
              (s) =>
                  !existingIds.contains(s.id) &&
                  !existingPaths.contains(s.filePath),
            )
            .toList(growable: false);
        if (filtered.isNotEmpty) return filtered;
      } catch (_) {}
    }

    try {
      final localCandidates = await ref
          .read(songRepositoryProvider)
          .getSmartQueueCandidates(
            seedArtist: currentSong.artist,
            seedGenre: currentSong.genre,
            excludeIds: existingIds,
            excludePaths: existingPaths,
            limit: 15,
          );
      if (localCandidates.isNotEmpty) {
        return localCandidates;
      }
    } catch (_) {}

    if (!isOnlineSeed) {
      try {
        final related = await ref
            .read(youtubeBackendProvider)
            .getRelatedTracksForSong(currentSong, limit: 10);
        return related
            .where(
              (s) =>
                  !existingIds.contains(s.id) &&
                  !existingPaths.contains(s.filePath),
            )
            .toList(growable: false);
      } catch (_) {}
    }
    return const [];
  }

  Future<void> _checkServerQueueHandoff({
    bool allowInTest = false,
    DateTime? nowOverride,
  }) async {
    if (kIsWeb ||
        (!allowInTest && Platform.environment.containsKey('FLUTTER_TEST'))) {
      return;
    }
    if (!mounted || _checkingServerQueue) return;

    final now = (nowOverride ?? DateTime.now()).toUtc();
    final previousCheckAt = _lastServerQueueCheckAt;
    if (!ServerQueueHandoffGuard.isCheckCooldownElapsed(
      lastCheckedAt: previousCheckAt,
      now: now,
    )) {
      return;
    }

    final session = ref.read(ytmAccountProvider).asData?.value;
    if (session == null || !session.isValid) return;

    final settingsRepo = ref.read(settingsRepositoryProvider);
    final handoffEnabled = await settingsRepo.getYtmServerQueueHandoff();
    if (!mounted || !handoffEnabled) return;

    final playerService = ref.read(audioPlayerServiceProvider);
    if (!ServerQueueHandoffGuard.isPlayerIdle(playerService.currentState)) {
      return;
    }

    _checkingServerQueue = true;
    _lastServerQueueCheckAt = now;
    try {
      final serverQueue = await ref
          .read(youtubeBackendProvider)
          .getServerQueue(session: session, allowInTest: allowInTest);
      if (!mounted || serverQueue == null) return;

      final persistedLocalAt = await settingsRepo.getYtmLastLocalPlaybackAt();
      if (!mounted) return;
      final memLocalAt = playerService.lastLocalPlaybackAt;
      DateTime? latestLocalAt;
      if (memLocalAt != null && persistedLocalAt != null) {
        latestLocalAt = memLocalAt.isAfter(persistedLocalAt)
            ? memLocalAt
            : persistedLocalAt;
      } else {
        latestLocalAt = memLocalAt ?? persistedLocalAt;
      }

      final currentState = playerService.currentState;
      final eligible = ServerQueueHandoffGuard.shouldOfferServerQueueHandoff(
        session: session,
        handoffEnabled: handoffEnabled,
        playerState: currentState,
        serverQueue: serverQueue,
        lastLocalPlaybackAt: latestLocalAt,
        lastCheckedAt: previousCheckAt,
        now: now,
      );
      if (!eligible) return;

      final clampedIdx = serverQueue.selectedIndex.clamp(
        0,
        serverQueue.tracks.length - 1,
      );
      final selectedTrack = serverQueue.tracks[clampedIdx];
      final signature =
          '${ServerQueueHandoffGuard.trackIdentityKey(selectedTrack)}@${serverQueue.watchedAt?.toUtc().millisecondsSinceEpoch ?? 0}';
      if (signature == _lastOfferedServerQueueSignature) return;
      _lastOfferedServerQueueSignature = signature;

      // If no local track is loaded yet, preload the cross-device queue in a
      // strictly PAUSED state (position 0, zero audio output). Otherwise keep
      // the user's current paused queue untouched until they tap "Tiếp tục".
      final preloaded = currentState.currentSong == null;
      if (preloaded) {
        await playerService.loadQueuePaused(
          serverQueue.tracks,
          startIndex: clampedIdx,
          markUserInteraction: false,
        );
      }
      if (!mounted) return;

      final messenger = _scaffoldMessengerKey.currentState;
      if (messenger == null) return;
      messenger.hideCurrentSnackBar();
      messenger.showSnackBar(
        SnackBar(
          behavior: SnackBarBehavior.floating,
          duration: const Duration(seconds: 6),
          content: Text(
            'Đang nghe dở trên thiết bị khác: ${selectedTrack.title}',
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
          ),
          action: SnackBarAction(
            label: 'Tiếp tục',
            onPressed: () {
              unawaited(() async {
                final curKey = ServerQueueHandoffGuard.trackIdentityKey(
                  playerService.currentState.currentSong,
                );
                final selKey = ServerQueueHandoffGuard.trackIdentityKey(
                  selectedTrack,
                );
                if (curKey != selKey) {
                  await playerService.loadQueuePaused(
                    serverQueue.tracks,
                    startIndex: clampedIdx,
                  );
                }
                await playerService.play();
              }());
            },
          ),
        ),
      );
    } catch (_) {
      // Fail-safe: cross-device handoff must never interrupt playback or UI.
    } finally {
      _checkingServerQueue = false;
    }
  }

  Future<void> _requestNotificationPermissionGracefully() async {
    try {
      final status = await Permission.notification.status;
      if (status.isDenied) {
        await Permission.notification.request();
      }
    } catch (_) {
      // Non-blocking: ignore if permission channel is unavailable.
    }
  }

  @override
  Widget build(BuildContext context) {
    final themeMode = ref.watch(themeModeProvider).value ?? ThemeMode.system;
    final appearance =
        ref.watch(appearanceSettingsProvider).value ??
        const AppearanceSettings();
    final useDynamicColor = ref.watch(useDynamicColorProvider).value ?? true;
    final dynamicSeed = useDynamicColor
        ? ref.watch(materialYouSeedColorProvider).asData?.value
        : null;

    final lightTheme = dynamicSeed == null
        ? AppTheme.lightTheme
        : AppTheme.buildLightTheme(seedColor: dynamicSeed);
    final darkTheme = appearance.usePureBlack
        ? (dynamicSeed == null
              ? AppTheme.oledDarkTheme
              : AppTheme.buildOledDarkTheme(seedColor: dynamicSeed))
        : (dynamicSeed == null
              ? AppTheme.darkTheme
              : AppTheme.buildDarkTheme(seedColor: dynamicSeed));

    return MaterialApp.router(
      title: 'Pawse',
      debugShowCheckedModeBanner: false,
      scaffoldMessengerKey: _scaffoldMessengerKey,
      theme: lightTheme,
      darkTheme: darkTheme,
      themeMode: themeMode,
      routerConfig: AppRouter.router,
    );
  }
}

class _RepositoryMediaBrowseDelegate implements PawsMediaBrowseDelegate {
  const _RepositoryMediaBrowseDelegate({
    required this.historyRepository,
    required this.favoritesRepository,
    required this.songRepository,
    required this.playlistRepository,
  });

  final dynamic historyRepository;
  final dynamic favoritesRepository;
  final dynamic songRepository;
  final dynamic playlistRepository;

  @override
  Future<List<Song>> getRecentSongs({int limit = 25}) {
    return historyRepository.getUniqueRecentlyPlayedSongs(limit: limit);
  }

  @override
  Future<List<Song>> getFavoriteSongs({int limit = 50}) async {
    final songs = await favoritesRepository.getFavoriteSongs();
    return songs.length > limit ? songs.sublist(0, limit) : songs;
  }

  @override
  Future<List<Song>> getLocalSongs({int limit = 50}) {
    return songRepository.getSongsPage(offset: 0, limit: limit);
  }

  @override
  Future<List<PawsBrowsePlaylist>> getPlaylists() async {
    final repo = playlistRepository;
    final playlists = await repo.getAllPlaylists();
    final result = <PawsBrowsePlaylist>[];
    for (final pl in playlists) {
      final count = await repo.getPlaylistSongCount(pl.id);
      result.add(
        PawsBrowsePlaylist(id: pl.id, name: pl.name, songCount: count),
      );
    }
    return result;
  }

  @override
  Future<List<Song>> getPlaylistSongs(String playlistId) async {
    final data = await playlistRepository.getPlaylistWithSongs(playlistId);
    return data?.songs ?? const <Song>[];
  }

  @override
  Future<List<Song>> searchSongs(String query, {int limit = 25}) {
    return songRepository.searchSongsPage(
      query: query,
      offset: 0,
      limit: limit,
    );
  }

  @override
  Future<Song?> getSongById(String songId) {
    return songRepository.getSongById(songId);
  }
}
