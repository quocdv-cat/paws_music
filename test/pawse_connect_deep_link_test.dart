import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter/material.dart' hide RepeatMode;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:paws_music/core/l10n/app_strings.dart';
import 'package:paws_music/core/services/connect/connect_crypto.dart';
import 'package:paws_music/core/services/connect/connect_deep_link_service.dart';
import 'package:paws_music/core/services/connect/connect_key_store.dart';
import 'package:paws_music/core/services/connect/connect_lan_stream.dart';
import 'package:paws_music/core/services/connect/connect_models.dart';
import 'package:paws_music/core/services/database/app_database.dart';
import 'package:paws_music/core/services/device/device_tier_service.dart';
import 'package:paws_music/core/services/youtube/youtube_auth_service.dart'
    show InMemoryYouTubeSecureStorage;
import 'package:paws_music/core/theme/app_theme.dart';
import 'package:paws_music/providers/connect_provider.dart';
import 'package:paws_music/providers/device_tier_provider.dart';
import 'package:paws_music/providers/settings_provider.dart';
import 'package:paws_music/repositories/album_repository.dart';
import 'package:paws_music/repositories/artist_repository.dart';
import 'package:paws_music/repositories/playlist_repository.dart';
import 'package:paws_music/repositories/settings_repository.dart';
import 'package:paws_music/repositories/song_repository.dart';
import 'package:paws_music/widgets/connect_device_sheet.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _RecordingConnectNotifier extends ConnectNotifier {
  _RecordingConnectNotifier(this._initial);

  final ConnectSessionState _initial;
  final List<String> pairedUris = <String>[];

  @override
  ConnectSessionState build() => _initial;

  @override
  Future<void> loadSavedHub({
    bool autoConnect = false,
    String deviceName = 'Pawse Android',
  }) async {}

  @override
  Future<bool> pairFromUri(
    String rawUri, {
    String deviceName = 'Pawse Android',
    int? nowSec,
  }) async {
    pairedUris.add(rawUri);
    return true;
  }
}

