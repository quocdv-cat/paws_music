import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/l10n/app_strings.dart';
import '../../core/services/audio/audio_player_service.dart';
import '../../core/services/spotify/spotify_transfer_models.dart';
import '../../core/theme/app_theme.dart';
import '../../providers/player_provider.dart';
import '../../providers/settings_provider.dart';
import '../../providers/spotify_transfer_provider.dart';
import '../../widgets/artwork_image.dart';
import '../../widgets/glass_container.dart';
import 'spotify_transfer_formatters.dart';
import 'widgets/spotify_candidate_tile.dart';

/// Stage 3: Side-by-side review of suspicious (and optionally matched) tracks
/// with radio candidate selection, artwork-tap audio preview, inline YTM
/// manual search, Skip / Keep / Choose, and "Keep rest" escape hatch.
class StageReviewView extends ConsumerStatefulWidget {
  const StageReviewView({super.key});

  @override
  ConsumerState<StageReviewView> createState() => _StageReviewViewState();
}

class _StageReviewViewState extends ConsumerState<StageReviewView> {
  final TextEditingController _manualQueryController = TextEditingController();
  bool _showManualSearch = false;
  bool _isCooldownActive = false;
  Timer? _cooldownTimer;
  AudioPlayerService? _cachedAudioPlayer;
  String? _previewedSongId;
  int? _lastReviewedItemIndex;

  @override
  void dispose() {
    _cooldownTimer?.cancel();
    _stopPreviewIfStillPlaying();
    _cachedAudioPlayer = null;
    _manualQueryController.dispose();
    super.dispose();
  }

  void _stopPreviewIfStillPlaying() {
    final previewId = _previewedSongId;
    final playerSvc = _cachedAudioPlayer;
    _previewedSongId = null;
    if (previewId == null || playerSvc == null) return;
    try {
      final current = playerSvc.currentState.currentSong;
      if (current?.id == previewId && playerSvc.currentState.isPlaying) {
        unawaited(playerSvc.pause());
      }
    } catch (_) {
      // Ignore audio player disposal issues in headless tests.
    }
  }

  bool _allowAction() {
    if (_isCooldownActive) return false;
    _isCooldownActive = true;
    _cooldownTimer?.cancel();
    _cooldownTimer = Timer(const Duration(milliseconds: 400), () {
      _isCooldownActive = false;
    });
    return true;
  }

  Future<void> _toggleCandidatePreview(SpotifyMatchCandidate candidate) async {
    HapticFeedback.selectionClick();
    final playerSvc = ref.read(audioPlayerServiceProvider);
    _cachedAudioPlayer = playerSvc;
    final currentSong = ref.read(currentSongProvider).asData?.value;
    final isPlaying = ref.read(isPlayingProvider).asData?.value ?? false;

    if (currentSong?.id == candidate.song.id && isPlaying) {
      await playerSvc.pause();
    } else if (currentSong?.id == candidate.song.id) {
      _previewedSongId = candidate.song.id;
      await playerSvc.play();
    } else {
      _previewedSongId = candidate.song.id;
      unawaited(playerSvc.playQueueForced([candidate.song], startIndex: 0));
    }
  }

