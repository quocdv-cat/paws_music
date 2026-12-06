import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/l10n/app_strings.dart';
import '../../../core/services/metadata/song_credits_service.dart';
import '../../../models/song.dart';
import '../../../providers/settings_provider.dart';
import '../../../providers/song_credits_provider.dart';

/// Editorial credits tab for the immersive player displaying verified
/// per-song Artists, Songwriters, Producers, and Music Data Provider.
class PlayerCreditsTab extends ConsumerWidget {
  const PlayerCreditsTab({
    super.key,
    required this.song,
  });

  final Song song;

  static List<String> splitContributors(String raw) =>
      SongCreditsService.splitContributors(raw);

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final isVi = (ref.watch(appLanguageProvider).value ??
            ref.watch(appStringsProvider).language) ==
        AppLanguage.vi;

    final creditsAsync = ref.watch(songCreditsProvider(song));
    final fallbackCredits = SongCreditsService.extractImmediateCredits(song);
    final credits = creditsAsync.asData?.value ?? fallbackCredits;
    final isLoadingOnline = creditsAsync.isLoading;

    final notAvailableText = isVi ? 'Chưa có thông tin' : 'Not available';
    final resolvingText = isVi ? 'Đang tra cứu thông tin...' : 'Looking up credits...';

    final artistLines = credits.artists.isNotEmpty
        ? credits.artists
        : [isVi ? 'Không rõ nghệ sĩ' : 'Unknown Artist'];

    final songwriterLines = credits.songwriters.isNotEmpty
        ? credits.songwriters
        : [isLoadingOnline ? resolvingText : notAvailableText];

    final producerLines = credits.producers.isNotEmpty
        ? credits.producers
        : [isLoadingOnline ? resolvingText : notAvailableText];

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
              label: isVi ? 'Nhạc sĩ:' : 'Songwriters:',
              lines: songwriterLines,
              isMuted: credits.songwriters.isEmpty,
            ),
            const SizedBox(height: 16),
            _CreditBlock(
              label: isVi ? 'Nhà sản xuất:' : 'Producers:',
              lines: producerLines,
              isMuted: credits.producers.isEmpty,
            ),
            const SizedBox(height: 16),
            _CreditBlock(
              label: isVi
                  ? 'Bên cung cấp dữ liệu âm nhạc:'
                  : 'Music data provider:',
              lines: [credits.dataProvider],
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
    this.isMuted = false,
  });

  final String label;
  final List<String> lines;
  final bool isMuted;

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
              style: TextStyle(
                color: isMuted
                    ? Colors.white.withValues(alpha: 0.65)
                    : Colors.white,
                fontSize: isMuted ? 15.0 : 16.5,
                fontWeight: isMuted ? FontWeight.w500 : FontWeight.w600,
                height: 1.3,
              ),
            ),
          ),
      ],
    );
  }
}
