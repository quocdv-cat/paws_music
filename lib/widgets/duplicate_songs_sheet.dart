import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/l10n/app_strings.dart';
import '../providers/database_provider.dart';
import '../providers/discovery_provider.dart';
import '../providers/library_provider.dart';
import '../providers/music_library_provider.dart';
import '../providers/settings_provider.dart';
import '../repositories/song_repository.dart';

Future<void> showDuplicateSongsSheet(
  BuildContext context,
  WidgetRef ref,
) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: true,
    builder: (_) => const _DuplicateSongsSheet(),
  );
}

class _DuplicateSongsSheet extends ConsumerStatefulWidget {
  const _DuplicateSongsSheet();

  @override
  ConsumerState<_DuplicateSongsSheet> createState() =>
      _DuplicateSongsSheetState();
}

class _DuplicateSongsSheetState extends ConsumerState<_DuplicateSongsSheet> {
  bool _isLoading = true;
  bool _isMerging = false;
  List<DuplicateGroup> _groups = const [];
  Object? _error;

  @override
  void initState() {
    super.initState();
    _loadGroups(notifyLoading: false);
  }

  Future<void> _loadGroups({bool notifyLoading = true}) async {
    if (notifyLoading && mounted) {
      setState(() {
        _isLoading = true;
        _error = null;
      });
    }

    try {
      final groups = await ref.read(songRepositoryProvider).findDuplicateGroups();
      if (!mounted) return;
      setState(() {
        _groups = groups;
        _isLoading = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _error = error;
        _isLoading = false;
      });
    }
  }

