import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../core/constants/app_constants.dart';
import '../core/l10n/app_strings.dart';
import '../core/services/youtube/youtube_auth_service.dart';
import '../core/services/youtube/youtube_innertube_service.dart';
import '../core/theme/app_theme.dart';
import '../models/song.dart';
import '../providers/online_music_provider.dart';
import 'artwork_image.dart';

/// Shared bottom scroll clearance across Home, New, and Radio tabs so content
/// clears the floating MiniPlayer + bottom navigation dock.
const double kYtmFeedBottomClearance = 168;

/// Returns a concise, user-friendly error message naming the problem and
/// recovery step without leaking raw exception strings or stack traces.
String formatYtmFeedError(Object? error, {required bool isVi}) {
  if (error is SocketException) {
    return isVi
        ? 'Không có kết nối mạng. Hãy kiểm tra Wi-Fi hoặc dữ liệu di động rồi thử lại.'
        : 'No internet connection. Check your network and try again.';
  }
  if (error is YouTubeInnerTubeException) {
    if (error.isAuthExpired) {
      return isVi
          ? 'Phiên đăng nhập YouTube Music đã hết hạn. Vui lòng đăng nhập lại.'
          : 'Your YouTube Music session expired. Please sign in again.';
    }
    if (error.statusCode == 403 || error.statusCode == 429) {
      return isVi
          ? 'YouTube Music đang tạm giới hạn yêu cầu. Vui lòng thử lại sau ít phút.'
          : 'YouTube Music temporarily limited requests. Please try again in a moment.';
    }
    return isVi
        ? 'Chưa thể tải dữ liệu từ YouTube Music. Kéo xuống để thử lại.'
        : 'Could not load content from YouTube Music. Pull down to retry.';
  }
  return isVi
      ? 'Đã xảy ra sự cố khi đồng bộ YouTube Music. Hãy thử lại sau.'
      : 'Something went wrong while syncing YouTube Music. Please try again.';
}

String ytmInitialsFromName(String? name) {
  if (name == null || name.trim().isEmpty) return 'P';
  final parts = name.trim().split(RegExp(r'\s+'));
  if (parts.length == 1) {
    return parts.first.substring(0, 1).toUpperCase();
  }
  return '${parts.first[0]}${parts.last[0]}'.toUpperCase();
}

Future<void> showYtmAccountQuickSheet(
  BuildContext context, {
  required YouTubeAccountSession? session,
  required AppStrings strings,
}) {
  return showModalBottomSheet<void>(
    context: context,
    builder: (ctx) => YtmAccountQuickSheet(
      session: session,
      strings: strings,
      hostContext: context,
    ),
  );
}

class YtmAccountQuickSheet extends ConsumerWidget {
  const YtmAccountQuickSheet({
    super.key,
    required this.session,
    required this.strings,
    this.hostContext,
  });

