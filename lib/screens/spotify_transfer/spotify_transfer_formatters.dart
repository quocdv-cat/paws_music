import '../../core/l10n/app_strings.dart';
import '../../core/services/spotify/spotify_transfer_models.dart';

/// Maps a [SpotifyFetchErrorCode] to localized user-friendly copy.
String formatSpotifyErrorMessage(
  SpotifyFetchErrorCode? code,
  AppStrings strings,
) {
  if (code == null) return '';
  return switch (code) {
    SpotifyFetchErrorCode.invalidUrl => strings.spotifyErrorInvalidUrl,
    SpotifyFetchErrorCode.unsupportedResource =>
      strings.spotifyErrorUnsupportedResource,
    SpotifyFetchErrorCode.privateOrNotFound =>
      strings.spotifyErrorPrivateOrNotFound,
    SpotifyFetchErrorCode.rateLimited => strings.spotifyErrorRateLimited,
    SpotifyFetchErrorCode.networkError => strings.spotifyErrorNetwork,
    SpotifyFetchErrorCode.timeout => strings.spotifyErrorTimeout,
    SpotifyFetchErrorCode.emptyPlaylist => strings.spotifyErrorEmptyPlaylist,
    SpotifyFetchErrorCode.cancelled => strings.spotifyErrorCancelled,
    SpotifyFetchErrorCode.unexpected => strings.spotifyErrorUnexpected,
  };
}

/// Formats milliseconds into `m:ss` (or `h:mm:ss` for tracks >= 1 hour).
String formatSpotifyDuration(int durationMs) {
  if (durationMs <= 0) return '';
  final totalSeconds = (durationMs / 1000).round();
  final hours = totalSeconds ~/ 3600;
  final minutes = (totalSeconds % 3600) ~/ 60;
  final seconds = totalSeconds % 60;
  final secStr = seconds.toString().padLeft(2, '0');
  if (hours > 0) {
    final minStr = minutes.toString().padLeft(2, '0');
    return '$hours:$minStr:$secStr';
  }
  return '$minutes:$secStr';
}

/// Rough pre-transfer ETA estimate shown in Stage 1 based on bounded parallel
/// YTM search concurrency (~3 tracks/sec average on mobile).
int estimateSpotifyTransferSeconds(int trackCount) {
  if (trackCount <= 0) return 0;
  final estimated = (trackCount * 0.45).ceil();
  return estimated < 2 ? 2 : estimated;
}

/// Formats `Title - Artist` lines for clipboard export of un-added tracks.
String formatNotAddedTracksForClipboard(List<SpotifyTransferTrackItem> items) {
  return items
      .map((item) {
        final title = item.spotifyTrack.title.trim();
        final artists = item.spotifyTrack.artists
            .map((a) => a.trim())
            .where((a) => a.isNotEmpty)
            .join(', ');
        if (artists.isEmpty) return title;
        return '$title - $artists';
      })
      .where((line) => line.isNotEmpty)
      .join('\n');
}
