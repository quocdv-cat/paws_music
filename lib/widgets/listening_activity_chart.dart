import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../repositories/history_repository.dart';

enum ActivityChartMetric { minutes, plays }

/// Responsive, theme-aware bar chart rendered with [CustomPainter] showing daily
/// listening minutes or play counts over recent days.
class ListeningActivityChart extends StatefulWidget {
  const ListeningActivityChart({
    super.key,
    required this.dailyActivity,
    this.height = 176,
    this.initialMetric = ActivityChartMetric.minutes,
    this.isVi = false,
  });

  final List<DailyListeningActivity> dailyActivity;
  final double height;
  final ActivityChartMetric initialMetric;
  final bool isVi;

  /// Selects X-axis label indices so adjacent date labels never overlap,
  /// skipping interior ticks that would crowd the final day label.
  @visibleForTesting
  static Set<int> selectAxisLabelIndices(
    int count,
    double slotWidth, {
    double minLabelSpacing = 46.0,
  }) {
    if (count <= 0) return const {};
    if (count == 1) return const {0};
    final safeSlot = slotWidth > 0 ? slotWidth : 1.0;
    final stride = math.max(1, (minLabelSpacing / safeSlot).ceil());
    final lastIndex = count - 1;
    final indices = <int>{};
    for (var i = 0; i < count; i += stride) {
      if (i != lastIndex && (lastIndex - i) * safeSlot < minLabelSpacing) {
        continue;
      }
      indices.add(i);
    }
    indices.add(lastIndex);
    return indices;
  }

  @override
  State<ListeningActivityChart> createState() => _ListeningActivityChartState();
}

class _ListeningActivityChartState extends State<ListeningActivityChart> {
  late ActivityChartMetric _metric;
  int? _selectedIndex;

  @override
  void initState() {
    super.initState();
    _metric = widget.initialMetric;
  }

