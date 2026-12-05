import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:just_audio_background/just_audio_background.dart';

import 'app.dart';
import 'core/services/diagnostics/crash_reporter.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await CrashReporter.instance.install();

  // Performance: Limit image cache size to 250 images and 80MB to prevent OOM
  PaintingBinding.instance.imageCache.maximumSize = 250;
  PaintingBinding.instance.imageCache.maximumSizeBytes = 80 << 20; // 80 MB

  await JustAudioBackground.init(
    androidNotificationChannelId: 'com.paws_music.channel.audio',
    androidNotificationChannelName: 'Pawse',
    androidNotificationOngoing: true,
  );

  runApp(
    const ProviderScope(
      child: App(),
    ),
  );
}
