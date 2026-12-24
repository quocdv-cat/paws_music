import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../core/l10n/app_strings.dart';
import '../models/song.dart';
import '../providers/settings_provider.dart';
import 'artwork_image.dart';

/// Visual themes available for shareable lyric quote cards.
enum LyricCardTheme {
  artworkTint,
  darkObsidian,
  cleanLight,
}

/// Opens a modal bottom sheet allowing the user to pick 1–4 consecutive lyric
/// lines, choose a card theme, preview the rendered card, and share a crisp
/// 3x PNG via `share_plus`.
Future<void> showLyricCardSheet(
  BuildContext context, {
  required Song song,
  required List<String> lines,
  required int initialIndex,
  Color? accentColor,
  Color? backdropColor,
}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: Colors.transparent,
    builder: (_) => LyricCardSheet(
      song: song,
      lines: lines,
      initialIndex: initialIndex,
      accentColor: accentColor,
      backdropColor: backdropColor,
    ),
  );
}

/// Bottom-sheet body for selecting 1–4 consecutive lines and sharing a PNG
/// lyric card captured from a [RepaintBoundary] at `pixelRatio: 3.0`.
class LyricCardSheet extends StatefulWidget {
  const LyricCardSheet({
    super.key,
    required this.song,
    required this.lines,
    required this.initialIndex,
    this.accentColor,
    this.backdropColor,
  });

  static const int maxSelectedLines = 4;

  final Song song;
  final List<String> lines;
  final int initialIndex;
  final Color? accentColor;
  final Color? backdropColor;

  @override
  State<LyricCardSheet> createState() => _LyricCardSheetState();
}

class _LyricCardSheetState extends State<LyricCardSheet> {
  final GlobalKey _cardKey = GlobalKey();
  late List<String> _displayLines;
  late int _startIndex;
  late int _endIndex;
  LyricCardTheme _selectedTheme = LyricCardTheme.artworkTint;
  bool _isSharing = false;

  @override
  void initState() {
    super.initState();
    _initSelection();
  }

  void _initSelection() {
    final nonEmpty = <String>[];
    var mappedInitial = 0;
    for (var i = 0; i < widget.lines.length; i++) {
      final cleaned = widget.lines[i].trim();
      if (cleaned.isEmpty) continue;
      if (i == widget.initialIndex) {
        mappedInitial = nonEmpty.length;
      } else if (i < widget.initialIndex) {
        mappedInitial = nonEmpty.length + 1;
      }
      nonEmpty.add(cleaned);
    }

    _displayLines = nonEmpty.isNotEmpty ? nonEmpty : <String>[widget.song.title];
    final clamped = mappedInitial.clamp(0, _displayLines.length - 1);
    _startIndex = clamped;
    _endIndex = clamped;
  }

  int get _selectedCount => (_endIndex - _startIndex) + 1;

  List<String> get _selectedLines =>
      _displayLines.sublist(_startIndex, _endIndex + 1);

  void _toggleLineIndex(int index) {
    HapticFeedback.selectionClick();
    setState(() {
      if (index >= _startIndex && index <= _endIndex) {
        // Deselect edge lines while keeping at least 1 line selected.
        if (_selectedCount == 1) return;
        if (index == _startIndex) {
          _startIndex++;
        } else if (index == _endIndex) {
          _endIndex--;
        } else {
          // Tapping inside collapses to a single-line anchor at tapped index.
          _startIndex = index;
          _endIndex = index;
        }
        return;
      }

      if (index == _endIndex + 1 &&
          _selectedCount < LyricCardSheet.maxSelectedLines) {
        _endIndex = index;
        return;
      }
      if (index == _startIndex - 1 &&
          _selectedCount < LyricCardSheet.maxSelectedLines) {
        _startIndex = index;
        return;
      }

      // If non-adjacent or exceeding max 4, start a fresh contiguous range.
      if (index > _endIndex) {
        if ((index - _startIndex + 1) <= LyricCardSheet.maxSelectedLines) {
          _endIndex = index;
        } else {
          _startIndex = index;
          _endIndex = index;
        }
      } else {
        if ((_endIndex - index + 1) <= LyricCardSheet.maxSelectedLines) {
          _startIndex = index;
        } else {
          _startIndex = index;
          _endIndex = index;
        }
      }
    });
  }

