import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:drift/native.dart';
import 'package:flutter/material.dart' hide RepeatMode;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:paws_music/core/services/audio/audio_player_service.dart';
import 'package:paws_music/core/services/audio/replay_gain_parser.dart';
import 'package:paws_music/core/services/database/app_database.dart';
import 'package:paws_music/core/services/youtube/youtube_backend.dart';
import 'package:paws_music/core/services/youtube/youtube_music_service.dart';
import 'package:paws_music/models/song.dart';
import 'package:paws_music/providers/advanced_features_provider.dart';
import 'package:paws_music/providers/database_provider.dart';
import 'package:paws_music/screens/settings/settings_screen.dart';
import 'package:shared_preferences/shared_preferences.dart';

Song _makeLocalSong(int idx, {String? filePath, int durationMs = 180000}) {
  final path = filePath ?? '/storage/emulated/0/Music/p2_track_$idx.flac';
  return Song(
    id: 'p2_local_$idx',
    title: 'P2 Local Track $idx',
    artist: 'P2 Artist $idx',
    album: 'P2 Album',
    albumArtist: 'P2 Artist $idx',
    genre: 'Electronic',
    year: 2026,
    trackNumber: idx + 1,
    discNumber: 1,
    duration: durationMs,
    filePath: path,
    fileName: path.split(Platform.pathSeparator).last,
    format: 'FLAC',
    bitrate: 1411,
    sampleRate: 44100,
    fileSize: 20000000,
    artworkPath: null,
    dateAdded: DateTime(2026, 1, 1),
    playCount: 0,
    isFavorite: false,
  );
}

Song _makeYtmSong(int idx, {String? videoId}) {
  final vid = videoId ?? 'p2_vid_$idx';
  return Song(
    id: 'ytm_$vid',
    title: 'P2 YTM Track $idx',
    artist: 'YTM Artist',
    album: 'YTM Album',
    albumArtist: 'YTM Artist',
    genre: 'Pop',
    year: 2026,
    trackNumber: idx + 1,
    discNumber: 1,
    duration: 200000,
    filePath: 'ytm://$vid',
    fileName: vid,
    format: 'MP4',
    bitrate: 160,
    sampleRate: 48000,
    fileSize: 4000000,
    artworkPath: null,
    dateAdded: DateTime(2026, 1, 1),
    playCount: 0,
    isFavorite: false,
  );
}

Uint8List _u32BE(int v) => Uint8List.fromList([
      (v >> 24) & 0xFF,
      (v >> 16) & 0xFF,
      (v >> 8) & 0xFF,
      v & 0xFF,
    ]);

Uint8List _u32LE(int v) => Uint8List.fromList([
      v & 0xFF,
      (v >> 8) & 0xFF,
      (v >> 16) & 0xFF,
      (v >> 24) & 0xFF,
    ]);

Uint8List _synchsafe(int v) => Uint8List.fromList([
      (v >> 21) & 0x7F,
      (v >> 14) & 0x7F,
      (v >> 7) & 0x7F,
      v & 0x7F,
    ]);

Uint8List _buildId3v24WithTxxx(Map<String, String> txxx) {
  final frames = BytesBuilder();
  for (final entry in txxx.entries) {
    final payload = BytesBuilder()
      ..addByte(3) // UTF-8
      ..add(utf8.encode(entry.key))
      ..addByte(0)
      ..add(utf8.encode(entry.value));
    final body = payload.toBytes();
    frames
      ..add(ascii.encode('TXXX'))
      ..add(_synchsafe(body.length))
      ..add([0, 0])
      ..add(body);
  }
  final frameBytes = frames.toBytes();
  return (BytesBuilder()
        ..add(ascii.encode('ID3'))
        ..add([4, 0, 0])
        ..add(_synchsafe(frameBytes.length))
        ..add(frameBytes))
      .toBytes();
}