  @override
  void didUpdateWidget(covariant ListeningActivityChart oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.dailyActivity.length != widget.dailyActivity.length) {
      _selectedIndex = null;
    }
  }

  double _valueFor(DailyListeningActivity day) {
    return _metric == ActivityChartMetric.minutes
        ? day.minutes
        : day.playCount.toDouble();
  }

  String _formatDate(DateTime date) {
    final weekdays = widget.isVi
        ? const ['T2', 'T3', 'T4', 'T5', 'T6', 'T7', 'CN']
        : const ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
    final wd = weekdays[(date.weekday - 1).clamp(0, 6)];
    return '$wd ${date.month}/${date.day}';
  }

  String _buildSemanticsLabel() {
    if (widget.dailyActivity.isEmpty) {
      return widget.isVi
          ? 'Biểu đồ hoạt động nghe chưa có dữ liệu.'
          : 'Listening activity chart with no data.';
    }
    final totalPlays = widget.dailyActivity.fold<int>(
      0,
      (sum, d) => sum + d.playCount,
    );
    final totalMinutes = widget.dailyActivity
        .fold<double>(0.0, (sum, d) => sum + d.minutes)
        .round();
    DailyListeningActivity? peakDay;
    for (final day in widget.dailyActivity) {
      if (peakDay == null || _valueFor(day) > _valueFor(peakDay)) {
        peakDay = day;
      }
    }
    final peakText = peakDay != null && _valueFor(peakDay) > 0
        ? (widget.isVi
            ? ' Ngày cao nhất ${_formatDate(peakDay.date)} với ${peakDay.playCount} lượt phát và ${peakDay.minutes.round()} phút.'
            : ' Peak day ${_formatDate(peakDay.date)} with ${peakDay.playCount} plays and ${peakDay.minutes.round()} minutes.')
        : '';
    return widget.isVi
        ? 'Hoạt động nghe ${widget.dailyActivity.length} ngày qua: $totalPlays lượt phát, $totalMinutes phút.$peakText'
        : 'Listening activity for the last ${widget.dailyActivity.length} days: '
            '$totalPlays plays, $totalMinutes minutes total.$peakText';
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final data = widget.dailyActivity;

    final maxVal = data.fold<double>(
      0.0,
      (prev, item) => math.max(prev, _valueFor(item)),
    );
    final hasData = maxVal > 0;
    final selected = (_selectedIndex != null &&
            _selectedIndex! >= 0 &&
            _selectedIndex! < data.length)
        ? data[_selectedIndex!]
        : null;

    return Semantics(
      container: true,
      label: _buildSemanticsLabel(),
      child: Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: colorScheme.surfaceContainerHighest,
          borderRadius: BorderRadius.circular(16),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 8,
              runSpacing: 8,
              children: [
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      widget.isVi ? 'Hoạt động nghe' : 'Listening Activity',
                      style: theme.textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    Text(
                      selected != null
                          ? (widget.isVi
                              ? '${_formatDate(selected.date)}: ${selected.minutes.toStringAsFixed(1)} phút • ${selected.playCount} lượt'
                              : '${_formatDate(selected.date)}: ${selected.minutes.toStringAsFixed(1)} min • ${selected.playCount} plays')
                          : (widget.isVi
                              ? '${data.length} ngày gần nhất'
                              : 'Last ${data.length} days'),
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
                SegmentedButton<ActivityChartMetric>(
                  showSelectedIcon: false,
                  style: ButtonStyle(
                    visualDensity: VisualDensity.compact,
                    tapTargetSize: MaterialTapTargetSize.padded,
                  ),
                  segments: [
                    ButtonSegment(
                      value: ActivityChartMetric.minutes,
                      label: Text(widget.isVi ? 'Phút' : 'Min'),
                    ),
                    ButtonSegment(
                      value: ActivityChartMetric.plays,
                      label: Text(widget.isVi ? 'Lượt' : 'Plays'),
                    ),
                  ],
                  selected: {_metric},
                  onSelectionChanged: (sel) {
                    if (sel.isNotEmpty) {
                      setState(() => _metric = sel.first);
                    }
                  },
                ),
              ],
            ),
            const SizedBox(height: 14),
            if (data.isEmpty)
              SizedBox(
                height: widget.height,
                child: Center(
                  child: Text(
                    widget.isVi
                        ? 'Chưa ghi nhận hoạt động nghe nhạc nào.'
                        : 'No listening activity recorded yet.',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: colorScheme.onSurfaceVariant,
                    ),
                  ),
                ),
              )
            else
              LayoutBuilder(
                builder: (context, constraints) {
                  return GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTapDown: (details) {
                      if (data.isEmpty || constraints.maxWidth <= 0) return;
                      const leftAxisWidth = 34.0;
                      final plotWidth =
                          math.max(1.0, constraints.maxWidth - leftAxisWidth);
                      final dx = details.localPosition.dx - leftAxisWidth;
                      if (dx < 0) return;
                      final idx = ((dx / plotWidth) * data.length)
                          .floor()
                          .clamp(0, data.length - 1);
                      setState(() {
                        _selectedIndex = _selectedIndex == idx ? null : idx;
                      });
                    },
                    child: SizedBox(
                      width: constraints.maxWidth,
                      height: widget.height,
                      child: CustomPaint(
                        painter: _ListeningActivityBarPainter(
                          data: data,
                          metric: _metric,
                          maxVal: hasData ? maxVal : 1.0,
                          hasData: hasData,
                          selectedIndex: _selectedIndex,
                          barColor: colorScheme.primary,
                          selectedBarColor: colorScheme.tertiary,
                          trackColor: colorScheme.surfaceContainerLow,
                          gridColor: colorScheme.outlineVariant.withValues(
                            alpha: 0.45,
                          ),
                          labelColor: colorScheme.onSurfaceVariant,
                          textDirection: Directionality.of(context),
                        ),
                      ),
                    ),
                  );
                },
              ),
          ],
        ),
      ),
    );
  }
}

class _ListeningActivityBarPainter extends CustomPainter {
  _ListeningActivityBarPainter({
    required this.data,
    required this.metric,
    required this.maxVal,
    required this.hasData,
    required this.selectedIndex,
    required this.barColor,
    required this.selectedBarColor,
    required this.trackColor,
    required this.gridColor,
    required this.labelColor,
    required this.textDirection,
  });

  final List<DailyListeningActivity> data;
  final ActivityChartMetric metric;
  final double maxVal;
  final bool hasData;
  final int? selectedIndex;
  final Color barColor;
  final Color selectedBarColor;
  final Color trackColor;
  final Color gridColor;
  final Color labelColor;
  final TextDirection textDirection;

  double _value(DailyListeningActivity day) {
    return metric == ActivityChartMetric.minutes
        ? day.minutes
        : day.playCount.toDouble();
  }

