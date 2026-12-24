import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// SharedPreferences key controlling Material You dynamic wallpaper color.
const String kUseDynamicColorPrefKey = 'use_dynamic_color';

const MethodChannel _deviceInfoChannel =
    MethodChannel('com.example.paws_music/device_info');

/// Persisted preference controlling whether Material You dynamic colors from
/// the device wallpaper (Android 12+ / API 31+) are applied to the theme.
class UseDynamicColorNotifier extends AsyncNotifier<bool> {
  @override
  Future<bool> build() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      return prefs.getBool(kUseDynamicColorPrefKey) ?? true;
    } catch (_) {
      return true;
    }
  }

  Future<void> setEnabled(bool enabled) async {
    state = AsyncData(enabled);
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(kUseDynamicColorPrefKey, enabled);
    } catch (_) {
      // Ignore persistence errors in restricted test environments.
    }
  }

  Future<void> toggle() => setEnabled(!(state.value ?? true));
}

final useDynamicColorProvider =
    AsyncNotifierProvider<UseDynamicColorNotifier, bool>(
  UseDynamicColorNotifier.new,
);

/// Reads the Android 12+ Material You ARGB seed color via the native
/// `com.example.paws_music/device_info` MethodChannel.
///
/// Returns `null` on Android < 12, non-Android platforms, web, errors, or
/// inside `FLUTTER_TEST`.
final materialYouSeedColorProvider = FutureProvider<Color?>((ref) async {
  if (kIsWeb ||
      Platform.environment.containsKey('FLUTTER_TEST') ||
      !Platform.isAndroid) {
    return null;
  }
  try {
    final seedArgb =
        await _deviceInfoChannel.invokeMethod<int>('getMaterialYouSeedColor');
    if (seedArgb == null) return null;
    return Color(seedArgb);
  } catch (_) {
    return null;
  }
});

/// Snapshot of an active, completed, or failed track download shown in
/// `DownloadProgressPill`.
@immutable
class DownloadProgressItem {
  const DownloadProgressItem({
    required this.songId,
    required this.title,
    this.progress,
    this.isCompleted = false,
    this.error,
  });

  final String songId;
  final String title;

  /// Normalized progress in `0.0..1.0`, or `null` when indeterminate.
  final double? progress;
  final bool isCompleted;
  final String? error;

  bool get hasError => error != null && error!.isNotEmpty;

  DownloadProgressItem copyWith({
    String? title,
    Object? progress = _unset,
    bool? isCompleted,
    Object? error = _unset,
  }) {
    return DownloadProgressItem(
      songId: songId,
      title: title ?? this.title,
      progress: identical(progress, _unset) ? this.progress : progress as double?,
      isCompleted: isCompleted ?? this.isCompleted,
      error: identical(error, _unset) ? this.error : error as String?,
    );
  }

  static const Object _unset = Object();

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        (other is DownloadProgressItem &&
            other.songId == songId &&
            other.title == title &&
            other.progress == progress &&
            other.isCompleted == isCompleted &&
            other.error == error);
  }

  @override
  int get hashCode => Object.hash(songId, title, progress, isCompleted, error);
}

/// Manages active downloads rendered by `DownloadProgressPill`.
class DownloadProgressNotifier extends Notifier<List<DownloadProgressItem>> {
  final Map<String, Timer> _dismissTimers = <String, Timer>{};

  @override
  List<DownloadProgressItem> build() {
    ref.onDispose(() {
      for (final timer in _dismissTimers.values) {
        timer.cancel();
      }
      _dismissTimers.clear();
    });
    return const <DownloadProgressItem>[];
  }

  void startDownload(
    String songId,
    String title, {
    double? initialProgress,
  }) {
    _cancelTimer(songId);
    final normalized = initialProgress?.clamp(0.0, 1.0);
    final item = DownloadProgressItem(
      songId: songId,
      title: title,
      progress: normalized,
    );
    final idx = state.indexWhere((e) => e.songId == songId);
    if (idx >= 0) {
      final next = [...state];
      next[idx] = item;
      state = next;
    } else {
      state = [...state, item];
    }
  }

  void updateProgress(String songId, double? progress) {
    final idx = state.indexWhere((e) => e.songId == songId);
    if (idx < 0) return;
    final current = state[idx];
    if (current.isCompleted || current.hasError) return;
    final normalized = progress == null
        ? null
        : (progress.isFinite ? progress.clamp(0.0, 1.0) : null);
    if (current.progress == normalized) return;
    final next = [...state];
    next[idx] = current.copyWith(progress: normalized);
    state = next;
  }

  void completeDownload(
    String songId, {
    Duration autoDismissAfter = const Duration(seconds: 2),
  }) {
    final idx = state.indexWhere((e) => e.songId == songId);
    if (idx < 0) return;
    final next = [...state];
    next[idx] = next[idx].copyWith(
      progress: 1.0,
      isCompleted: true,
      error: null,
    );
    state = next;
    _scheduleDismiss(songId, autoDismissAfter);
  }

  void failDownload(
    String songId,
    String error, {
    Duration autoDismissAfter = const Duration(seconds: 4),
  }) {
    final idx = state.indexWhere((e) => e.songId == songId);
    if (idx < 0) return;
    final next = [...state];
    next[idx] = next[idx].copyWith(
      isCompleted: false,
      error: error,
    );
    state = next;
    _scheduleDismiss(songId, autoDismissAfter);
  }

  void dismiss(String songId) {
    _cancelTimer(songId);
    final next = state.where((e) => e.songId != songId).toList(growable: false);
    if (next.length != state.length) {
      state = next;
    }
  }

  void clearAll() {
    for (final timer in _dismissTimers.values) {
      timer.cancel();
    }
    _dismissTimers.clear();
    if (state.isNotEmpty) {
      state = const <DownloadProgressItem>[];
    }
  }

  void _scheduleDismiss(String songId, Duration delay) {
    _cancelTimer(songId);
    _dismissTimers[songId] = Timer(delay, () {
      _dismissTimers.remove(songId);
      dismiss(songId);
    });
  }

  void _cancelTimer(String songId) {
    _dismissTimers.remove(songId)?.cancel();
  }
}

final downloadProgressProvider =
    NotifierProvider<DownloadProgressNotifier, List<DownloadProgressItem>>(
  DownloadProgressNotifier.new,
);
