import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:paws_music/core/theme/app_theme.dart';
import 'package:paws_music/widgets/animated_favorite_button.dart';
import 'package:paws_music/widgets/animated_play_pause_button.dart';
import 'package:paws_music/widgets/empty_state_view.dart';
import 'package:paws_music/widgets/error_state_view.dart';
import 'package:paws_music/widgets/loading_skeletons.dart';

void main() {
  group('AnimatedFavoriteButton tests', () {
    testWidgets('renders unfavorite state and toggles to favorite on tap', (tester) async {
      bool isFav = false;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: StatefulBuilder(
              builder: (context, setState) {
                return AnimatedFavoriteButton(
                  isFavorite: isFav,
                  onToggle: () {
                    setState(() {
                      isFav = !isFav;
                    });
                  },
                );
              },
            ),
          ),
        ),
      );

      // Verify minimum touch target 48x48
      final buttonFinder = find.byType(AnimatedFavoriteButton);
      expect(buttonFinder, findsOneWidget);
      final size = tester.getSize(buttonFinder);
      expect(size.width, greaterThanOrEqualTo(48.0));
      expect(size.height, greaterThanOrEqualTo(48.0));

      // Tap button
      await tester.tap(buttonFinder);
      await tester.pumpAndSettle();

      expect(isFav, isTrue);
    });
  });

  group('AnimatedPlayPauseButton tests', () {
    testWidgets('renders play/pause state and responds to tap', (tester) async {
      bool isPlaying = false;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: StatefulBuilder(
              builder: (context, setState) {
                return AnimatedPlayPauseButton(
                  isPlaying: isPlaying,
                  size: 64,
                  onPressed: () {
                    setState(() {
                      isPlaying = !isPlaying;
                    });
                  },
                );
              },
            ),
          ),
        ),
      );

      final buttonFinder = find.byType(AnimatedPlayPauseButton);
      expect(buttonFinder, findsOneWidget);
      final size = tester.getSize(buttonFinder);
      expect(size.width, greaterThanOrEqualTo(48.0));
      expect(size.height, greaterThanOrEqualTo(48.0));

      // Tap play
      await tester.tap(buttonFinder);
      await tester.pumpAndSettle();

      expect(isPlaying, isTrue);
    });
  });

  group('EmptyStateView tests', () {
    testWidgets('renders library empty state and triggers action', (tester) async {
      bool actionTriggered = false;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: EmptyStateView.library(
              onAction: () => actionTriggered = true,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('No Songs in Library'), findsOneWidget);
      expect(find.text('Add Music'), findsOneWidget);

      await tester.tap(find.text('Add Music'));
      expect(actionTriggered, isTrue);
    });

    testWidgets('renders favorites empty state', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: EmptyStateView.favorites(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('No Favorite Songs'), findsOneWidget);
    });

    testWidgets('renders search empty state with query', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: EmptyStateView.search(query: 'NonExistentSong'),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('No Results Found'), findsOneWidget);
      expect(find.textContaining('NonExistentSong'), findsOneWidget);
    });
  });

  group('ErrorStateView tests', () {
    testWidgets('renders error view and triggers retry', (tester) async {
      bool retryTriggered = false;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ErrorStateView(
              title: 'Something went wrong',
              message: 'Failed to load tracks',
              onRetry: () => retryTriggered = true,
            ),
          ),
        ),
      );

      expect(find.text('Something went wrong'), findsOneWidget);
      expect(find.text('Failed to load tracks'), findsOneWidget);
      expect(find.text('Try Again'), findsOneWidget);

      await tester.tap(find.text('Try Again'));
      expect(retryTriggered, isTrue);
    });
  });

  group('LoadingSkeletons tests', () {
    testWidgets('renders SongListSkeleton with specified count', (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: SongListSkeleton(itemCount: 4),
          ),
        ),
      );

      expect(find.byType(SongListTileSkeleton), findsNWidgets(4));
    });

    testWidgets('renders SongListSkeleton cleanly in Dark Mode without null shade crash', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.dark(),
          home: const Scaffold(
            body: SongListSkeleton(itemCount: 3),
          ),
        ),
      );

      expect(find.byType(SongListTileSkeleton), findsNWidgets(3));
    });

    testWidgets('renders CardGridSkeleton', (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: CardGridSkeleton(itemCount: 4),
          ),
        ),
      );

      expect(find.byType(SkeletonBox), findsWidgets);
    });
  });

  group('AppTheme Typography Tests', () {
    test('uses GoogleSans fontFamily across all theme variants', () {
      for (final theme in [
        AppTheme.lightTheme,
        AppTheme.darkTheme,
        AppTheme.oledDarkTheme,
      ]) {
        expect(theme.textTheme.bodyMedium?.fontFamily, AppTheme.fontFamily);
        expect(theme.textTheme.titleLarge?.fontFamily, AppTheme.fontFamily);
        expect(AppTheme.fontFamily, 'GoogleSans');
      }
    });
  });
}
