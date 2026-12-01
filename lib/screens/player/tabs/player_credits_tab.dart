import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/l10n/app_strings.dart';
import '../../../core/services/youtube/youtube_music_service.dart';
import '../../../models/song.dart';
import '../../../providers/settings_provider.dart';

/// Editorial credits and metadata tab for the immersive player.
class PlayerCreditsTab extends ConsumerWidget {
  const PlayerCreditsTab({
    super.key,
    required this.song,
    required this.onOpenSongDetails,
    required this.onOpenDrivingMode,
  });

  final Song song;
  final VoidCallback onOpenSongDetails;
  final VoidCallback onOpenDrivingMode;

  static List<String> splitContributors(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return const [];
    final parts = trimmed
        .split(
          RegExp(
            r'\s*(?:,|&|;|\bft\.|\bft\b|\bfeat\.|\bfeat\b|\bfeaturing\b)\s*',
            caseSensitive: false,
          ),
        )
        .map((e) => e.trim())
        .where(
          (e) =>
              e.isNotEmpty &&
              e.toLowerCase() != 'và' &&
              e.toLowerCase() != 'and',
        )
        .toList();
    return parts.isEmpty ? [trimmed] : parts;
  }

  static String _formatQuality(Song song, {required bool isVi}) {
    if (song.format.toUpperCase() == 'RADIO') {
      return isVi ? 'RADIO · TRỰC TIẾP' : 'RADIO · LIVE';
    }
    final parts = <String>[
      if (YouTubeMusicService.isYouTubeSong(song)) 'YTM',
      if (song.format.trim().isNotEmpty && song.format != 'UNKNOWN')
        song.format.trim().toUpperCase(),
      if (song.sampleRate > 0)
        '${(song.sampleRate / 1000).toStringAsFixed(1)} kHz',
      if (song.bitrate > 0) '${song.bitrate} kbps',
    ];
    if (parts.isEmpty) {
      return isVi ? 'Tiêu chuẩn' : 'Standard';
    }
    return parts.join(' · ');
  }

  static String _formatGenreAndYear(Song song, {required bool isVi}) {
    final hasGenre = song.genre.trim().isNotEmpty &&
        song.genre != 'Unknown Genre' &&
        song.genre != 'Unknown';
    final hasYear = song.year > 0;
    if (hasGenre && hasYear) {
      return '${song.genre.trim()} · ${song.year}';
    }
    if (hasGenre) return song.genre.trim();
    if (hasYear) return '${song.year}';
    return isVi ? 'Không rõ' : 'Unknown';
  }

  static String _formatMetadataProvider(Song song, {required bool isVi}) {
    if (YouTubeMusicService.isYouTubeSong(song)) {
      return 'YouTube Music';
    }
    if (song.filePath.startsWith('http://') ||
        song.filePath.startsWith('https://')) {
      return isVi ? 'Luồng Radio Trực tuyến' : 'Internet Radio Stream';
    }
    return isVi ? 'Thư viện cục bộ Pawse' : 'Pawse Local Library';
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final isVi = (ref.watch(appLanguageProvider).value ??
            ref.watch(appStringsProvider).language) ==
        AppLanguage.vi;

    final artists = splitContributors(song.artist);
    final artistLines = artists.isNotEmpty
        ? artists
        : [isVi ? 'Không rõ nghệ sĩ' : 'Unknown Artist'];

    final albumText =
        (song.album.trim().isNotEmpty && song.album != 'Unknown Album')
            ? song.album.trim()
            : (isVi ? 'Đơn / Không rõ' : 'Single / Unknown');

    final composerRaw = (song.albumArtist.trim().isNotEmpty &&
            song.albumArtist != 'Unknown Artist')
        ? song.albumArtist
        : song.artist;
    final composerLines = splitContributors(composerRaw);
    final safeComposerLines = composerLines.isNotEmpty
        ? composerLines
        : [isVi ? 'Không rõ' : 'Unknown'];

    return ShaderMask(
      shaderCallback: (bounds) => const LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [
          Colors.transparent,
          Colors.white,
          Colors.white,
          Colors.transparent,
        ],
        stops: [0.0, 0.04, 0.92, 1.0],
      ).createShader(bounds),
      blendMode: BlendMode.dstIn,
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(24, 14, 24, 24),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _CreditBlock(
              label: isVi ? 'Nghệ sĩ:' : 'Artists:',
              lines: artistLines,
            ),
            const SizedBox(height: 16),
            _CreditBlock(
              label: 'Album:',
              lines: [albumText],
            ),
            const SizedBox(height: 16),
            _CreditBlock(
              label: isVi
                  ? 'Nhạc sĩ / Nghệ sĩ album:'
                  : 'Composers / Album Artist:',
              lines: safeComposerLines,
            ),
            const SizedBox(height: 16),
            _CreditBlock(
              label: isVi ? 'Thể loại & Năm:' : 'Genre & Year:',
              lines: [_formatGenreAndYear(song, isVi: isVi)],
            ),
            const SizedBox(height: 16),
            _CreditBlock(
              label: isVi ? 'Chất lượng âm thanh:' : 'Audio Quality:',
              lines: [_formatQuality(song, isVi: isVi)],
            ),
            const SizedBox(height: 16),
            _CreditBlock(
              label: isVi
                  ? 'Bên cung cấp siêu dữ liệu âm nhạc:'
                  : 'Music metadata provided by:',
              lines: [_formatMetadataProvider(song, isVi: isVi)],
            ),
            const SizedBox(height: 22),
            Wrap(
              spacing: 10,
              runSpacing: 10,
              children: [
                _FrostedActionPill(
                  icon: Icons.edit_note_rounded,
                  label: isVi ? 'Sửa thẻ bài hát' : 'Tag Editor',
                  onTap: () {
                    HapticFeedback.selectionClick();
                    onOpenSongDetails();
                  },
                ),
                _FrostedActionPill(
                  icon: Icons.directions_car_rounded,
                  label: isVi ? 'Chế độ lái xe' : 'Driving Mode',
                  onTap: () {
                    HapticFeedback.selectionClick();
                    onOpenDrivingMode();
                  },
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _CreditBlock extends StatelessWidget {
  const _CreditBlock({
    required this.label,
    required this.lines,
  });

  final String label;
  final List<String> lines;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: TextStyle(
            color: Colors.white.withValues(alpha: 0.60),
            fontSize: 12.5,
            fontWeight: FontWeight.w500,
          ),
        ),
        const SizedBox(height: 4),
        for (final line in lines)
          Padding(
            padding: const EdgeInsets.only(bottom: 2),
            child: Text(
              line,
              style: const TextStyle(
                color: Colors.white,
                fontSize: 16.5,
                fontWeight: FontWeight.w600,
                height: 1.3,
              ),
            ),
          ),
      ],
    );
  }
}

class _FrostedActionPill extends StatelessWidget {
  const _FrostedActionPill({
    required this.icon,
    required this.label,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.white.withValues(alpha: 0.12),
      borderRadius: BorderRadius.circular(22),
      child: InkWell(
        borderRadius: BorderRadius.circular(22),
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 11),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(22),
            border: Border.all(
              color: Colors.white.withValues(alpha: 0.16),
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 18, color: Colors.white),
              const SizedBox(width: 8),
              Text(
                label,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 13.5,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