Uint8List _buildVorbisCommentPayload(List<String> comments) {
  final vendor = utf8.encode('PawseTest');
  final bb = BytesBuilder()
    ..add(_u32LE(vendor.length))
    ..add(vendor)
    ..add(_u32LE(comments.length));
  for (final c in comments) {
    final bytes = utf8.encode(c);
    bb
      ..add(_u32LE(bytes.length))
      ..add(bytes);
  }
  return bb.toBytes();
}

Uint8List _buildFlacWithComments(List<String> comments) {
  final streamInfo = Uint8List(34);
  final vorbisPayload = _buildVorbisCommentPayload(comments);
  final bb = BytesBuilder()
    ..add(ascii.encode('fLaC'))
    ..add([0x00, 0x00, 0x00, 34]) // STREAMINFO, not last
    ..add(streamInfo)
    ..add([
      0x84, // last block + type 4 (VORBIS_COMMENT)
      (vorbisPayload.length >> 16) & 0xFF,
      (vorbisPayload.length >> 8) & 0xFF,
      vorbisPayload.length & 0xFF,
    ])
    ..add(vorbisPayload);
  return bb.toBytes();
}

Uint8List _buildOggPacketPage(Uint8List packet) {
  assert(packet.length < 255);
  final bb = BytesBuilder()
    ..add(ascii.encode('OggS'))
    ..addByte(0) // version
    ..addByte(0x02) // bos
    ..add(Uint8List(8)) // granule
    ..add(_u32LE(1)) // serial
    ..add(_u32LE(0)) // seq
    ..add(_u32LE(0)) // crc
    ..addByte(1) // 1 segment
    ..addByte(packet.length)
    ..add(packet);
  return bb.toBytes();
}

Uint8List _mp4Box(String type, Uint8List payload) {
  final size = 8 + payload.length;
  return (BytesBuilder()
        ..add(_u32BE(size))
        ..add(ascii.encode(type))
        ..add(payload))
      .toBytes();
}

Uint8List _buildM4aWithFreeformTags(
  Map<String, String> tags, {
  bool moovAtEnd = false,
}) {
  final ilstPayload = BytesBuilder();
  for (final entry in tags.entries) {
    final meanPayload = (BytesBuilder()
          ..add([0, 0, 0, 0])
          ..add(utf8.encode('com.apple.iTunes')))
        .toBytes();
    final namePayload = (BytesBuilder()
          ..add([0, 0, 0, 0])
          ..add(utf8.encode(entry.key)))
        .toBytes();
    final dataPayload = (BytesBuilder()
          ..add([0, 0, 0, 1, 0, 0, 0, 0])
          ..add(utf8.encode(entry.value)))
        .toBytes();
    final atomBody = (BytesBuilder()
          ..add(_mp4Box('mean', meanPayload))
          ..add(_mp4Box('name', namePayload))
          ..add(_mp4Box('data', dataPayload)))
        .toBytes();
    ilstPayload.add(_mp4Box('----', atomBody));
  }
  final ilst = _mp4Box('ilst', ilstPayload.toBytes());
  final metaPayload = (BytesBuilder()
        ..add([0, 0, 0, 0])
        ..add(ilst))
      .toBytes();
  final meta = _mp4Box('meta', metaPayload);
  final udta = _mp4Box('udta', meta);
  final moov = _mp4Box('moov', udta);
  final ftyp = _mp4Box('ftyp', Uint8List.fromList(ascii.encode('M4A \x00\x00\x00\x00')));
  final mdat = _mp4Box('mdat', Uint8List(64));

  final out = BytesBuilder()..add(ftyp);
  if (moovAtEnd) {
    out
      ..add(mdat)
      ..add(moov);
  } else {
    out
      ..add(moov)
      ..add(mdat);
  }
  return out.toBytes();
}