  Future<void> _confirmDeduplicate(bool isVi) async {
    if (_isMerging || _groups.isEmpty) return;

    setState(() => _isMerging = true);
    try {
      final removedCount = await ref
          .read(songRepositoryProvider)
          .deduplicateSongs(groups: _groups);

      ref.invalidate(librarySongsProvider);
      ref.invalidate(paginatedLibrarySongsProvider);
      ref.invalidate(playlistsProvider);
      ref.invalidate(storageStatsProvider);
      ref.invalidate(albumsListProvider);
      ref.invalidate(artistsListProvider);
      ref.invalidate(genresListProvider);
      ref.invalidate(favoriteSongsProvider);

      if (!mounted) return;
      final messenger = ScaffoldMessenger.maybeOf(context);
      Navigator.of(context).pop();
      messenger?.showSnackBar(
        SnackBar(
          content: Text(
            isVi
                ? 'Đã gộp và xóa $removedCount bài hát trùng lặp'
                : 'Merged and removed $removedCount duplicate track${removedCount == 1 ? '' : 's'}',
          ),
        ),
      );
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _isMerging = false;
        _error = error;
      });
    }
  }

  String _reasonLabel(DuplicateMatchReason reason, bool isVi) {
    return switch (reason) {
      DuplicateMatchReason.exactPath =>
        isVi ? 'Trùng đường dẫn' : 'Exact Path',
      DuplicateMatchReason.contentUriAndPath =>
        isVi ? 'MediaStore + Tệp' : 'MediaStore + File',
      DuplicateMatchReason.metadataFingerprint =>
        isVi ? 'Tên + Nghệ sĩ + Thời lượng' : 'Metadata Match',
    };
  }

  Color _reasonColor(DuplicateMatchReason reason, ColorScheme scheme) {
    return switch (reason) {
      DuplicateMatchReason.exactPath => scheme.primaryContainer,
      DuplicateMatchReason.contentUriAndPath => scheme.tertiaryContainer,
      DuplicateMatchReason.metadataFingerprint => scheme.secondaryContainer,
    };
  }

  Color _reasonTextColor(DuplicateMatchReason reason, ColorScheme scheme) {
    return switch (reason) {
      DuplicateMatchReason.exactPath => scheme.onPrimaryContainer,
      DuplicateMatchReason.contentUriAndPath => scheme.onTertiaryContainer,
      DuplicateMatchReason.metadataFingerprint => scheme.onSecondaryContainer,
    };
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final isVi = ref.watch(appStringsProvider).language == AppLanguage.vi;
    final totalDuplicates =
        _groups.fold<int>(0, (sum, g) => sum + g.duplicates.length);

    return ConstrainedBox(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.sizeOf(context).height * 0.82,
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 4, 20, 20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Icon(Icons.auto_fix_high_rounded, color: scheme.primary),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    isVi ? 'Bài hát trùng lặp' : 'Duplicate Songs',
                    style: theme.textTheme.titleLarge?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                if (!_isLoading && _groups.isNotEmpty)
                  Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                    decoration: BoxDecoration(
                      color: scheme.primaryContainer,
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Text(
                      isVi
                          ? '$totalDuplicates bản trùng'
                          : '$totalDuplicates duplicate${totalDuplicates == 1 ? '' : 's'}',
                      style: theme.textTheme.labelMedium?.copyWith(
                        color: scheme.onPrimaryContainer,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 12),
            if (_isLoading)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 36),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const CircularProgressIndicator(),
                    const SizedBox(height: 14),
                    Text(
                      isVi
                          ? 'Đang quét các bài hát trùng lặp...'
                          : 'Scanning library for duplicates...',
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              )
            else if (_error != null)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 20),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.error_outline_rounded,
                        size: 40, color: scheme.error),
                    const SizedBox(height: 10),
                    Text(
                      '$_error',
                      textAlign: TextAlign.center,
                      style: TextStyle(color: scheme.error),
                    ),
                    const SizedBox(height: 14),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.end,
                      children: [
                        TextButton(
                          onPressed: () => Navigator.of(context).pop(),
                          child: Text(isVi ? 'Đóng' : 'Close'),
                        ),
                        const SizedBox(width: 8),
                        FilledButton(
                          onPressed: _loadGroups,
                          child: Text(isVi ? 'Thử lại' : 'Retry'),
                        ),
                      ],
                    ),
                  ],
                ),
              )
            else if (_groups.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 28),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.check_circle_outline_rounded,
                      size: 44,
                      color: scheme.primary,
                    ),
                    const SizedBox(height: 12),
                    Text(
                      isVi
                          ? 'Không tìm thấy bài hát trùng lặp nào'
                          : 'No duplicate songs found',
                      style: theme.textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      isVi
                          ? 'Thư viện của bạn đã gọn gàng.'
                          : 'Your music library is already clean.',
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                    const SizedBox(height: 18),
                    Align(
                      alignment: Alignment.centerRight,
                      child: FilledButton(
                        onPressed: () => Navigator.of(context).pop(),
                        child: Text(isVi ? 'Đóng' : 'Close'),
                      ),
                    ),
                  ],
                ),
              )
            else ...[
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: scheme.surfaceContainerHighest.withValues(alpha: 0.65),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(
                      Icons.merge_type_rounded,
                      size: 18,
                      color: scheme.primary,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        isVi
                            ? 'Lượt phát, trạng thái yêu thích và danh sách phát sẽ được gộp vào bản chính trước khi xóa các bản trùng.'
                            : 'Play counts, favorites, and playlist entries will be merged into the kept track before removing duplicates.',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 12),
              Flexible(
                child: ListView.separated(
                  shrinkWrap: true,
                  itemCount: _groups.length,
                  separatorBuilder: (_, _) => const Divider(height: 1),
                  itemBuilder: (context, index) {
                    final group = _groups[index];
                    final dupCount = group.duplicates.length;
                    return ListTile(
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 4,
                        vertical: 4,
                      ),
                      title: Text(
                        group.canonical.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontWeight: FontWeight.w600),
                      ),
                      subtitle: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '${group.canonical.artist} • +$dupCount ${isVi ? 'bản trùng' : 'duplicate${dupCount == 1 ? '' : 's'}'}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          const SizedBox(height: 4),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: 2,
                            ),
                            decoration: BoxDecoration(
                              color: _reasonColor(group.reason, scheme),
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: Text(
                              _reasonLabel(group.reason, isVi),
                              style: theme.textTheme.labelSmall?.copyWith(
                                color: _reasonTextColor(group.reason, scheme),
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                        ],
                      ),
                    );
                  },
                ),
              ),
              const SizedBox(height: 14),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton(
                      onPressed:
                          _isMerging ? null : () => Navigator.of(context).pop(),
                      child: Text(isVi ? 'Hủy' : 'Cancel'),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    flex: 2,
                    child: FilledButton.icon(
                      onPressed:
                          _isMerging ? null : () => _confirmDeduplicate(isVi),
                      icon: _isMerging
                          ? const SizedBox(
                              width: 16,
                              height: 16,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Icon(Icons.cleaning_services_rounded),
                      label: Text(
                        isVi
                            ? 'Gộp & xóa ($totalDuplicates)'
                            : 'Merge & Remove ($totalDuplicates)',
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }
}