  String _formatAxisVal(double value) {
    if (!hasData) return '0';
    if (metric == ActivityChartMetric.plays) {
      return value.round().toString();
    }
    if (value >= 10) return '${value.round()}m';
    return '${value.toStringAsFixed(1)}m';
  }

  @override
  void paint(Canvas canvas, Size size) {
    if (data.isEmpty || size.width <= 0 || size.height <= 0) return;

    const leftPad = 34.0;
    const topPad = 8.0;
    const bottomPad = 22.0;
    const rightPad = 4.0;

    final chartWidth = math.max(1.0, size.width - leftPad - rightPad);
    final chartHeight = math.max(1.0, size.height - topPad - bottomPad);

    final gridPaint = Paint()
      ..color = gridColor
      ..strokeWidth = 1.0;

    // Draw horizontal guide lines (top, mid, baseline).
    for (final fraction in [0.0, 0.5, 1.0]) {
      final y = topPad + chartHeight * (1.0 - fraction);
      canvas.drawLine(
        Offset(leftPad, y),
        Offset(leftPad + chartWidth, y),
        gridPaint,
      );

      final axisText = _formatAxisVal(maxVal * fraction);
      final tp = TextPainter(
        text: TextSpan(
          text: axisText,
          style: TextStyle(color: labelColor, fontSize: 10),
        ),
        textDirection: textDirection,
      )..layout(maxWidth: leftPad - 4);
      tp.paint(canvas, Offset(0, y - tp.height / 2));
    }

    final count = data.length;
    final slotWidth = chartWidth / count;
    final barWidth = (slotWidth * 0.58).clamp(4.0, 24.0);

    final trackPaint = Paint()..color = trackColor;
    final barPaint = Paint()..color = barColor;
    final selectedPaint = Paint()..color = selectedBarColor;

    // Decide X-axis label indices so adjacent labels never overlap on narrow screens.
    final labelIndices = ListeningActivityChart.selectAxisLabelIndices(
      count,
      slotWidth,
    );

    for (var i = 0; i < count; i++) {
      final centerX = leftPad + slotWidth * (i + 0.5);
      final barLeft = centerX - barWidth / 2;

      // Subtle background slot track.
      final trackRect = RRect.fromRectAndRadius(
        Rect.fromLTWH(barLeft, topPad, barWidth, chartHeight),
        const Radius.circular(4),
      );
      canvas.drawRRect(trackRect, trackPaint);

      final val = _value(data[i]);
      if (hasData && val > 0) {
        final ratio = (val / maxVal).clamp(0.0, 1.0);
        final barHeight = math.max(3.0, chartHeight * ratio);
        final barTop = topPad + chartHeight - barHeight;
        final barRect = RRect.fromRectAndRadius(
          Rect.fromLTWH(barLeft, barTop, barWidth, barHeight),
          const Radius.circular(4),
        );
        canvas.drawRRect(
          barRect,
          i == selectedIndex ? selectedPaint : barPaint,
        );
      }

      if (labelIndices.contains(i)) {
        final d = data[i].date;
        final label = '${d.month}/${d.day}';
        final tp = TextPainter(
          text: TextSpan(
            text: label,
            style: TextStyle(
              color: i == selectedIndex ? selectedBarColor : labelColor,
              fontSize: 10,
              fontWeight:
                  i == selectedIndex ? FontWeight.bold : FontWeight.normal,
            ),
          ),
          textDirection: textDirection,
        )..layout();
        final labelX = (centerX - tp.width / 2).clamp(
          leftPad,
          size.width - tp.width,
        );
        tp.paint(canvas, Offset(labelX, topPad + chartHeight + 6));
      }
    }
  }

  @override
  bool shouldRepaint(covariant _ListeningActivityBarPainter oldDelegate) {
    return oldDelegate.data != data ||
        oldDelegate.metric != metric ||
        oldDelegate.maxVal != maxVal ||
        oldDelegate.hasData != hasData ||
        oldDelegate.selectedIndex != selectedIndex ||
        oldDelegate.barColor != barColor ||
        oldDelegate.selectedBarColor != selectedBarColor ||
        oldDelegate.trackColor != trackColor ||
        oldDelegate.gridColor != gridColor ||
        oldDelegate.labelColor != labelColor;
  }
}
