import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:just_audio_background/just_audio_background.dart';

import 'app.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();

  // Performance: Limit image cache size to 250 images and 80MB to prevent OOM
  PaintingBinding.instance.imageCache.maximumSize = 250;
  PaintingBinding.instance.imageCache.maximumSizeBytes = 80 << 20; // 80 MB

  await JustAudioBackground.init(
    androidNotificationChannelId: 'com.paws_music.channel.audio',
    androidNotificationChannelName: 'Paws Music',
    androidNotificationOngoing: true,
  );

  runApp(
    const ProviderScope(
      child: App(),
    ),
  );
}