  final YouTubeAccountSession? session;
  final AppStrings strings;
  final BuildContext? hostContext;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final semantic = AppSemanticColors.of(context);
    final isVi = strings.language == AppLanguage.vi;
    final activeSession = session;

    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 8, 20, 20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              strings.ytmAccountSection,
              style: theme.textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.w700,
                color: semantic.textPrimary,
              ),
            ),
            const SizedBox(height: 12),
            if (activeSession != null && activeSession.isValid) ...[
              ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 56),
                child: ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: YtmProfileAvatar(
                    session: activeSession,
                    initials: ytmInitialsFromName(activeSession.accountName),
                    size: 46,
                  ),
                  title: Text(
                    activeSession.accountName ?? 'YouTube Music',
                    style: theme.textTheme.bodyLarge?.copyWith(
                      fontWeight: FontWeight.w700,
                      color: semantic.textPrimary,
                    ),
                  ),
                  subtitle: Text(
                    activeSession.accountHandle ?? strings.ytmSignedInAs,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: semantic.textSecondary,
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton.icon(
                      style: OutlinedButton.styleFrom(
                        minimumSize: const Size(0, 48),
                      ),
                      onPressed: () {
                        Navigator.pop(context);
                        final navCtx = hostContext ?? context;
                        if (navCtx.mounted) {
                          navCtx.go(AppRoutes.library);
                        }
                      },
                      icon: const Icon(Icons.library_music_outlined),
                      label: Text(
                        strings.tabYtmLibrary,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: FilledButton.tonalIcon(
                      style: FilledButton.styleFrom(
                        minimumSize: const Size(0, 48),
                      ),
                      onPressed: () async {
                        Navigator.pop(context);
                        await ref.read(ytmAccountProvider.notifier).signOut();
                      },
                      icon: const Icon(Icons.logout_rounded),
                      label: Text(
                        strings.ytmSignOut,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ),
                ],
              ),
            ] else ...[
              Text(
                strings.ytmSignInSubtitle,
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: semantic.textSecondary,
                ),
              ),
              const SizedBox(height: 16),
              SizedBox(
                width: double.infinity,
                child: FilledButton.icon(
                  style: FilledButton.styleFrom(
                    minimumSize: const Size.fromHeight(48),
                  ),
                  onPressed: () async {
                    final targetCtx = hostContext ?? context;
                    Navigator.pop(context);
                    try {
                      await ref
                          .read(ytmAccountProvider.notifier)
                          .signInWithWebView();
                    } catch (e) {
                      if (targetCtx.mounted) {
                        ScaffoldMessenger.of(targetCtx).showSnackBar(
                          SnackBar(
                            content: Text(formatYtmFeedError(e, isVi: isVi)),
                          ),
                        );
                      }
                    }
                  },
                  icon: const Icon(Icons.login_rounded),
                  label: Text(strings.ytmSignIn),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class PinnedBrandHeaderDelegate extends SliverPersistentHeaderDelegate {
  const PinnedBrandHeaderDelegate({
    required this.topPadding,
    required this.backgroundColor,
    required this.appTitle,
    this.uppercaseTitle = true,
    required this.ytmAccount,
    required this.initials,
    required this.notSignedInLabel,
    required this.signedInAsLabel,
    required this.settingsLabel,
    required this.onAccountTap,
    required this.onProfileTap,
    this.trailingAction,
  });

  final double topPadding;
  final Color backgroundColor;
  final String appTitle;
  final bool uppercaseTitle;
  final YouTubeAccountSession? ytmAccount;
  final String initials;
  final String notSignedInLabel;
  final String signedInAsLabel;
  final String settingsLabel;
  final VoidCallback onAccountTap;
  final VoidCallback onProfileTap;
  final Widget? trailingAction;

  static const double _sourceRowHeight = 48;
  static const double _brandRowHeight = 56;

  @override
  double get maxExtent => topPadding + _sourceRowHeight + _brandRowHeight;

  @override
  double get minExtent => topPadding + _brandRowHeight;

  @override
  Widget build(
    BuildContext context,
    double shrinkOffset,
    bool overlapsContent,
  ) {
    final theme = Theme.of(context);
    final semantic = AppSemanticColors.of(context);
    final collapseT = (shrinkOffset / _sourceRowHeight).clamp(0.0, 1.0);
    final sourceOpacity = (1.0 - (collapseT * 1.35)).clamp(0.0, 1.0);
    final currentSourceHeight = _sourceRowHeight * (1.0 - collapseT);

    final isSignedIn = ytmAccount != null && ytmAccount!.isValid;
    final sourceLabel = isSignedIn
        ? 'YouTube Music · ${ytmAccount!.accountName ?? signedInAsLabel}'
        : 'YouTube Music · $notSignedInLabel';
    final displayTitle = uppercaseTitle ? appTitle.toUpperCase() : appTitle;

    return Container(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            backgroundColor,
            backgroundColor.withValues(alpha: 0.94),
            backgroundColor.withValues(alpha: 0.80),
          ],
          stops: const [0.0, 0.72, 1.0],
        ),
      ),
      child: Padding(
        padding: EdgeInsets.fromLTRB(16, topPadding, 10, 4),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisAlignment: MainAxisAlignment.end,
          children: [
            if (currentSourceHeight > 1)
              SizedBox(
                height: currentSourceHeight,
                child: Opacity(
                  opacity: sourceOpacity,
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: Semantics(
                      label: sourceLabel,
                      button: true,
                      child: InkWell(
                        onTap: onAccountTap,
                        borderRadius: BorderRadius.circular(12),
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(minHeight: 48),
                          child: Padding(
                            padding: const EdgeInsets.only(right: 8),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(
                                  Icons.play_circle_outline_rounded,
                                  size: 14,
                                  color: semantic.textSecondary,
                                ),
                                const SizedBox(width: 6),
                                Flexible(
                                  child: Text(
                                    sourceLabel,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: theme.textTheme.bodySmall?.copyWith(
                                      fontSize: 12.5,
                                      color: semantic.textSecondary,
                                      fontWeight: FontWeight.w500,
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 6),
                                Icon(
                                  Icons.swap_horiz_rounded,
                                  size: 14,
                                  color: semantic.textSecondary,
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            SizedBox(
              height: _brandRowHeight - 4,
              child: Row(
                children: [
                  Container(
                    width: 38,
                    height: 38,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: theme.colorScheme.surfaceContainerHigh,
                      border: Border.all(color: semantic.borderSubtle),
                    ),
                    padding: const EdgeInsets.all(2),
                    child: ClipOval(
                      child: Image.asset(
                        'assets/images/app_logo.png',
                        fit: BoxFit.cover,
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      displayTitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.titleLarge?.copyWith(
                        fontSize: 21,
                        fontWeight: FontWeight.w600,
                        letterSpacing: uppercaseTitle ? 3.2 : 0.2,
                        color: semantic.textPrimary,
                      ),
                    ),
                  ),
                  ?trailingAction,
                  Semantics(
                    label: settingsLabel,
                    button: true,
                    child: SizedBox(
                      width: 48,
                      height: 48,
                      child: InkWell(
                        key: const Key('profile_settings_button'),
                        borderRadius: BorderRadius.circular(24),
                        onTap: onProfileTap,
                        child: Center(
                          child: YtmProfileAvatar(
                            session: ytmAccount,
                            initials: initials,
                            size: 36,
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  @override
  bool shouldRebuild(covariant PinnedBrandHeaderDelegate oldDelegate) {
    return topPadding != oldDelegate.topPadding ||
        backgroundColor != oldDelegate.backgroundColor ||
        appTitle != oldDelegate.appTitle ||
        uppercaseTitle != oldDelegate.uppercaseTitle ||
        ytmAccount != oldDelegate.ytmAccount ||
        initials != oldDelegate.initials ||
        notSignedInLabel != oldDelegate.notSignedInLabel ||
        signedInAsLabel != oldDelegate.signedInAsLabel ||
        settingsLabel != oldDelegate.settingsLabel ||
        trailingAction != oldDelegate.trailingAction;
  }
}

class YtmFeedChipItem {
  const YtmFeedChipItem({
    required this.label,
    required this.isSelected,
    required this.onTap,
  });

  final String label;
  final bool isSelected;
  final VoidCallback onTap;
}

class HomeMoodChipsBar extends StatelessWidget {
  const HomeMoodChipsBar({
    super.key,
    required this.chips,
    required this.isLoading,
    required this.onChipTap,
  });

  final List<YtmHomeChip> chips;
  final bool isLoading;
  final ValueChanged<YtmHomeChip> onChipTap;

  @override
  Widget build(BuildContext context) {
    return YtmFeedChipsBar(
      isLoading: isLoading,
      items: chips
          .map(
            (chip) => YtmFeedChipItem(
              label: chip.title,
              isSelected: chip.isSelected,
              onTap: () => onChipTap(chip),
            ),
          )
          .toList(growable: false),
    );
  }
}

class YtmFeedChipsBar extends StatelessWidget {
  const YtmFeedChipsBar({
    super.key,
    required this.items,
    required this.isLoading,
  });

  final List<YtmFeedChipItem> items;
  final bool isLoading;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final count = isLoading && items.isEmpty ? 5 : items.length;
    if (count == 0) return const SizedBox.shrink();

    final textScale =
        MediaQuery.textScalerOf(context).scale(1.0).clamp(1.0, 1.8);
    final barHeight = (48.0 * (textScale > 1.3 ? 1.1 : 1.0)).ceilToDouble();

    return SizedBox(
      height: barHeight,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 16),
        itemCount: count,
        separatorBuilder: (_, _) => const SizedBox(width: 8),
        itemBuilder: (context, index) {
          if (isLoading && items.isEmpty) {
            return Center(
              child: Container(
                width: 82.0 + (index % 3) * 18.0,
                height: 36,
                decoration: BoxDecoration(
                  color: theme.colorScheme.surfaceContainerHigh,
                  borderRadius: BorderRadius.circular(18),
                ),
              ),
            );
          }

          final item = items[index];
          return _FeedChipPill(
            label: item.label,
            selected: item.isSelected,
            onTap: item.onTap,
          );
        },
      ),
    );
  }
}

class _FeedChipPill extends StatelessWidget {
  const _FeedChipPill({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final semantic = AppSemanticColors.of(context);

    final bgColor = selected
        ? semantic.textPrimary
        : theme.colorScheme.surfaceContainerHigh;
    final textColor = selected
        ? semantic.surfaceBase
        : semantic.textPrimary;
    final borderColor = selected ? Colors.transparent : semantic.borderSubtle;

    return Semantics(
      label: label,
      selected: selected,
      button: true,
      child: InkWell(
        borderRadius: BorderRadius.circular(20),
        onTap: onTap,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 48, minWidth: 48),
          child: Center(
            child: Container(
              constraints: const BoxConstraints(minHeight: 36),
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
              decoration: BoxDecoration(
                color: bgColor,
                borderRadius: BorderRadius.circular(18),
                border: Border.all(color: borderColor),
              ),
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.labelLarge?.copyWith(
                  fontSize: 13.5,
                  fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                  color: textColor,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class YtmShelfHeader extends StatelessWidget {
  const YtmShelfHeader({
    super.key,
    required this.title,
    this.strapline,
  });

  final String title;
  final String? strapline;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final semantic = AppSemanticColors.of(context);

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 22, 16, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (strapline != null && strapline!.isNotEmpty) ...[
            Text(
              strapline!.toUpperCase(),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.labelSmall?.copyWith(
                fontSize: 11.5,
                fontWeight: FontWeight.w600,
                letterSpacing: 0.6,
                color: semantic.textSecondary,
              ),
            ),
            const SizedBox(height: 2),
          ],
          Text(
            title,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.headlineSmall?.copyWith(
              fontSize: 24,
              fontWeight: FontWeight.w800,
              letterSpacing: -0.4,
              height: 1.15,
              color: semantic.textPrimary,
            ),
          ),
        ],
      ),
    );
  }
}

class YtmQuickPicksSection extends StatelessWidget {
  const YtmQuickPicksSection({
    super.key,
    required this.shelf,
    required this.onSongTap,
    this.onSongLongPress,
    this.onMoreTap,
    this.moreLabel,
  });

  final YtmHomeShelf shelf;
  final void Function(Song song, List<Song> queue) onSongTap;
  final void Function(Song song, List<Song> queue)? onSongLongPress;
  final void Function(Song song, List<Song> queue)? onMoreTap;
  final String? moreLabel;

  @override
  Widget build(BuildContext context) {
    final songs = shelf.items
        .map((i) => i.song)
        .whereType<Song>()
        .toList(growable: false);
    if (songs.isEmpty) return const SizedBox.shrink();

    final rowsPerCol = shelf.numItemsPerColumn.clamp(3, 4);
    final columns = <List<Song>>[];
    for (var i = 0; i < songs.length; i += rowsPerCol) {
      final end = (i + rowsPerCol).clamp(0, songs.length);
      columns.add(songs.sublist(i, end));
    }

    final screenWidth = MediaQuery.sizeOf(context).width;
    final colWidth = (screenWidth - 52).clamp(240.0, 340.0);
    final maxRowsInFirstCol = columns.first.length;
    final textScaler = MediaQuery.textScalerOf(context);
    final textBlockHeight =
        textScaler.scale(15.0) * 1.25 + textScaler.scale(13.0) * 1.25 + 8.0;
    final rowHeight = textBlockHeight < 52.0 ? 52.0 : textBlockHeight.ceilToDouble();
    final listHeight =
        (maxRowsInFirstCol * rowHeight) + ((maxRowsInFirstCol - 1) * 12.0);
    final theme = Theme.of(context);
    final semantic = AppSemanticColors.of(context);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (shelf.title.isNotEmpty)
          YtmShelfHeader(
            title: shelf.title,
            strapline: shelf.strapline,
          ),
        SizedBox(
          height: listHeight,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 16),
            itemCount: columns.length,
            separatorBuilder: (_, _) => const SizedBox(width: 14),
            itemBuilder: (context, colIndex) {
              final colSongs = columns[colIndex];
              return SizedBox(
                width: colWidth,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    for (var r = 0; r < colSongs.length; r++) ...[
                      if (r > 0) const SizedBox(height: 12),
                      Semantics(
                        label: '${colSongs[r].title}, ${colSongs[r].artist}',
                        button: true,
                        child: InkWell(
                          borderRadius: BorderRadius.circular(10),
                          onTap: () => onSongTap(colSongs[r], songs),
                          onLongPress: onSongLongPress == null
                              ? null
                              : () => onSongLongPress!(colSongs[r], songs),
                          child: SizedBox(
                            height: rowHeight,
                            child: Row(
                              children: [
                                ArtworkImage(
                                  artworkPath: colSongs[r].artworkPath,
                                  size: 52,
                                  maxCacheDimension: 160,
                                  borderRadius: BorderRadius.circular(10),
                                ),
                                const SizedBox(width: 12),
                                Expanded(
                                  child: Column(
                                    mainAxisAlignment: MainAxisAlignment.center,
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        colSongs[r].title,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style:
                                            theme.textTheme.bodyLarge?.copyWith(
                                          fontSize: 15,
                                          fontWeight: FontWeight.w600,
                                          color: semantic.textPrimary,
                                          height: 1.2,
                                        ),
                                      ),
                                      const SizedBox(height: 2),
                                      Text(
                                        colSongs[r].artist,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: theme.textTheme.bodyMedium
                                            ?.copyWith(
                                          fontSize: 13,
                                          color: semantic.textSecondary,
                                          height: 1.2,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                if (onMoreTap != null)
                                  IconButton(
                                    icon: const Icon(
                                      Icons.more_vert_rounded,
                                      size: 20,
                                    ),
                                    color: semantic.textSecondary,
                                    tooltip: moreLabel ?? 'More',
                                    constraints: const BoxConstraints(
                                      minWidth: 48,
                                      minHeight: 48,
                                    ),
                                    onPressed: () =>
                                        onMoreTap!(colSongs[r], songs),
                                  ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              );
            },
          ),
        ),
      ],
    );
  }
}

class YtmCardCarouselSection extends StatelessWidget {
  const YtmCardCarouselSection({
    super.key,
    required this.shelf,
    required this.cardSize,
    required this.borderRadius,
    this.showHeader = true,
    required this.onSongTap,
    required this.onPlaylistTap,
    this.onSongLongPress,
  });

  final YtmHomeShelf shelf;
  final double cardSize;
  final double borderRadius;
  final bool showHeader;
  final void Function(Song song, List<Song> queue) onSongTap;
  final ValueChanged<YtmPlaylistInfo> onPlaylistTap;
  final void Function(Song song, List<Song> queue)? onSongLongPress;

  @override
  Widget build(BuildContext context) {
    if (shelf.items.isEmpty) return const SizedBox.shrink();

    final theme = Theme.of(context);
    final semantic = AppSemanticColors.of(context);
    final textScaler = MediaQuery.textScalerOf(context);
    final textHeight =
        textScaler.scale(14.5) * 1.25 + textScaler.scale(12.5) * 1.25 + 8.0;
    final carouselHeight = (cardSize + 10.0 + textHeight).ceilToDouble();

    final shelfSongs = shelf.items
        .map((i) => i.song)
        .whereType<Song>()
        .toList(growable: false);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (showHeader && shelf.title.isNotEmpty)
          YtmShelfHeader(
            title: shelf.title,
            strapline: shelf.strapline,
          ),
        SizedBox(
          height: carouselHeight,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 16),
            itemCount: shelf.items.length,
            separatorBuilder: (_, _) => const SizedBox(width: 12),
            itemBuilder: (context, index) {
              final item = shelf.items[index];
              final isSong =
                  item.type == YtmHomeItemType.song && item.song != null;
              return SizedBox(
                width: cardSize,
                child: Semantics(
                  label: '${item.title}, ${item.subtitle}',
                  button: true,
                  child: InkWell(
                    borderRadius: BorderRadius.circular(borderRadius),
                    onTap: () {
                      if (isSong) {
                        onSongTap(
                          item.song!,
                          shelfSongs.isNotEmpty ? shelfSongs : [item.song!],
                        );
                      } else if (item.playlist != null) {
                        onPlaylistTap(item.playlist!);
                      }
                    },
                    onLongPress: (isSong && onSongLongPress != null)
                        ? () => onSongLongPress!(
                              item.song!,
                              shelfSongs.isNotEmpty ? shelfSongs : [item.song!],
                            )
                        : null,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        ArtworkImage(
                          artworkPath: item.thumbnailUrl,
                          size: cardSize,
                          maxCacheDimension: 384,
                          borderRadius: BorderRadius.circular(borderRadius),
                        ),
                        const SizedBox(height: 8),
                        Text(
                          item.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.bodyMedium?.copyWith(
                            fontSize: 14.5,
                            fontWeight: FontWeight.w600,
                            color: semantic.textPrimary,
                            height: 1.2,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          item.subtitle,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.bodySmall?.copyWith(
                            fontSize: 12.5,
                            color: semantic.textSecondary,
                            height: 1.2,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              );
            },
          ),
        ),
      ],
    );
  }
}

/// Renders a [YtmHomeShelf] using the shared Quick Picks, mixed, or carousel
/// layout.
Widget buildYtmFeedShelf({
  required YtmHomeShelf shelf,
  required void Function(Song song, List<Song> queue) onSongTap,
  required ValueChanged<YtmPlaylistInfo> onPlaylistTap,
  void Function(Song song, List<Song> queue)? onSongLongPress,
  void Function(Song song, List<Song> queue)? onMoreTap,
  String? moreLabel,
}) {
  switch (shelf.layout) {
    case YtmHomeShelfLayout.quickPicksColumns:
      return YtmQuickPicksSection(
        shelf: shelf,
        onSongTap: onSongTap,
        onSongLongPress: onSongLongPress,
        onMoreTap: onMoreTap,
        moreLabel: moreLabel,
      );
    case YtmHomeShelfLayout.mixedSongsAndCards:
      final songs = shelf.items
          .where((i) => i.type == YtmHomeItemType.song && i.song != null)
          .toList(growable: false);
      final cards = shelf.items
          .where((i) => i.type != YtmHomeItemType.song)
          .toList(growable: false);
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (songs.isNotEmpty)
            YtmQuickPicksSection(
              shelf: YtmHomeShelf(
                id: '${shelf.id}_songs',
                title: shelf.title,
                strapline: shelf.strapline,
                layout: YtmHomeShelfLayout.quickPicksColumns,
                numItemsPerColumn: shelf.numItemsPerColumn,
                items: songs,
              ),
              onSongTap: onSongTap,
              onSongLongPress: onSongLongPress,
              onMoreTap: onMoreTap,
              moreLabel: moreLabel,
            ),
          if (cards.isNotEmpty) ...[
            const SizedBox(height: 16),
            YtmCardCarouselSection(
              shelf: YtmHomeShelf(
                id: '${shelf.id}_cards',
                title: songs.isEmpty ? shelf.title : '',
                layout: YtmHomeShelfLayout.cardCarousel,
                items: cards,
              ),
              cardSize: 164,
              borderRadius: 16,
              showHeader: songs.isEmpty,
              onSongTap: onSongTap,
              onPlaylistTap: onPlaylistTap,
              onSongLongPress: onSongLongPress,
            ),
          ],
        ],
      );
    case YtmHomeShelfLayout.cardCarousel:
      return YtmCardCarouselSection(
        shelf: shelf,
        cardSize: 152,
        borderRadius: 14,
        onSongTap: onSongTap,
        onPlaylistTap: onPlaylistTap,
        onSongLongPress: onSongLongPress,
      );
  }
}

class YtmProfileAvatar extends StatelessWidget {
  const YtmProfileAvatar({
    super.key,
    required this.session,
    required this.initials,
    required this.size,
  });

  final YouTubeAccountSession? session;
  final String initials;
  final double size;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final semantic = AppSemanticColors.of(context);
    final avatarUrl = session?.avatarUrl;
    final hasUrl = avatarUrl != null &&
        avatarUrl.trim().isNotEmpty &&
        !Platform.environment.containsKey('FLUTTER_TEST');

    if (hasUrl) {
      return ClipOval(
        child: Image.network(
          avatarUrl,
          width: size,
          height: size,
          fit: BoxFit.cover,
          errorBuilder: (_, _, _) => _fallbackCircle(theme, semantic),
        ),
      );
    }
    return _fallbackCircle(theme, semantic);
  }

  Widget _fallbackCircle(ThemeData theme, AppSemanticColors semantic) {
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: theme.colorScheme.surfaceContainerHighest,
        border: Border.all(color: semantic.borderSubtle),
      ),
      alignment: Alignment.center,
      child: Text(
        initials.isNotEmpty ? initials : 'P',
        style: TextStyle(
          fontSize: size * 0.40,
          fontWeight: FontWeight.w600,
          color: semantic.textPrimary,
        ),
      ),
    );
  }
}