  bool _resolveIsVietnamese(BuildContext context) {
    try {
      final container = ProviderScope.containerOf(context, listen: false);
      return container.read(appStringsProvider).language == AppLanguage.vi;
    } catch (_) {
      return Localizations.maybeLocaleOf(context)?.languageCode == 'vi';
    }
  }

  Future<void> _shareCard(bool isVi) async {
    if (_isSharing) return;
    setState(() => _isSharing = true);
    try {
      final boundary = _cardKey.currentContext?.findRenderObject()
          as RenderRepaintBoundary?;
      if (boundary == null) {
        throw StateError('Card preview is not ready yet.');
      }

      final image = await boundary.toImage(pixelRatio: 3.0);
      final byteData = await image.toByteData(format: ui.ImageByteFormat.png);
      image.dispose();
      if (byteData == null) {
        throw StateError('Failed to encode PNG bytes.');
      }

      final bytes = byteData.buffer.asUint8List();
      final tempDir = await getTemporaryDirectory();
      final file = File(
        p.join(
          tempDir.path,
          'pawse_lyric_card_${DateTime.now().millisecondsSinceEpoch}.png',
        ),
      );
      await file.writeAsBytes(bytes, flush: true);

      await SharePlus.instance.share(
        ShareParams(
          files: [XFile(file.path, mimeType: 'image/png')],
          text: '${widget.song.title} — ${widget.song.artist}',
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            isVi
                ? 'Không thể tạo thẻ lời bài hát ($e). Vui lòng thử lại.'
                : 'Could not export lyric card ($e). Please try again.',
          ),
        ),
      );
    } finally {
      if (mounted) {
        setState(() => _isSharing = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final isVi = _resolveIsVietnamese(context);
    final accent = widget.accentColor ?? theme.colorScheme.primary;
    final sheetBg = isDark ? const Color(0xFF121318) : const Color(0xFFF6F6F9);
    final maxHeight = MediaQuery.sizeOf(context).height * 0.90;

    return Container(
      constraints: BoxConstraints(maxHeight: maxHeight),
      decoration: BoxDecoration(
        color: sheetBg,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
        border: Border.all(
          color: isDark
              ? Colors.white.withValues(alpha: 0.10)
              : theme.colorScheme.outlineVariant.withValues(alpha: 0.45),
        ),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const SizedBox(height: 10),
          Container(
            width: 38,
            height: 4,
            decoration: BoxDecoration(
              color: theme.colorScheme.onSurfaceVariant.withValues(alpha: 0.35),
              borderRadius: BorderRadius.circular(999),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 14, 14, 8),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    isVi ? 'Chia sẻ thẻ lời' : 'Share lyric card',
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w800,
                      letterSpacing: -0.25,
                    ),
                  ),
                ),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 4,
                  ),
                  decoration: BoxDecoration(
                    color: accent.withValues(alpha: isDark ? 0.18 : 0.12),
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Text(
                    isVi
                        ? '$_selectedCount/${LyricCardSheet.maxSelectedLines} dòng'
                        : '$_selectedCount/${LyricCardSheet.maxSelectedLines} lines',
                    style: theme.textTheme.labelSmall?.copyWith(
                      fontWeight: FontWeight.w700,
                      fontFeatures: const [FontFeature.tabularFigures()],
                      color: isDark
                          ? Color.lerp(accent, Colors.white, 0.35)
                          : Color.lerp(accent, Colors.black, 0.25),
                    ),
                  ),
                ),
                const SizedBox(width: 6),
                IconButton(
                  tooltip: isVi ? 'Đóng' : 'Close',
                  onPressed: () => Navigator.of(context).maybePop(),
                  icon: const Icon(Icons.close_rounded),
                ),
              ],
            ),
          ),
          Flexible(
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(20, 4, 20, 12),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  // Card Preview captured by RepaintBoundary
                  Center(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 380),
                      child: RepaintBoundary(
                        key: _cardKey,
                        child: _LyricCardPreview(
                          song: widget.song,
                          lines: _selectedLines,
                          cardTheme: _selectedTheme,
                          accentColor: accent,
                          backdropColor: widget.backdropColor,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 18),

                  // Theme picker
                  Row(
                    children: [
                      for (final cardTheme in LyricCardTheme.values) ...[
                        Expanded(
                          child: _ThemeOptionChip(
                            label: switch (cardTheme) {
                              LyricCardTheme.artworkTint =>
                                isVi ? 'Màu bìa' : 'Artwork',
                              LyricCardTheme.darkObsidian =>
                                isVi ? 'Tối' : 'Obsidian',
                              LyricCardTheme.cleanLight =>
                                isVi ? 'Sáng' : 'Light',
                            },
                            selected: _selectedTheme == cardTheme,
                            swatchColors: _themeSwatchColors(
                              cardTheme,
                              accent,
                              widget.backdropColor,
                            ),
                            onTap: () {
                              HapticFeedback.selectionClick();
                              setState(() => _selectedTheme = cardTheme);
                            },
                          ),
                        ),
                        if (cardTheme != LyricCardTheme.values.last)
                          const SizedBox(width: 8),
                      ],
                    ],
                  ),
                  const SizedBox(height: 16),

                  // Consecutive line selector
                  Text(
                    isVi
                        ? 'Chọn 1–4 dòng liên tiếp'
                        : 'Select 1–4 consecutive lines',
                    style: theme.textTheme.labelMedium?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 8),
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxHeight: 200),
                    child: Material(
                      color: isDark
                          ? const Color(0xFF191B22)
                          : theme.colorScheme.surfaceContainerLow,
                      borderRadius: BorderRadius.circular(18),
                      clipBehavior: Clip.antiAlias,
                      child: ListView.separated(
                        shrinkWrap: true,
                        padding: const EdgeInsets.symmetric(vertical: 4),
                        itemCount: _displayLines.length,
                        separatorBuilder: (_, _) => Divider(
                          height: 1,
                          indent: 14,
                          endIndent: 14,
                          color: isDark
                              ? Colors.white.withValues(alpha: 0.06)
                              : theme.colorScheme.outlineVariant
                                  .withValues(alpha: 0.35),
                        ),
                        itemBuilder: (context, index) {
                          final isSelected =
                              index >= _startIndex && index <= _endIndex;
                          return InkWell(
                            onTap: () => _toggleLineIndex(index),
                            child: AnimatedContainer(
                              duration: const Duration(milliseconds: 160),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 14,
                                vertical: 10,
                              ),
                              color: isSelected
                                  ? accent.withValues(
                                      alpha: isDark ? 0.18 : 0.12,
                                    )
                                  : Colors.transparent,
                              child: Row(
                                children: [
                                  Icon(
                                    isSelected
                                        ? Icons.check_circle_rounded
                                        : Icons.circle_outlined,
                                    size: 18,
                                    color: isSelected
                                        ? accent
                                        : theme.colorScheme.onSurfaceVariant
                                            .withValues(alpha: 0.45),
                                  ),
                                  const SizedBox(width: 10),
                                  Expanded(
                                    child: Text(
                                      _displayLines[index],
                                      maxLines: 2,
                                      overflow: TextOverflow.ellipsis,
                                      style: theme.textTheme.bodyMedium
                                          ?.copyWith(
                                        fontWeight: isSelected
                                            ? FontWeight.w700
                                            : FontWeight.w500,
                                        color: isSelected
                                            ? theme.colorScheme.onSurface
                                            : theme
                                                .colorScheme.onSurfaceVariant,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          );
                        },
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 6, 20, 18),
            child: SizedBox(
              width: double.infinity,
              height: 50,
              child: FilledButton.icon(
                onPressed: _isSharing ? null : () => _shareCard(isVi),
                style: FilledButton.styleFrom(
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(16),
                  ),
                ),
                icon: _isSharing
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(strokeWidth: 2.2),
                      )
                    : const Icon(Icons.share_rounded, size: 19),
                label: Text(
                  _isSharing
                      ? (isVi ? 'Đang tạo ảnh...' : 'Rendering card...')
                      : (isVi ? 'Chia sẻ ảnh PNG' : 'Share PNG card'),
                  style: const TextStyle(fontWeight: FontWeight.w700),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  static List<Color> _themeSwatchColors(
    LyricCardTheme cardTheme,
    Color accent,
    Color? backdrop,
  ) {
    return switch (cardTheme) {
      LyricCardTheme.artworkTint => [
          Color.lerp(backdrop ?? accent, const Color(0xFF141824), 0.45)!,
          Color.lerp(accent, const Color(0xFF0A0D14), 0.72)!,
        ],
      LyricCardTheme.darkObsidian => const [
          Color(0xFF171A21),
          Color(0xFF0C0E12),
        ],
      LyricCardTheme.cleanLight => const [
          Color(0xFFFAF9F6),
          Color(0xFFECEAE4),
        ],
    };
  }
}

class _LyricCardPreview extends StatelessWidget {
  const _LyricCardPreview({
    required this.song,
    required this.lines,
    required this.cardTheme,
    required this.accentColor,
    this.backdropColor,
  });

  final Song song;
  final List<String> lines;
  final LyricCardTheme cardTheme;
  final Color accentColor;
  final Color? backdropColor;

  @override
  Widget build(BuildContext context) {
    final baseFontFamily = Theme.of(context).textTheme.headlineSmall?.fontFamily;
    final lineCount = lines.length;
    final quoteFontSize = switch (lineCount) {
      1 => 23.0,
      2 => 20.5,
      3 => 18.5,
      _ => 17.0,
    };

    final Gradient bgGradient;
    final Color fgPrimary;
    final Color fgSecondary;
    final Color borderColor;
    final Color quoteTint;
    final List<BoxShadow> cardShadow;

    switch (cardTheme) {
      case LyricCardTheme.artworkTint:
        final topColor = Color.lerp(
          backdropColor ?? accentColor,
          const Color(0xFF161A26),
          0.52,
        )!;
        final bottomColor = Color.lerp(
          accentColor,
          const Color(0xFF0A0C12),
          0.76,
        )!;
        bgGradient = LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [topColor, bottomColor],
        );
        fgPrimary = const Color(0xFFF7F8FB);
        fgSecondary = Color.lerp(fgPrimary, accentColor, 0.24)!
            .withValues(alpha: 0.82);
        borderColor = Colors.white.withValues(alpha: 0.16);
        quoteTint = Color.lerp(fgPrimary, accentColor, 0.35)!
            .withValues(alpha: 0.72);
        cardShadow = [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.28),
            offset: const Offset(0, 12),
            blurRadius: 28,
          ),
        ];
      case LyricCardTheme.darkObsidian:
        bgGradient = const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xFF181B22), Color(0xFF0D0F14)],
        );
        fgPrimary = const Color(0xFFF4F5F7);
        fgSecondary = const Color(0xFFD0D4DE).withValues(alpha: 0.78);
        borderColor = Colors.white.withValues(alpha: 0.10);
        quoteTint = Color.lerp(fgPrimary, accentColor, 0.45)!
            .withValues(alpha: 0.75);
        cardShadow = [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.34),
            offset: const Offset(0, 12),
            blurRadius: 28,
          ),
        ];
      case LyricCardTheme.cleanLight:
        bgGradient = const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xFFFAF9F6), Color(0xFFF0EEE8)],
        );
        fgPrimary = const Color(0xFF15171C);
        fgSecondary = const Color(0xFF434852);
        borderColor = const Color(0xFF15171C).withValues(alpha: 0.10);
        quoteTint = Color.lerp(fgPrimary, accentColor, 0.40)!
            .withValues(alpha: 0.70);
        cardShadow = [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.10),
            offset: const Offset(0, 10),
            blurRadius: 24,
          ),
        ];
    }

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(22),
      decoration: BoxDecoration(
        gradient: bgGradient,
        borderRadius: BorderRadius.circular(24),
        border: Border.all(color: borderColor, width: 1.0),
        boxShadow: cardShadow,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              ArtworkImage(
                artworkPath: song.artworkPath,
                size: 46,
                borderRadius: BorderRadius.circular(10),
                enableFrameFade: false,
                placeholder: Container(
                  width: 46,
                  height: 46,
                  decoration: BoxDecoration(
                    color: fgPrimary.withValues(alpha: 0.10),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Icon(
                    Icons.music_note_rounded,
                    size: 22,
                    color: fgSecondary,
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      song.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontFamily: baseFontFamily,
                        fontSize: 15,
                        fontWeight: FontWeight.w700,
                        letterSpacing: -0.2,
                        color: fgPrimary,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      song.artist,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontFamily: baseFontFamily,
                        fontSize: 12.5,
                        fontWeight: FontWeight.w500,
                        color: fgSecondary,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 20),
          Icon(
            Icons.format_quote_rounded,
            size: 24,
            color: quoteTint,
          ),
          const SizedBox(height: 8),
          for (var i = 0; i < lines.length; i++) ...[
            Text(
              lines[i],
              style: TextStyle(
                fontFamily: baseFontFamily,
                fontSize: quoteFontSize,
                fontWeight: FontWeight.w700,
                height: 1.32,
                letterSpacing: -0.3,
                color: fgPrimary,
              ),
            ),
            if (i != lines.length - 1) const SizedBox(height: 8),
          ],
          const SizedBox(height: 22),
          Row(
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(5),
                child: Image.asset(
                  'assets/images/app_logo.png',
                  width: 18,
                  height: 18,
                  fit: BoxFit.cover,
                  errorBuilder: (_, _, _) => Icon(
                    Icons.pets_rounded,
                    size: 16,
                    color: fgSecondary,
                  ),
                ),
              ),
              const SizedBox(width: 7),
              Text(
                'Pawse',
                style: TextStyle(
                  fontFamily: baseFontFamily,
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 0.2,
                  color: fgSecondary,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _ThemeOptionChip extends StatelessWidget {
  const _ThemeOptionChip({
    required this.label,
    required this.selected,
    required this.swatchColors,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final List<Color> swatchColors;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    return Material(
      color: selected
          ? theme.colorScheme.primary.withValues(alpha: isDark ? 0.18 : 0.12)
          : (isDark
              ? const Color(0xFF191B22)
              : theme.colorScheme.surfaceContainerLow),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(
          color: selected
              ? theme.colorScheme.primary
              : (isDark
                  ? Colors.white.withValues(alpha: 0.10)
                  : theme.colorScheme.outlineVariant.withValues(alpha: 0.45)),
          width: selected ? 1.4 : 0.9,
        ),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Container(
                width: 16,
                height: 16,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  gradient: LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: swatchColors,
                  ),
                  border: Border.all(
                    color: Colors.black.withValues(alpha: 0.18),
                    width: 0.7,
                  ),
                ),
              ),
              const SizedBox(width: 7),
              Flexible(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.labelMedium?.copyWith(
                    fontWeight: selected ? FontWeight.w800 : FontWeight.w600,
                    color: selected
                        ? theme.colorScheme.primary
                        : theme.colorScheme.onSurface,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
