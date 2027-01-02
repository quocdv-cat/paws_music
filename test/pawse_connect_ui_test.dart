import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter/material.dart' hide RepeatMode;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:paws_music/core/l10n/app_strings.dart';
import 'package:paws_music/core/services/audio/audio_player_service.dart';
import 'package:paws_music/core/services/connect/connect_key_store.dart';
import 'package:paws_music/core/services/connect/connect_models.dart';
import 'package:paws_music/core/services/database/app_database.dart';
import 'package:paws_music/core/services/device/device_tier_service.dart';
import 'package:paws_music/core/services/youtube/youtube_auth_service.dart'
    show InMemoryYouTubeSecureStorage;
import 'package:paws_music/core/theme/app_theme.dart';
import 'package:paws_music/models/song.dart';
import 'package:paws_music/providers/connect_provider.dart';
import 'package:paws_music/providers/database_provider.dart';
import 'package:paws_music/providers/device_tier_provider.dart';
import 'package:paws_music/providers/player_provider.dart';
import 'package:paws_music/providers/settings_provider.dart';
import 'package:paws_music/repositories/album_repository.dart';
import 'package:paws_music/repositories/artist_repository.dart';
import 'package:paws_music/repositories/playlist_repository.dart';
import 'package:paws_music/repositories/settings_repository.dart';
import 'package:paws_music/repositories/song_repository.dart';
import 'package:paws_music/screens/player/player_screen.dart';
import 'package:paws_music/screens/settings/settings_screen.dart';
import 'package:paws_music/widgets/connect_device_sheet.dart';
import 'package:rxdart/rxdart.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _StubConnectNotifier extends ConnectNotifier {
  _StubConnectNotifier(this._initial);

  final ConnectSessionState _initial;

  @override
  ConnectSessionState build() => _initial;

  @override
  Future<void> loadSavedHub({
    bool autoConnect = false,
    String deviceName = 'Pawse Android',
  }) async {}

  @override
  Future<String?> buildPairingUri({
    Duration ttl = const Duration(minutes: 5),
    int? nowSec,
  }) async {
    return 'pawse://connect?v=1&hub=AAAAAAAAAAAAAAAAAAAAAA&secret=BBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBB&relay=wss%3A%2F%2Fpaws-jam-relay.dongquochn1-206.workers.dev&enc=1';
  }
}

class _StubAppearanceNotifier extends AppearanceSettingsNotifier {
  _StubAppearanceNotifier(this._initial);

  final AppearanceSettings _initial;

  @override
  Future<AppearanceSettings> build() async => _initial;
}

class _StubLanguageNotifier extends AppLanguageNotifier {
  _StubLanguageNotifier(this._lang);

  final AppLanguage _lang;

  @override
  Future<AppLanguage> build() async => _lang;
}

class _StubFasterGlassNotifier extends FasterGlassNotifier {
  @override
  Future<bool?> build() async => false;
}

class _FakeAudioPlayerService implements AudioPlayerService {
  _FakeAudioPlayerService(PlayerStateModel initial)
      : _subject = BehaviorSubject<PlayerStateModel>.seeded(initial);

  final BehaviorSubject<PlayerStateModel> _subject;

  @override
  Stream<PlayerStateModel> get stateStream => _subject.stream;

  @override
  PlayerStateModel get currentState => _subject.value;