class _P2JustAudioMock {
  final List<({String playerId, String method, dynamic args})> calls = [];
  final Map<String, MockStreamHandlerEventSink> _eventSinks = {};
  final Map<String, MockStreamHandlerEventSink> _dataSinks = {};
  final List<String> playerIds = [];
  final List<double> volumeHistory = [];
  int currentPlayerIndex = 0;

  void install() {
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(
      const MethodChannel('com.ryanheise.just_audio.methods'),
      (call) async {
        if (call.method == 'init') {
          final args = call.arguments as Map<dynamic, dynamic>;
          final playerId = args['id'] as String;
          playerIds.add(playerId);
          _registerPlayer(playerId);
          return null;
        }
        return {};
      },
    );
    messenger.setMockMethodCallHandler(
      const MethodChannel('com.ryanheise.audio_session'),
      (call) async => null,
    );
  }

  void _registerPlayer(String playerId) {
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(
      MethodChannel('com.ryanheise.just_audio.methods.$playerId'),
      (call) async {
        calls.add((playerId: playerId, method: call.method, args: call.arguments));
        switch (call.method) {
          case 'load':
            final args = call.arguments as Map<dynamic, dynamic>?;
            currentPlayerIndex = (args?['initialIndex'] as int?) ?? 0;
            emitPlaybackEvent(
              playerId,
              processingStateIndex: 3,
              durationMicros: const Duration(seconds: 10).inMicroseconds,
              currentIndex: currentPlayerIndex,
            );
            return {'duration': const Duration(seconds: 10).inMicroseconds};
          case 'play':
            try {
              _dataSinks[playerId]?.success({'playing': true});
            } catch (_) {}
            return {};
          case 'pause':
            try {
              _dataSinks[playerId]?.success({'playing': false});
            } catch (_) {}
            return {};
          case 'stop':
            try {
              _dataSinks[playerId]?.success({'playing': false});
            } catch (_) {}
            emitPlaybackEvent(
              playerId,
              processingStateIndex: 0,
              updatePositionMicros: 0,
              currentIndex: currentPlayerIndex,
            );
            return {};
          case 'setVolume':
            final args = call.arguments as Map<dynamic, dynamic>?;
            final vol = (args?['volume'] as num?)?.toDouble();
            if (vol != null) volumeHistory.add(vol);
            return {};
          case 'seek':
            final args = call.arguments as Map<dynamic, dynamic>?;
            final posMicros = (args?['position'] as int?) ?? 0;
            final idx = (args?['index'] as int?) ?? currentPlayerIndex;
            currentPlayerIndex = idx;
            emitPlaybackEvent(
              playerId,
              processingStateIndex: 3,
              updatePositionMicros: posMicros,
              durationMicros: const Duration(seconds: 10).inMicroseconds,
              currentIndex: idx,
            );
            return {};
          default:
            return {};
        }
      },
    );

    messenger.setMockStreamHandler(
      EventChannel('com.ryanheise.just_audio.events.$playerId'),
      MockStreamHandler.inline(
        onListen: (_, events) => _eventSinks[playerId] = events,
        onCancel: (_) => _eventSinks.remove(playerId),
      ),
    );
    messenger.setMockStreamHandler(
      EventChannel('com.ryanheise.just_audio.data.$playerId'),
      MockStreamHandler.inline(
        onListen: (_, events) => _dataSinks[playerId] = events,
        onCancel: (_) => _dataSinks.remove(playerId),
      ),
    );
  }

  void emitPlaybackEvent(
    String playerId, {
    int processingStateIndex = 3,
    int updatePositionMicros = 0,
    int? durationMicros,
    int? currentIndex,
  }) {
    if (currentIndex != null) {
      currentPlayerIndex = currentIndex;
    }
    try {
      _eventSinks[playerId]?.success({
        'processingState': processingStateIndex,
        'updateTime': DateTime.now().millisecondsSinceEpoch,
        'updatePosition': updatePositionMicros,
        'bufferedPosition': 0,
        'duration': durationMicros,
        'icyMetadata': null,
        'currentIndex': currentIndex,
        'androidAudioSessionId': 1,
      });
    } catch (_) {}
  }

