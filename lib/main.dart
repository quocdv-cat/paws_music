import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'app.dart';
import 'core/services/audio/paws_audio_handler.dart';
import 'core/services/diagnostics/crash_reporter.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await CrashReporter.instance.install();

  // Performance: Limit image cache size to 100 images and 36MB to control PSS
  PaintingBinding.instance.imageCache.maximumSize = 100;
  PaintingBinding.instance.imageCache.maximumSizeBytes = 36 << 20; // 36 MB

  await PawsMediaSessionService.init();

  runApp(
    const ProviderScope(
      child: App(),
    ),
  );
}