  @override
  void dispose() => _subject.close();

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

ConnectSessionState _multiDevicePairedState() {
  return const ConnectSessionState(
    status: ConnectConnectionStatus.connected,
    hubId: 'K8yqLXU0CJxI_kt4pPSfcg',
    deviceId: 'dev_android_pixel6a',
    relayOrigin: 'wss://paws-jam-relay.dongquochn1-206.workers.dev',
    e2eeEnabled: true,
    epoch: 4,
    activeDeviceId: 'dev_win11_desktop01',
    peers: <ConnectPeer>[
      ConnectPeer(
        deviceId: 'dev_android_pixel6a',
        name: 'Pixel 6a',
        platform: 'android',
        role: ConnectPeerRole.standby,
        online: true,
      ),
      ConnectPeer(
        deviceId: 'dev_win11_desktop01',
        name: 'Pawse Desktop (Windows 11)',
        platform: 'windows',
        role: ConnectPeerRole.active,
        online: true,
        headless: true,
      ),
    ],
    remoteSnapshot: ConnectStateSnapshot(
      revision: 9,
      activeDeviceId: 'dev_win11_desktop01',
      playbackState: ConnectPlaybackState.playing,
      positionMs: 65000,
      capturedServerMs: 1800000000000,
      queueHash: 'sha256:abc',
      currentTrack: ConnectTrack(
        trackId: 'loc_demo_1',
        source: 'local',
        title: 'Midnight Rain (24-bit Studio Master Extended Edition)',
        artist: 'Pawse Synthwave Collective',
        durationMs: 245000,
        handoffable: false,
      ),
    ),
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;

  late AppDatabase db;
  late SettingsRepository settingsRepo;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    db = AppDatabase.forTesting(NativeDatabase.memory());
    final songRepo = SongRepository(db);
    final albumRepo = AlbumRepository(db);
    final artistRepo = ArtistRepository(db);
    final playlistRepo = PlaylistRepository(db);
    settingsRepo = SettingsRepository(
      database: db,
      songRepository: songRepo,
      albumRepository: albumRepo,
      artistRepository: artistRepo,
      playlistRepository: playlistRepo,
    );
  });

  tearDown(() async {
    await db.close();
  });