class _StubAppearanceNotifier extends AppearanceSettingsNotifier {
  @override
  Future<AppearanceSettings> build() async =>
      const AppearanceSettings(useGlassEffect: false, reduceMotion: true);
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

Future<String> _makeValidPairingUri({
  int? expSec,
  String relay = SettingsRepository.defaultJamRelayUrl,
}) async {
  final kMaster = ConnectCrypto.generateMasterSecret();
  final hub = await ConnectCrypto.deriveHubKeys(kMaster);
  return ConnectPairingUri(
    hubId: hub.hubId,
    kMaster: kMaster,
    relayOrigin: relay,
    e2eeEnabled: true,
    expiresAtSec: expSec,
  ).encode();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;

  late AppDatabase db;
  late SettingsRepository settingsRepo;

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    db = AppDatabase.forTesting(NativeDatabase.memory());
    settingsRepo = SettingsRepository(
      database: db,
      songRepository: SongRepository(db),
      albumRepository: AlbumRepository(db),
      artistRepository: ArtistRepository(db),
      playlistRepository: PlaylistRepository(db),
    );
  });

  tearDown(() async {
    await db.close();
  });

  group('Phase 3 A.1 — Default Relay URL', () {
    test('SettingsRepository defaults to production paws-jam-relay worker URL',
        () async {
      expect(
        SettingsRepository.defaultJamRelayUrl,
        'wss://paws-jam-relay.dongquochn1-206.workers.dev',
      );
      expect(
        await settingsRepo.getJamRelayUrl(),
        'wss://paws-jam-relay.dongquochn1-206.workers.dev',
      );

      await settingsRepo.setJamRelayUrl('wss://custom.example.com');
      expect(await settingsRepo.getJamRelayUrl(), 'wss://custom.example.com');

      await settingsRepo.setJamRelayUrl('');
      expect(
        await settingsRepo.getJamRelayUrl(),
        'wss://paws-jam-relay.dongquochn1-206.workers.dev',
      );
    });
  });

  group('Phase 3 A.2 — ConnectDeepLinkService validation, redaction & channel',
      () {
    test('validates valid/expired/malformed URIs and redacts secrets everywhere',
        () async {
      final nowSec = DateTime.now().millisecondsSinceEpoch ~/ 1000;
      final validUri = await _makeValidPairingUri(expSec: nowSec + 300);
      final parsedDirect = await ConnectPairingUri.tryParse(
        validUri,
        nowSec: nowSec,
      );
      expect(parsedDirect, isNotNull);

      final secretB64 = ConnectCrypto.base64UrlNoPadEncode(parsedDirect!.kMaster);
      final redacted = ConnectDeepLinkService.redactUriForLog(validUri);
      expect(redacted, contains('secret=***'));
      expect(redacted.contains(secretB64), isFalse);

      final validRes = await ConnectDeepLinkService.validateUri(
        validUri,
        nowSec: nowSec,
      );
      expect(validRes.isValid, isTrue);
      expect(validRes.toString().contains(secretB64), isFalse);
      expect(validRes.relayHost, 'paws-jam-relay.dongquochn1-206.workers.dev');

      // Expired URI (> 30s skew)
      final expiredUri = await _makeValidPairingUri(expSec: nowSec - 120);
      final expiredRes = await ConnectDeepLinkService.validateUri(
        expiredUri,
        nowSec: nowSec,
      );
      expect(expiredRes.isValid, isFalse);
      expect(expiredRes.errorCode, ConnectDeepLinkErrorCode.expired);
      expect(expiredRes.toString().contains('secret='), isTrue);
      expect(expiredRes.toString(), contains('secret=***'));

      // Wrong scheme / host / oversized / control chars
      for (final bad in <String>[
        '',
        'https://connect?v=1&hub=abc',
        'pawse://other?v=1&hub=abc',
        'pawse://connect?v=1&hub=abc\r\n&secret=zzz',
        'pawse://connect?v=1&hub=${'a' * 2100}',
      ]) {
        final r = await ConnectDeepLinkService.validateUri(bad, nowSec: nowSec);
        expect(r.isValid, isFalse, reason: 'Expected rejection for: $bad');
        expect(r.errorCode, ConnectDeepLinkErrorCode.invalidFormat);
      }

      // Unsupported version
      final badVer = validUri.replaceFirst('v=1', 'v=2');
      final badVerRes = await ConnectDeepLinkService.validateUri(
        badVer,
        nowSec: nowSec,
      );
      expect(badVerRes.isValid, isFalse);
      expect(badVerRes.errorCode, ConnectDeepLinkErrorCode.unsupportedVersion);
    });

    test('receives cold-start getInitialLink and warm-start onDeepLink over MethodChannel',
        () async {
      const channel = MethodChannel('com.example.paws_music/deep_link_test');
      final nowSec = DateTime.now().millisecondsSinceEpoch ~/ 1000;
      final coldUri = await _makeValidPairingUri(expSec: nowSec + 300);
      final warmUri = await _makeValidPairingUri(expSec: nowSec + 300);

      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (MethodCall call) async {
        if (call.method == 'getInitialLink') return coldUri;
        return null;
      });
      addTearDown(() {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, null);
      });

      final service = ConnectDeepLinkService(channel: channel);
      addTearDown(service.dispose);

      final received = <String>[];
      final sub = service.incomingUriStream.listen(received.add);
      addTearDown(sub.cancel);

      await service.start();
      await Future<void>.delayed(const Duration(milliseconds: 10));
      expect(received, <String>[coldUri]);

      // Simulate native Android warm-start onNewIntent -> onDeepLink
      final codec = const StandardMethodCodec();
      final encoded = codec.encodeMethodCall(MethodCall('onDeepLink', warmUri));
      await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .handlePlatformMessage(channel.name, encoded, (_) {});
      await Future<void>.delayed(const Duration(milliseconds: 10));

      expect(received, <String>[coldUri, warmUri]);
    });
  });

  group('Phase 3 A.2 & D — ConnectDeviceSheet confirmation dialog & LAN fallback UX',
      () {
    Future<_RecordingConnectNotifier> pumpDeepLinkSheet(
      WidgetTester tester, {
      required ConnectSessionState initialState,
      required AppLanguage language,
      String? initialPairingUri,
      bool autoPrompt = true,
    }) async {
      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final recorder = _RecordingConnectNotifier(initialState);
      await tester.pumpWidget(
        ProviderScope(
          key: UniqueKey(),
          overrides: [
            settingsRepositoryProvider.overrideWithValue(settingsRepo),
            appearanceSettingsProvider.overrideWith(_StubAppearanceNotifier.new),
            appLanguageProvider.overrideWith(
              () => _StubLanguageNotifier(language),
            ),
            deviceTierProvider.overrideWith((ref) async => DeviceTier.flagship),
            fasterGlassProvider.overrideWith(_StubFasterGlassNotifier.new),
            connectKeyStoreProvider.overrideWithValue(
              ConnectKeyStore(secureStorage: InMemoryYouTubeSecureStorage()),
            ),
            connectProvider.overrideWith(() => recorder),
          ],
          child: MaterialApp(
            theme: AppTheme.darkTheme,
            builder: (ctx, child) => MediaQuery(
              data: MediaQuery.of(ctx).copyWith(
                textScaler: const TextScaler.linear(1.3),
              ),
              child: child!,
            ),
            home: Scaffold(
              body: Builder(
                builder: (ctx) => Center(
                  child: ElevatedButton(
                    key: const ValueKey('open_deeplink_sheet'),
                    onPressed: () => showConnectDeviceSheet(
                      ctx,
                      initialPairingUri: initialPairingUri,
                      autoPromptPairConfirmation: autoPrompt,
                    ),
                    child: const Text('Open'),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('open_deeplink_sheet')));
      await tester.pumpAndSettle();
      return recorder;
    }

    testWidgets(
        'already-paired Hub requires explicit confirmation before replacing; Cancel preserves existing Hub',
        (tester) async {
      final nowSec = DateTime.now().millisecondsSinceEpoch ~/ 1000;
      final incomingUri = await _makeValidPairingUri(expSec: nowSec + 300);
      final parsed = await ConnectPairingUri.tryParse(incomingUri);
      final rawSecret = ConnectCrypto.base64UrlNoPadEncode(parsed!.kMaster);

      const existingState = ConnectSessionState(
        status: ConnectConnectionStatus.connected,
        hubId: 'K8yqLXU0CJxI_kt4pPSfcg',
        deviceId: 'dev_android_1',
        relayOrigin: SettingsRepository.defaultJamRelayUrl,
      );

      // 1. Cancel must NOT overwrite existing Hub
      final recCancel = await pumpDeepLinkSheet(
        tester,
        initialState: existingState,
        language: AppLanguage.en,
        initialPairingUri: incomingUri,
      );
      expect(
        find.byKey(const ValueKey('connect_deeplink_confirm_dialog')),
        findsOneWidget,
      );
      expect(find.text('Switch Pawse Connect Hub?'), findsOneWidget);
      // Never expose raw secret in dialog text
      expect(find.textContaining(rawSecret), findsNothing);

      await tester.tap(find.byKey(const ValueKey('connect_deeplink_cancel_button')));
      await tester.pumpAndSettle();
      expect(recCancel.pairedUris, isEmpty);
      expect(tester.takeException(), isNull);

      // 2. Explicit Confirm (Vietnamese) proceeds with pairing
      final recConfirm = await pumpDeepLinkSheet(
        tester,
        initialState: existingState,
        language: AppLanguage.vi,
        initialPairingUri: incomingUri,
      );
      expect(find.text('Chuyển đổi Pawse Connect Hub?'), findsOneWidget);
      await tester
          .tap(find.byKey(const ValueKey('connect_deeplink_confirm_button')));
      await tester.pumpAndSettle();
      expect(recConfirm.pairedUris, <String>[incomingUri]);
      expect(tester.takeException(), isNull);
    });

    testWidgets(
        'expired deep-link rejects cleanly without dialog and LAN fallback notice renders EN & VI with 0 overflow',
        (tester) async {
      final nowSec = DateTime.now().millisecondsSinceEpoch ~/ 1000;
      final expiredUri = await _makeValidPairingUri(expSec: nowSec - 600);

      final rec = await pumpDeepLinkSheet(
        tester,
        initialState: const ConnectSessionState(),
        language: AppLanguage.vi,
        initialPairingUri: expiredUri,
      );
      expect(
        find.byKey(const ValueKey('connect_deeplink_confirm_dialog')),
        findsNothing,
      );
      expect(rec.pairedUris, isEmpty);
      expect(tester.takeException(), isNull);

      // LAN fallback timeout banner renders cleanly in EN & VI at 360x800 1.3x
      for (final lang in <AppLanguage>[AppLanguage.en, AppLanguage.vi]) {
        await pumpDeepLinkSheet(
          tester,
          initialState: const ConnectSessionState(
            status: ConnectConnectionStatus.connected,
            hubId: 'K8yqLXU0CJxI_kt4pPSfcg',
            deviceId: 'dev_android_1',
            relayOrigin: SettingsRepository.defaultJamRelayUrl,
            lanFallbackReason: ConnectLanFallbackReason.timeout,
          ),
          language: lang,
          autoPrompt: false,
        );
        final strings = AppStrings.of(lang);
        expect(find.text(strings.connectLanFallbackTimeout), findsOneWidget);
        expect(tester.takeException(), isNull);
      }
    });
  });
}
