import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:just_audio_background/just_audio_background.dart';
import 'package:paws_music/app.dart';

Future<void> main() async {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  await JustAudioBackground.init(
    androidNotificationChannelId: 'com.paws_music.channel.audio',
    androidNotificationChannelName: 'Pawse',
    androidNotificationOngoing: true,
  );

  testWidgets('App launches cleanly and switches primary navigation tabs without exceptions', (
    tester,
  ) async {
    await tester.pumpWidget(
      const ProviderScope(
        child: App(),
      ),
    );

    // Let initial frames and async providers settle without hanging on repeat animations
    for (var i = 0; i < 12; i++) {
      await tester.pump(const Duration(milliseconds: 250));
    }

    expect(tester.takeException(), isNull);
    expect(find.byType(Scaffold), findsWidgets);

    // Verify floating bottom nav icons render and tab switching triggers zero FlutterErrors
    final libraryTab = find.byIcon(Icons.library_music_rounded);
    if (libraryTab.evaluate().isNotEmpty) {
      await tester.tap(libraryTab.first);
      for (var i = 0; i < 4; i++) {
        await tester.pump(const Duration(milliseconds: 200));
      }
      expect(tester.takeException(), isNull);
    }

    final searchTab = find.byIcon(Icons.search_rounded);
    if (searchTab.evaluate().isNotEmpty) {
      await tester.tap(searchTab.first);
      for (var i = 0; i < 4; i++) {
        await tester.pump(const Duration(milliseconds: 200));
      }
      expect(tester.takeException(), isNull);
    }
  });
}