  Future<void> pumpConnectSheet(
    WidgetTester tester, {
    required Size size,
    required double textScale,
    required AppLanguage language,
    required ThemeData theme,
    required AppearanceSettings appearance,
    required ConnectSessionState connectState,
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    await tester.pumpWidget(
      ProviderScope(
        key: UniqueKey(),
        overrides: [
          settingsRepositoryProvider.overrideWithValue(settingsRepo),
          appearanceSettingsProvider.overrideWith(
            () => _StubAppearanceNotifier(appearance),
          ),
          appLanguageProvider.overrideWith(
            () => _StubLanguageNotifier(language),
          ),
          deviceTierProvider.overrideWith((ref) async => DeviceTier.flagship),
          fasterGlassProvider.overrideWith(_StubFasterGlassNotifier.new),
          connectKeyStoreProvider.overrideWithValue(
            ConnectKeyStore(secureStorage: InMemoryYouTubeSecureStorage()),
          ),
          connectProvider.overrideWith(
            () => _StubConnectNotifier(connectState),
          ),
        ],
        child: MaterialApp(
          key: UniqueKey(),
          theme: theme,
          builder: (ctx, child) => MediaQuery(
            data: MediaQuery.of(ctx).copyWith(
              textScaler: TextScaler.linear(textScale),
              disableAnimations: appearance.reduceMotion,
            ),
            child: child!,
          ),
          home: Scaffold(
            body: Builder(
              builder: (ctx) => Center(
                child: ElevatedButton(
                  key: const ValueKey('open_connect_sheet_trigger'),
                  onPressed: () => showConnectDeviceSheet(ctx),
                  child: const Text('Open'),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('open_connect_sheet_trigger')));
    await tester.pumpAndSettle();
  }

  group('ConnectDeviceSheet — Phase 2.2 #9 Liquid Glass & Matrix Zero-Overflow', () {
    testWidgets(
      'Glass ON uses <= 1 BackdropFilter; Glass OFF and reduceMotion use 0 BackdropFilter across Light / Dark / Pure Black OLED',
      (tester) async {
        final themes = <String, ThemeData>{
          'Light': AppTheme.lightTheme,
          'Dark': AppTheme.darkTheme,
          'OLED': AppTheme.oledDarkTheme,
        };

        for (final entry in themes.entries) {
          // 1. Glass ON -> exactly 1 BackdropFilter
          await pumpConnectSheet(
            tester,
            size: const Size(360, 800),
            textScale: 1.0,
            language: AppLanguage.en,
            theme: entry.value,
            appearance: const AppearanceSettings(
              useGlassEffect: true,
              glassBlur: 12.0,
              glassOpacity: 0.14,
              reduceMotion: false,
            ),
            connectState: _multiDevicePairedState(),
          );
          expect(
            find.byType(BackdropFilter),
            findsOneWidget,
            reason: '${entry.key} Glass ON must have <= 1 BackdropFilter',
          );
          final exOn = tester.takeException();
          expect(
            exOn,
            isNull,
            reason:
                '${entry.key} Glass ON: ${exOn is FlutterError ? exOn.diagnostics.map((d) => d.toString()).join('\n') : exOn}',
          );

          // 2. Glass OFF -> 0 BackdropFilter
          await pumpConnectSheet(
            tester,
            size: const Size(360, 800),
            textScale: 1.0,
            language: AppLanguage.en,
            theme: entry.value,
            appearance: const AppearanceSettings(
              useGlassEffect: false,
              glassBlur: 12.0,
              reduceMotion: false,
            ),
            connectState: _multiDevicePairedState(),
          );
          expect(
            find.byType(BackdropFilter),
            findsNothing,
            reason: '${entry.key} Glass OFF must have 0 BackdropFilter',
          );
          final exOff = tester.takeException();
          expect(exOff, isNull, reason: '${entry.key} Glass OFF: $exOff');

          // 3. reduceMotion ON -> 0 BackdropFilter
          await pumpConnectSheet(
            tester,
            size: const Size(360, 800),
            textScale: 1.0,
            language: AppLanguage.en,
            theme: entry.value,
            appearance: const AppearanceSettings(
              useGlassEffect: true,
              glassBlur: 12.0,
              reduceMotion: true,
            ),
            connectState: _multiDevicePairedState(),
          );
          expect(
            find.byType(BackdropFilter),
            findsNothing,
            reason: '${entry.key} reduceMotion must have 0 BackdropFilter',
          );
          final exRm = tester.takeException();
          expect(exRm, isNull, reason: '${entry.key} reduceMotion: $exRm');
        }
      },
    );

    testWidgets(
      'renders 0 overflow across 360x800 & 412x915, textScale 1.0x & 1.3x, EN & VI, unpaired & paired states',
      (tester) async {
        const sizes = <Size>[Size(360, 800), Size(412, 915)];
        const scales = <double>[1.0, 1.3];
        const langs = <AppLanguage>[AppLanguage.en, AppLanguage.vi];
        final states = <ConnectSessionState>[
          const ConnectSessionState(),
          _multiDevicePairedState(),
        ];

        for (final size in sizes) {
          for (final scale in scales) {
            for (final lang in langs) {
              for (final st in states) {
                await pumpConnectSheet(
                  tester,
                  size: size,
                  textScale: scale,
                  language: lang,
                  theme: AppTheme.darkTheme,
                  appearance: const AppearanceSettings(
                    useGlassEffect: true,
                    glassBlur: 10.0,
                    reduceMotion: false,
                  ),
                  connectState: st,
                );
                expect(
                  find.byKey(const ValueKey('connect_device_glass_sheet')),
                  findsOneWidget,
                );
                final ex = tester.takeException();
                expect(
                  ex,
                  isNull,
                  reason:
                      'Overflow at ${size.width}x${size.height} scale=$scale lang=${lang.name} paired=${st.isPaired}: ${ex is FlutterError ? ex.diagnostics.map((d) => d.toString()).join('\n') : ex}',
                );
              }
            }
          }
        }
      },
    );

    testWidgets(
      'SettingsScreen Pawse Connect card & PlayerScreen Connect multi-device green badge render with 0 overflow',
      (tester) async {
        tester.view.physicalSize = const Size(360, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        final fakeAudio = _FakeAudioPlayerService(
          PlayerStateModel(
            currentSong: Song(
              id: 'ytm_dQw4w9WgXcQ',
              title: 'Connected Song Title',
              artist: 'Connected Artist',
              album: 'Album',
              albumArtist: 'Connected Artist',
              genre: 'Pop',
              year: 2026,
              trackNumber: 1,
              discNumber: 1,
              duration: 210000,
              filePath: 'ytm://dQw4w9WgXcQ',
              fileName: 'dQw4w9WgXcQ.webm',
              format: 'YTM',
              bitrate: 160,
              sampleRate: 48000,
              fileSize: 0,
              artworkPath: null,
              dateAdded: DateTime.utc(2026, 1, 1),
              playCount: 0,
              isFavorite: false,
            ),
            isPlaying: true,
            duration: const Duration(milliseconds: 210000),
          ),
        );
        addTearDown(fakeAudio.dispose);

        // 1. SettingsScreen at 360x800, 1.3x, VI, OLED
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              appDatabaseProvider.overrideWithValue(db),
              settingsRepositoryProvider.overrideWithValue(settingsRepo),
              audioPlayerServiceProvider.overrideWithValue(fakeAudio),
              appLanguageProvider.overrideWith(
                () => _StubLanguageNotifier(AppLanguage.vi),
              ),
              appearanceSettingsProvider.overrideWith(
                () => _StubAppearanceNotifier(const AppearanceSettings()),
              ),
              deviceTierProvider.overrideWith((ref) async => DeviceTier.flagship),
              fasterGlassProvider.overrideWith(_StubFasterGlassNotifier.new),
              connectProvider.overrideWith(
                () => _StubConnectNotifier(_multiDevicePairedState()),
              ),
            ],
            child: MaterialApp(
              theme: AppTheme.oledDarkTheme,
              builder: (ctx, child) => MediaQuery(
                data: MediaQuery.of(ctx).copyWith(
                  textScaler: const TextScaler.linear(1.3),
                ),
                child: child!,
              ),
              home: const SettingsScreen(),
            ),
          ),
        );
        await tester.pumpAndSettle();
        final connectCard =
            find.byKey(const ValueKey('settings_pawse_connect_card'));
        await tester.scrollUntilVisible(connectCard, 200);
        expect(connectCard, findsOneWidget);
        expect(tester.takeException(), isNull);

        // 2. PlayerScreen at 360x800, 1.3x, EN -> shows Connect button + green badge dot
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              appDatabaseProvider.overrideWithValue(db),
              settingsRepositoryProvider.overrideWithValue(settingsRepo),
              audioPlayerServiceProvider.overrideWithValue(fakeAudio),
              appLanguageProvider.overrideWith(
                () => _StubLanguageNotifier(AppLanguage.en),
              ),
              appearanceSettingsProvider.overrideWith(
                () => _StubAppearanceNotifier(const AppearanceSettings()),
              ),
              deviceTierProvider.overrideWith((ref) async => DeviceTier.flagship),
              fasterGlassProvider.overrideWith(_StubFasterGlassNotifier.new),
              connectProvider.overrideWith(
                () => _StubConnectNotifier(_multiDevicePairedState()),
              ),
            ],
            child: MaterialApp(
              theme: AppTheme.darkTheme,
              builder: (ctx, child) => MediaQuery(
                data: MediaQuery.of(ctx).copyWith(
                  textScaler: const TextScaler.linear(1.3),
                ),
                child: child!,
              ),
              home: const PlayerScreen(),
            ),
          ),
        );
        await tester.pump(const Duration(milliseconds: 200));
        expect(
          find.byKey(const ValueKey('player_connect_button')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('player_connect_multi_badge')),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);
      },
    );
  });
}