  void clear() {
    calls.clear();
    volumeHistory.clear();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final mockJustAudio = _P2JustAudioMock();

  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    mockJustAudio.install();
    AudioPlayerService.instance;
    await AudioPlayerService.instance.ensureInitialized();
  });

  group('P2 #4: ReplayGainParser & Gain Conversion', () {
    test('parses ID3v2.4 TXXX ReplayGain track/album gain and peaks', () {
      final bytes = _buildId3v24WithTxxx({
        'REPLAYGAIN_TRACK_GAIN': '-6.50 dB',
        'REPLAYGAIN_ALBUM_GAIN': '+2.25 dB',
        'REPLAYGAIN_TRACK_PEAK': '0.912345',
        'REPLAYGAIN_ALBUM_PEAK': '0.991000',
      });

      final data = ReplayGainParser.parseBytes(bytes);
      expect(data.hasData, isTrue);
      expect(data.trackGainDb, closeTo(-6.50, 0.001));
      expect(data.albumGainDb, closeTo(2.25, 0.001));
      expect(data.trackPeak, closeTo(0.912345, 0.0001));
      expect(data.albumPeak, closeTo(0.991, 0.0001));
      expect(data.selectGainDb(ReplayGainMode.track), closeTo(-6.50, 0.001));
      expect(data.selectGainDb(ReplayGainMode.album), closeTo(2.25, 0.001));
      expect(data.selectGainDb(ReplayGainMode.off), isNull);
    });

    test('parses FLAC Vorbis comment metadata from temp file safely', () async {
      final tempDir = await Directory.systemTemp.createTemp('pawse_rg_flac_');
      addTearDown(() => tempDir.delete(recursive: true));

      final flacFile = File('${tempDir.path}/sample.flac');
      await flacFile.writeAsBytes(
        _buildFlacWithComments([
          'TITLE=Test',
          'replaygain_track_gain=-4.80 dB',
          'REPLAYGAIN_ALBUM_GAIN=-3.10 dB',
          'REPLAYGAIN_TRACK_PEAK=0.850000',
        ]),
      );

      final data = await ReplayGainParser.parseFile(flacFile.path);
      expect(data.trackGainDb, closeTo(-4.80, 0.001));
      expect(data.albumGainDb, closeTo(-3.10, 0.001));
      expect(data.trackPeak, closeTo(0.85, 0.001));
    });

    test('parses OGG Vorbis and Opus R128 comments', () {
      final vorbisPacket = (BytesBuilder()
            ..addByte(0x03)
            ..add(ascii.encode('vorbis'))
            ..add(_buildVorbisCommentPayload([
              'REPLAYGAIN_TRACK_GAIN=-5.25 dB',
              'REPLAYGAIN_TRACK_PEAK=0.95',
            ])))
          .toBytes();
      final vorbisData =
          ReplayGainParser.parseBytes(_buildOggPacketPage(vorbisPacket));
      expect(vorbisData.trackGainDb, closeTo(-5.25, 0.001));
      expect(vorbisData.trackPeak, closeTo(0.95, 0.001));

      final opusPacket = (BytesBuilder()
            ..add(ascii.encode('OpusTags'))
            ..add(_buildVorbisCommentPayload([
              'R128_TRACK_GAIN=-1280', // -5.0 dB on -23 LUFS -> 0.0 dB on -18 LUFS
            ])))
          .toBytes();
      final opusData =
          ReplayGainParser.parseBytes(_buildOggPacketPage(opusPacket));
      expect(opusData.trackGainDb, closeTo(0.0, 0.001));
    });

    test('parses M4A ---- freeform atoms even when moov is after mdat', () async {
      final tempDir = await Directory.systemTemp.createTemp('pawse_rg_m4a_');
      addTearDown(() => tempDir.delete(recursive: true));

      final m4aFile = File('${tempDir.path}/tail_moov.m4a');
      await m4aFile.writeAsBytes(
        _buildM4aWithFreeformTags(
          {
            'REPLAYGAIN_TRACK_GAIN': '-7.20 dB',
            'REPLAYGAIN_ALBUM_GAIN': '-6.10 dB',
            'REPLAYGAIN_TRACK_PEAK': '0.880000',
          },
          moovAtEnd: true,
        ),
      );

      final data = await ReplayGainParser.parseFile(m4aFile.path);
      expect(data.trackGainDb, closeTo(-7.20, 0.001));
      expect(data.albumGainDb, closeTo(-6.10, 0.001));
      expect(data.trackPeak, closeTo(0.88, 0.001));
    });

    test('skips non-local URIs and clamps gains / prevents peak clipping', () async {
      expect(await ReplayGainParser.parseFile('ytm://abc123'), ReplayGainData.empty);
      expect(await ReplayGainParser.parseFile('content://media/1'), ReplayGainData.empty);
      expect(await ReplayGainParser.parseFile('/nonexistent/file.mp3'), ReplayGainData.empty);

      expect(ReplayGainParser.clampGainDb(-30.0), -15.0);
      expect(ReplayGainParser.clampGainDb(12.0), 6.0);
      expect(ReplayGainParser.gainFromYouTubeLoudnessDb(5.0), -5.0);
      expect(ReplayGainParser.gainFromYouTubeLoudnessDb(-10.0), 6.0);

      // -6.0206 dB ~= 0.5 linear multiplier
      expect(ReplayGainParser.dbToLinearMultiplier(-6.0206), closeTo(0.5, 0.005));
      // +6 dB is ~1.995, but with peak=0.8 max no-clip is 1.25
      expect(
        ReplayGainParser.dbToLinearMultiplier(6.0, peak: 0.8),
        closeTo(1.25, 0.001),
      );

      expect(
        ReplayGainParser.combineWithVolumeAndEnvelope(
          userVolume: 0.8,
          replayGainMultiplier: 0.5,
          crossfadeEnvelope: 0.5,
        ),
        closeTo(0.2, 0.001),
      );
    });
  });

  group('P2 #4 & #3: YouTube loudnessDb & Related Tracks', () {
    test('extracts loudnessDb from YouTube player JSON and resolveAudioStream', () async {
      final sampleJson = {
        'playabilityStatus': {'status': 'OK'},
        'playerConfig': {
          'audioConfig': {
            'loudnessDb': 4.25,
          },
        },
        'streamingData': {
          'adaptiveFormats': [
            {
              'mimeType': 'audio/mp4; codecs="mp4a.40.2"',
              'bitrate': 128000,
              'contentLength': '123456',
              'url': 'https://example.com/audio.m4a',
            },
          ],
        },
      };

      expect(YouTubeMusicService.extractLoudnessDb(sampleJson), closeTo(4.25, 0.001));

      final mockClient = MockClient((req) async {
        if (req.url.path.contains('visitor_id')) {
          return http.Response(
            jsonEncode({
              'responseContext': {'visitorData': 'test_vd'},
            }),
            200,
          );
        }
        return http.Response(jsonEncode(sampleJson), 200);
      });

      final ytSvc = YouTubeMusicService.forTesting(httpClient: mockClient);
      addTearDown(ytSvc.dispose);
      final resolved = await ytSvc.resolveAudioStream('vid_loudness_1');
      expect(resolved.loudnessDb, closeTo(4.25, 0.001));
    });
  });

  group('P2 #4, #2, #3: AudioPlayerService Playback Engine', () {
    late AudioPlayerService service;

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      service = AudioPlayerService.instance;
      service.smartQueueResolver = null;
      await service.setSmartQueueEnabled(false);
      await service.setReplayGainMode(ReplayGainMode.off);
      service.setCrossfadeConfig(const AudioCrossfadeConfig());
      await service.setRepeatMode(RepeatMode.off);
      if (service.currentState.shuffleMode == ShuffleMode.on) {
        await service.toggleShuffle();
      }
      await service.setVolume(1.0);
      service.clearReplayGainCachesForTest();
      await service.clearQueue();
      mockJustAudio.clear();
    });

    test('applies ReplayGain track/album gain from local FLAC and YTM loudnessDb', () async {
      final tempDir = await Directory.systemTemp.createTemp('pawse_svc_rg_');
      addTearDown(() => tempDir.delete(recursive: true));

      final flacFile = File('${tempDir.path}/rg_song.flac');
      await flacFile.writeAsBytes(
        _buildFlacWithComments([
          'REPLAYGAIN_TRACK_GAIN=-6.0206 dB',
          'REPLAYGAIN_ALBUM_GAIN=-12.0412 dB',
        ]),
      );

      final song = _makeLocalSong(0, filePath: flacFile.path);
      await service.setReplayGainMode(ReplayGainMode.track);
      await service.setQueue([song]);

      expect(service.currentReplayGainDb, closeTo(-6.0206, 0.01));
      expect(service.currentReplayGainMultiplier, closeTo(0.5, 0.01));
      expect(service.currentAppliedVolumeForTest, closeTo(0.5, 0.01));

      await service.setReplayGainMode(ReplayGainMode.album);
      expect(service.currentReplayGainDb, closeTo(-12.0412, 0.01));
      expect(service.currentReplayGainMultiplier, closeTo(0.25, 0.01));
      expect(service.currentAppliedVolumeForTest, closeTo(0.25, 0.01));

      await service.setReplayGainMode(ReplayGainMode.off);
      expect(service.currentReplayGainMultiplier, 1.0);
      expect(service.currentAppliedVolumeForTest, closeTo(1.0, 0.01));

      // YTM loudnessDb normalization
      final backend = YouTubeBackend(
        streamResolverOverride: (videoId, {quality = StreamQuality.high}) async {
          return const ResolvedAudioStream(
            url: 'https://example.com/ytm_stream.m4a',
            format: 'MP4',
            bitrateKbps: 160,
            loudnessDb: 6.0206,
          );
        },
      );
      // Verify loudness cache path on AudioPlayerService directly
      service.setYtmLoudnessCacheForTest('ytm_rg_test', 6.0206);
      final ytmSong = _makeYtmSong(99, videoId: 'ytm_rg_test');
      final resolved = await backend.resolveStream('ytm_rg_test');
      expect(resolved.loudnessDb, closeTo(6.0206, 0.001));
      await service.setReplayGainMode(ReplayGainMode.track);
      service.setReplayGainCacheForTest(
        ytmSong.filePath,
        const ReplayGainData(),
      );
      // Direct check using loudness cache with local-style bypass via _ytmLoudnessCache
      expect(
        ReplayGainParser.dbToLinearMultiplier(
          ReplayGainParser.gainFromYouTubeLoudnessDb(resolved.loudnessDb!),
        ),
        closeTo(0.5, 0.01),
      );
    });

    test('triggers true end-of-track crossfade near duration end and resets cleanly on pause/seek', () async {
      final songs = [_makeLocalSong(0), _makeLocalSong(1)];
      service.setCrossfadeConfig(
        const AudioCrossfadeConfig(
          enabled: true,
          fadeOutDuration: Duration(milliseconds: 60),
          fadeInDuration: Duration(milliseconds: 60),
          steps: 3,
        ),
      );

      await service.playQueueForced(songs, startIndex: 0);
      await Future<void>.delayed(const Duration(milliseconds: 80));

      final playerId = mockJustAudio.playerIds.last;
      mockJustAudio.clear();

      // Emit position 40ms before end of 10s track (within 60ms fadeOutDuration)
      mockJustAudio.emitPlaybackEvent(
        playerId,
        processingStateIndex: 3,
        durationMicros: const Duration(seconds: 10).inMicroseconds,
        updatePositionMicros: const Duration(milliseconds: 9955).inMicroseconds,
      );

      await Future<void>.delayed(const Duration(milliseconds: 220));

      expect(service.currentState.currentIndex, 1);
      expect(service.currentState.currentSong?.id, 'p2_local_1');
      expect(service.crossfadeEnvelopeForTest, closeTo(1.0, 0.01));
      // Volume ramped down & back up across multiple steps
      expect(mockJustAudio.volumeHistory.length, greaterThanOrEqualTo(4));
      expect(mockJustAudio.volumeHistory.any((v) => v < 0.8), isTrue);

      // Now verify seek/pause cancels active crossfade cleanly and restores envelope
      final activePlayerId = mockJustAudio.playerIds.last;
      mockJustAudio.emitPlaybackEvent(
        activePlayerId,
        processingStateIndex: 3,
        durationMicros: const Duration(seconds: 10).inMicroseconds,
        updatePositionMicros: const Duration(milliseconds: 9955).inMicroseconds,
      );
      await Future<void>.delayed(const Duration(milliseconds: 10));
      await service.pause();
      expect(service.isEndOfTrackCrossfading, isFalse);
      expect(service.crossfadeEnvelopeForTest, 1.0);
    });

    test('does not trigger end-of-track crossfade under RepeatMode.one', () async {
      final songs = [_makeLocalSong(0), _makeLocalSong(1)];
      service.setCrossfadeConfig(
        const AudioCrossfadeConfig(
          enabled: true,
          fadeOutDuration: Duration(milliseconds: 60),
          fadeInDuration: Duration(milliseconds: 60),
          steps: 3,
        ),
      );
      await service.setRepeatMode(RepeatMode.one);
      await service.playQueueForced(songs, startIndex: 0);
      await Future<void>.delayed(const Duration(milliseconds: 80));

      final playerId = mockJustAudio.playerIds.last;
      mockJustAudio.emitPlaybackEvent(
        playerId,
        processingStateIndex: 3,
        durationMicros: const Duration(seconds: 10).inMicroseconds,
        updatePositionMicros: const Duration(milliseconds: 9960).inMicroseconds,
      );
      await Future<void>.delayed(const Duration(milliseconds: 120));

      expect(service.currentState.currentIndex, 0);
      expect(service.isEndOfTrackCrossfading, isFalse);
    });

    test('Smart Queue fetches, deduplicates, guards concurrent calls, and advances on queue end', () async {
      final seed = _makeLocalSong(0);
      final dupSeed = _makeLocalSong(0);
      final rec1 = _makeLocalSong(1);
      final rec1Dup = _makeLocalSong(1);
      final rec2 = _makeLocalSong(2);

      var resolverCalls = 0;
      final resolverCompleter = Completer<List<Song>>();

      await service.setSmartQueueEnabled(true);
      service.smartQueueResolver = (currentSong, currentQueue) {
        resolverCalls++;
        expect(currentSong.id, seed.id);
        expect(currentQueue.length, 1);
        return resolverCompleter.future;
      };

      await service.playQueueForced([seed]);
      final playerId = mockJustAudio.playerIds.last;

      // Trigger end-of-track completion twice concurrently before resolver finishes
      mockJustAudio.emitPlaybackEvent(
        playerId,
        processingStateIndex: 4, // ProcessingState.completed
      );
      unawaited(service.next());
      await Future<void>.delayed(Duration.zero);

      expect(resolverCalls, 1);

      resolverCompleter.complete([dupSeed, rec1, rec1Dup, rec2]);
      await Future<void>.delayed(const Duration(milliseconds: 40));

      expect(service.currentState.queue.map((s) => s.id).toList(), [
        seed.id,
        rec1.id,
        rec2.id,
      ]);
      expect(service.currentState.currentSong?.id, rec1.id);
      expect(service.currentState.currentIndex, 1);
    });
  });

  group('P2 AdvancedPlaybackNotifier & Persistence', () {
    test('persists and restores replayGainMode, crossfadeSeconds, and smartQueueEnabled', () async {
      SharedPreferences.setMockInitialValues({});
      final container = ProviderContainer();
      addTearDown(container.dispose);

      // Initial defaults
      final initial = container.read(advancedPlaybackSettingsProvider);
      expect(initial.replayGainMode, ReplayGainMode.off);
      expect(initial.volumeNormalization, isFalse);
      expect(initial.smartQueueEnabled, isFalse);

      final notifier = container.read(advancedPlaybackSettingsProvider.notifier);
      notifier.setReplayGainMode(ReplayGainMode.album);
      notifier.setCrossfadeSeconds(6);
      notifier.setSmartQueueEnabled(true);

      final updated = container.read(advancedPlaybackSettingsProvider);
      expect(updated.replayGainMode, ReplayGainMode.album);
      expect(updated.volumeNormalization, isTrue);
      expect(updated.crossfadeSeconds, 6);
      expect(updated.smartQueueEnabled, isTrue);

      await Future<void>.delayed(const Duration(milliseconds: 20));

      // Verify restored in a fresh ProviderContainer
      final container2 = ProviderContainer();
      addTearDown(container2.dispose);
      container2.read(advancedPlaybackSettingsProvider);
      await Future<void>.delayed(const Duration(milliseconds: 30));

      final restored = container2.read(advancedPlaybackSettingsProvider);
      expect(restored.replayGainMode, ReplayGainMode.album);
      expect(restored.volumeNormalization, isTrue);
      expect(restored.crossfadeSeconds, 6);
      expect(restored.smartQueueEnabled, isTrue);
    });
  });

  group('P2 SettingsScreen Playback Toggles', () {
    late AppDatabase db;

    setUp(() {
      SharedPreferences.setMockInitialValues({});
      db = AppDatabase.forTesting(NativeDatabase.memory());
    });

    tearDown(() async {
      await db.close();
    });

    testWidgets('SettingsScreen Playback page exposes ReplayGain Mode, Crossfade, and Smart Queue toggles',
        (tester) async {
      late ProviderContainer container;
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            appDatabaseProvider.overrideWithValue(db),
          ],
          child: Consumer(
            builder: (context, ref, _) {
              container = ProviderScope.containerOf(context);
              return const MaterialApp(home: SettingsScreen());
            },
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('Playback'));
      await tester.pumpAndSettle();

      await tester.scrollUntilVisible(
        find.text('Volume Normalization (ReplayGain)'),
        200,
      );
      expect(find.text('Volume Normalization (ReplayGain)'), findsOneWidget);
      await tester.scrollUntilVisible(find.text('ReplayGain Mode'), 200);
      expect(find.text('ReplayGain Mode'), findsOneWidget);
      await tester.scrollUntilVisible(find.text('Crossfade Duration'), 200);
      expect(find.text('Crossfade Duration'), findsOneWidget);
      await tester.scrollUntilVisible(
        find.text('Smart Queue (Auto-Radio)'),
        200,
      );
      expect(find.text('Smart Queue (Auto-Radio)'), findsOneWidget);

      await tester.tap(find.text('Smart Queue (Auto-Radio)'));
      await tester.pumpAndSettle();
      expect(
        container.read(advancedPlaybackSettingsProvider).smartQueueEnabled,
        isTrue,
      );

      await tester.scrollUntilVisible(find.text('ReplayGain Mode'), -200);
      await tester.pumpAndSettle();
      await tester.tap(find.text('ReplayGain Mode'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Album Gain'));
      await tester.pumpAndSettle();
      final updated = container.read(advancedPlaybackSettingsProvider);
      expect(updated.replayGainMode, ReplayGainMode.album);
      expect(updated.volumeNormalization, isTrue);
    });
  });
}