  void _triggerManualSearch() {
    final query = _manualQueryController.text.trim();
    if (query.isEmpty) return;
    HapticFeedback.selectionClick();
    unawaited(
      ref.read(spotifyTransferProvider.notifier).manualSearch(query),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final semantic = AppSemanticColors.of(context);
    final colorScheme = theme.colorScheme;
    final strings = ref.watch(appStringsProvider);
    final state = ref.watch(spotifyTransferProvider);
    final notifier = ref.read(spotifyTransferProvider.notifier);
    final currentSong = ref.watch(currentSongProvider).asData?.value;
    final isPlaying = ref.watch(isPlayingProvider).asData?.value ?? false;

    final needsReviewCount = state.needsReviewCount;
    final matchedCount = state.matchedCount;
    final reviewQueue = state.reviewQueueIndices;
    final activeItem = state.currentReviewItem;
    final activeQueuePos = reviewQueue.isEmpty
        ? 0
        : state.activeReviewIndex.clamp(0, reviewQueue.length - 1);

    if (activeItem != null && activeItem.index != _lastReviewedItemIndex) {
      _lastReviewedItemIndex = activeItem.index;
      final defaultQuery = activeItem.manualQuery ??
          '${activeItem.spotifyTrack.title} ${activeItem.spotifyTrack.artists.join(' ')}'
              .trim();
      _manualQueryController.text = defaultQuery;
    }

    final selectedCandidateIdx = activeItem?.selectedCandidateIndex ?? 0;
    final hasCandidates =
        activeItem != null && activeItem.candidates.isNotEmpty;
    final isKeepingInitialPick =
        hasCandidates && selectedCandidateIdx == 0;

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 6, 12, 6),
          child: Row(
            children: [
              TextButton(
                key: const ValueKey('spotify_review_back_to_all_button'),
                onPressed: state.isCreatingPlaylist
                    ? null
                    : () {
                        _stopPreviewIfStillPlaying();
                        notifier.backToAllTracks();
                      },
                style: TextButton.styleFrom(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 6,
                  ),
                  minimumSize: const Size(0, 40),
                ),
                child: Text(
                  strings.spotifyBackToAllTracks,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontWeight: FontWeight.w700),
                ),
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Align(
                  alignment: Alignment.centerRight,
                  child: TextButton(
                    key: const ValueKey('spotify_review_keep_rest_button'),
                    onPressed: state.isCreatingPlaylist
                        ? null
                        : () {
                            if (!_allowAction()) return;
                            HapticFeedback.mediumImpact();
                            _stopPreviewIfStillPlaying();
                            unawaited(notifier.keepRestAndCreate());
                          },
                    style: TextButton.styleFrom(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 6,
                      ),
                      minimumSize: const Size(0, 40),
                    ),
                    child: Text(
                      strings.spotifyKeepRest,
                      maxLines: 2,
                      textAlign: TextAlign.end,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontWeight: FontWeight.w700,
                        fontSize: 12.5,
                        color: colorScheme.primary,
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Row(
            children: [
              Expanded(
                child: _ReviewTabChip(
                  chipKey: const ValueKey('spotify_review_tab_needs_review'),
                  label:
                      '${strings.spotifyStatNeedsReview} ($needsReviewCount)',
                  selected: !state.reviewTabShowsMatched,
                  onTap: () => notifier.setReviewTab(showMatched: false),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _ReviewTabChip(
                  chipKey: const ValueKey('spotify_review_tab_matched'),
                  label: '${strings.spotifyStatMatched} ($matchedCount)',
                  selected: state.reviewTabShowsMatched,
                  onTap: () => notifier.setReviewTab(showMatched: true),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 10),
        if (reviewQueue.isNotEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(999),
              child: LinearProgressIndicator(
                value: ((activeQueuePos + 1) / reviewQueue.length)
                    .clamp(0.0, 1.0),
                minHeight: 4,
                backgroundColor: semantic.borderSubtle,
                valueColor: AlwaysStoppedAnimation<Color>(colorScheme.primary),
              ),
            ),
          ),
        if (state.createErrorCode != null && !state.isCreatingPlaylist) ...[
          const SizedBox(height: 10),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Container(
              key: const ValueKey('spotify_review_create_error'),
              padding: const EdgeInsets.symmetric(
                horizontal: 12,
                vertical: 10,
              ),
              decoration: BoxDecoration(
                color: colorScheme.errorContainer.withValues(alpha: 0.32),
                borderRadius: BorderRadius.circular(14),
                border: Border.all(
                  color: colorScheme.error.withValues(alpha: 0.4),
                ),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(
                    Icons.error_outline_rounded,
                    size: 18,
                    color: colorScheme.error,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      formatSpotifyErrorMessage(
                        state.createErrorCode,
                        strings,
                      ),
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: colorScheme.error,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
        if (state.isCreatingPlaylist) ...[
          const SizedBox(height: 12),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: GlassContainer(
              borderRadius: BorderRadius.circular(16),
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
              child: Row(
                children: [
                  SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(
                      strokeWidth: 2.2,
                      color: colorScheme.primary,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      strings.spotifyCreatingPlaylist,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
        Expanded(
          child: activeItem == null
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          strings.spotifyNoTracksInFilter,
                          textAlign: TextAlign.center,
                          style: theme.textTheme.bodyMedium?.copyWith(
                            color: semantic.textSecondary,
                          ),
                        ),
                        const SizedBox(height: 14),
                        FilledButton(
                          onPressed: state.isCreatingPlaylist
                              ? null
                              : () => unawaited(notifier.keepRestAndCreate()),
                          child: Text(strings.spotifyStepCreate),
                        ),
                      ],
                    ),
                  ),
                )
              : ListView(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 20),
                  children: [
                    _SpotifySourceCard(
                      item: activeItem,
                      displayIndex: activeQueuePos + 1,
                      totalInQueue: reviewQueue.length,
                      strings: strings,
                    ),
                    const SizedBox(height: 14),
                    if (activeItem.candidates.isEmpty)
                      GlassContainer(
                        borderRadius: BorderRadius.circular(16),
                        freezeDuringMotion: true,
                        padding: const EdgeInsets.all(14),
                        child: Text(
                          strings.spotifyNoCandidatesForTrack,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: semantic.textSecondary,
                            height: 1.35,
                          ),
                        ),
                      )
                    else
                      for (var i = 0; i < activeItem.candidates.length; i++) ...[
                        SpotifyCandidateTile(
                          key: ValueKey('spotify_candidate_tile_$i'),
                          title: activeItem.candidates[i].title,
                          artists: activeItem.candidates[i].artists,
                          album: activeItem.candidates[i].album,
                          artworkUrl: activeItem.candidates[i].artworkUrl,
                          durationLabel: formatSpotifyDuration(
                            activeItem.candidates[i].durationMs,
                          ),
                          isMusicVideo: activeItem.candidates[i].isMusicVideo,
                          isSelected: selectedCandidateIdx == i,
                          isCurrentPick: i == 0,
                          isPreviewPlaying: isPlaying &&
                              currentSong?.id ==
                                  activeItem.candidates[i].song.id,
                          strings: strings,
                          onSelect: () {
                            HapticFeedback.selectionClick();
                            notifier.selectCandidate(i);
                          },
                          onTogglePreview: () => _toggleCandidatePreview(
                            activeItem.candidates[i],
                          ),
                        ),
                        if (i < activeItem.candidates.length - 1)
                          const SizedBox(height: 8),
                      ],
                    const SizedBox(height: 12),
                    OutlinedButton.icon(
                      key: const ValueKey('spotify_review_manual_search_button'),
                      onPressed: () {
                        setState(() {
                          _showManualSearch = !_showManualSearch;
                        });
                      },
                      style: OutlinedButton.styleFrom(
                        minimumSize: const Size.fromHeight(44),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(14),
                        ),
                      ),
                      icon: const Icon(Icons.search_rounded, size: 18),
                      label: Text(
                        strings.spotifyStepSearch,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    if (_showManualSearch) ...[
                      const SizedBox(height: 10),
                      GlassContainer(
                        borderRadius: BorderRadius.circular(16),
                        freezeDuringMotion: true,
                        padding: const EdgeInsets.all(10),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Expanded(
                                  child: TextField(
                                    key: const ValueKey(
                                      'spotify_manual_search_field',
                                    ),
                                    controller: _manualQueryController,
                                    textInputAction: TextInputAction.search,
                                    onSubmitted: (_) => _triggerManualSearch(),
                                    decoration: InputDecoration(
                                      hintText: strings.spotifyManualSearchHint,
                                      isDense: true,
                                      contentPadding:
                                          const EdgeInsets.symmetric(
                                        horizontal: 12,
                                        vertical: 10,
                                      ),
                                      border: OutlineInputBorder(
                                        borderRadius: BorderRadius.circular(12),
                                      ),
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 8),
                                IconButton.filledTonal(
                                  key: const ValueKey(
                                    'spotify_manual_search_submit',
                                  ),
                                  onPressed: state.isManualSearching
                                      ? null
                                      : _triggerManualSearch,
                                  icon: state.isManualSearching
                                      ? const SizedBox(
                                          width: 16,
                                          height: 16,
                                          child: CircularProgressIndicator(
                                            strokeWidth: 2,
                                          ),
                                        )
                                      : const Icon(Icons.search_rounded),
                                ),
                              ],
                            ),
                            if (state.manualSearchErrorCode != null) ...[
                              const SizedBox(height: 8),
                              Text(
                                formatSpotifyErrorMessage(
                                  state.manualSearchErrorCode,
                                  strings,
                                ),
                                style: theme.textTheme.bodySmall?.copyWith(
                                  color: colorScheme.error,
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                    ],
                  ],
                ),
        ),
        if (activeItem != null)
          SafeArea(
            top: false,
            child: Container(
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
              decoration: BoxDecoration(
                color: semantic.surfaceBase,
                border: Border(
                  top: BorderSide(color: semantic.borderSubtle),
                ),
              ),
              child: Row(
                children: [
                  if (activeQueuePos > 0) ...[
                    IconButton.outlined(
                      key: const ValueKey('spotify_review_previous_button'),
                      tooltip: strings.spotifyPreviousTrack,
                      onPressed: state.isCreatingPlaylist
                          ? null
                          : () {
                              _stopPreviewIfStillPlaying();
                              notifier.previousReviewItem();
                            },
                      icon: const Icon(Icons.chevron_left_rounded),
                    ),
                    const SizedBox(width: 8),
                  ],
                  Expanded(
                    child: OutlinedButton(
                      key: const ValueKey('spotify_review_skip_button'),
                      onPressed: state.isCreatingPlaylist
                          ? null
                          : () {
                              if (!_allowAction()) return;
                              HapticFeedback.selectionClick();
                              _stopPreviewIfStillPlaying();
                              unawaited(notifier.skipCurrent());
                            },
                      style: OutlinedButton.styleFrom(
                        minimumSize: const Size(0, 48),
                        padding: const EdgeInsets.symmetric(horizontal: 10),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(14),
                        ),
                      ),
                      child: Text(
                        strings.spotifySkipTrack,
                        maxLines: 2,
                        textAlign: TextAlign.center,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontWeight: FontWeight.w700,
                          fontSize: 13,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    flex: 2,
                    child: FilledButton(
                      key: const ValueKey('spotify_review_confirm_button'),
                      onPressed: (!hasCandidates || state.isCreatingPlaylist)
                          ? null
                          : () {
                              if (!_allowAction()) return;
                              HapticFeedback.mediumImpact();
                              _stopPreviewIfStillPlaying();
                              unawaited(notifier.confirmCurrent());
                            },
                      style: FilledButton.styleFrom(
                        minimumSize: const Size(0, 48),
                        padding: const EdgeInsets.symmetric(horizontal: 12),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(14),
                        ),
                      ),
                      child: Text(
                        isKeepingInitialPick
                            ? strings.spotifyKeepCurrentPick
                            : strings.spotifyUseSelectedTrack,
                        maxLines: 2,
                        textAlign: TextAlign.center,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontWeight: FontWeight.w700,
                          fontSize: 13,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
      ],
    );
  }
}

class _ReviewTabChip extends StatelessWidget {
  const _ReviewTabChip({
    required this.chipKey,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final Key chipKey;
  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final semantic = AppSemanticColors.of(context);
    final colorScheme = theme.colorScheme;

    return Material(
      key: chipKey,
      color: selected ? colorScheme.primary : semantic.surfaceElevated,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(
          color: selected ? colorScheme.primary : semantic.borderSubtle,
        ),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
          child: Center(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.labelMedium?.copyWith(
                color: selected ? colorScheme.onPrimary : semantic.textPrimary,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _SpotifySourceCard extends StatelessWidget {
  const _SpotifySourceCard({
    required this.item,
    required this.displayIndex,
    required this.totalInQueue,
    required this.strings,
  });

  final SpotifyTransferTrackItem item;
  final int displayIndex;
  final int totalInQueue;
  final AppStrings strings;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final semantic = AppSemanticColors.of(context);
    final track = item.spotifyTrack;
    final artists = track.artists
        .map((a) => a.trim())
        .where((a) => a.isNotEmpty)
        .join(', ');
    final album = track.album.trim();
    final metaLine = album.isNotEmpty && artists.isNotEmpty
        ? '$artists • $album'
        : (artists.isNotEmpty ? artists : album);
    final duration = formatSpotifyDuration(track.durationMs);

    final headerText = strings.spotifyOnSpotifyTemplate
        .replaceFirst('{index}', '$displayIndex')
        .replaceFirst('{total}', '$totalInQueue');

    return GlassContainer(
      key: const ValueKey('spotify_review_source_card'),
      borderRadius: BorderRadius.circular(20),
      freezeDuringMotion: true,
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  headerText,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: AppTheme.brandSeed,
                    fontWeight: FontWeight.w800,
                    letterSpacing: 0.6,
                  ),
                ),
              ),
              if (track.isLocal) ...[
                const SizedBox(width: 8),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 7,
                    vertical: 2,
                  ),
                  decoration: BoxDecoration(
                    color: semantic.borderSubtle,
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Text(
                    strings.spotifyBadgeLocalFile,
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: semantic.textSecondary,
                      fontWeight: FontWeight.w700,
                      fontSize: 10,
                    ),
                  ),
                ),
              ],
            ],
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              ArtworkImage(
                artworkPath: track.artworkUrl,
                size: 56,
                borderRadius: BorderRadius.circular(12),
                iconSize: 24,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      track.title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.titleSmall?.copyWith(
                        color: semantic.textPrimary,
                        fontWeight: FontWeight.w800,
                        height: 1.2,
                      ),
                    ),
                    if (metaLine.isNotEmpty) ...[
                      const SizedBox(height: 3),
                      Text(
                        metaLine,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: semantic.textSecondary,
                        ),
                      ),
                    ],
                    if (duration.isNotEmpty) ...[
                      const SizedBox(height: 3),
                      Text(
                        duration,
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: semantic.textMuted,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
