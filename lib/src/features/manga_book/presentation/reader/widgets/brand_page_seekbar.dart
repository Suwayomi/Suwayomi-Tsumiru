// Copyright (c) 2022 Contributors to the Suwayomi project
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'dart:math';
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';

import '../../../../../constants/app_sizes.dart';
import '../../../../../utils/extensions/custom_extensions.dart';
import '../../../../../utils/theme/brand.dart';

class BrandPageSeekBar extends StatelessWidget {
  const BrandPageSeekBar({
    super.key,
    required this.currentValue,
    required this.maxValue,
    required this.onChanged,
    this.axis = Axis.horizontal,
    this.inverted = false,
    this.capsuleColor,
  });

  /// 0-based current page.
  final int currentValue;

  /// Total page count.
  final int maxValue;
  final ValueChanged<int> onChanged;
  final Axis axis;

  /// Flip the fill/seek direction (RTL paging).
  final bool inverted;

  /// Use readerNavSurface vertically so the seek bar matches its chapter buttons.
  final Color? capsuleColor;

  void _seek(Offset local, Size size) {
    final lastIndex = max(maxValue - 1, 1);
    var frac = axis == Axis.horizontal
        ? (local.dx / size.width)
        : (local.dy / size.height);
    frac = frac.clamp(0.0, 1.0);
    if (inverted) frac = 1 - frac;
    onChanged((frac * lastIndex).round());
  }

  @override
  Widget build(BuildContext context) {
    // No pages means clamp(1, 0) would throw.
    if (maxValue < 1) return const SizedBox.shrink();
    final cs = context.theme.colorScheme;
    final brand = BrandColors.of(context);
    final flat = brand.flat;
    final lastIndex = max(maxValue - 1, 1);
    final progress = (currentValue / lastIndex).clamp(0.0, 1.0);
    final position = inverted ? 1 - progress : progress;

    final bar = LayoutBuilder(
      builder: (context, constraints) {
        final size = constraints.biggest;
        return GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTapDown: (d) => _seek(d.localPosition, size),
          onHorizontalDragUpdate: axis == Axis.horizontal
              ? (d) => _seek(d.localPosition, size)
              : null,
          onVerticalDragUpdate: axis == Axis.vertical
              ? (d) => _seek(d.localPosition, size)
              : null,
          child: CustomPaint(
            size: Size.infinite,
            painter: _SeekPainter(
              axis: axis,
              position: position,
              inverted: inverted,
              scheme: cs,
              gradient: brand.gradient,
              onGradient: brand.onGradient,
              count: maxValue,
              flat: flat,
            ),
          ),
        );
      },
    );

    final numStyle = TextStyle(
      fontSize: 13,
      fontWeight: FontWeight.w600,
      color: cs.onSurface,
      fontFeatures: const [ui.FontFeature.tabularFigures()],
    );
    final current =
        Text("${(currentValue + 1).clamp(1, maxValue)}", style: numStyle);
    final total = Text("$maxValue", style: numStyle);
    const thickness = 26.0;
    const gap = SizedBox.square(dimension: 10);

    final content = axis == Axis.horizontal
        ? Row(
            children: [
              inverted ? total : current,
              gap,
              Expanded(child: SizedBox(height: thickness, child: bar)),
              gap,
              inverted ? current : total,
            ],
          )
        : Column(
            children: [
              current,
              gap,
              Expanded(child: SizedBox(width: thickness, child: bar)),
              gap,
              total,
            ],
          );

    return Card(
      color:
          capsuleColor ??
          (flat
              ? cs.surface
              : context.theme.appBarTheme.backgroundColor?.withValues(
                  alpha: .7,
                )),
      shape: RoundedRectangleBorder(
        borderRadius: KBorderRadius.r32.radius,
        side: flat ? BorderSide(color: cs.outline) : BorderSide.none,
      ),
      child: Padding(
        padding: axis == Axis.horizontal
            ? const EdgeInsets.symmetric(horizontal: 16, vertical: 6)
            : const EdgeInsets.symmetric(horizontal: 6, vertical: 16),
        child: content,
      ),
    );
  }
}

class _SeekPainter extends CustomPainter {
  _SeekPainter({
    required this.axis,
    required this.position,
    required this.inverted,
    required this.scheme,
    required this.gradient,
    required this.onGradient,
    required this.count,
    required this.flat,
  });

  final Axis axis;
  final double position;
  final bool inverted;
  final ColorScheme scheme;
  final Gradient gradient;
  final Color onGradient;

  final int count;
  final bool flat;

  @override
  void paint(Canvas canvas, Size size) {
    const t = 9.0;
    final radius = Radius.circular(t / 2);
    final horizontal = axis == Axis.horizontal;
    final length = horizontal ? size.width : size.height;
    final cross = horizontal ? size.height / 2 : size.width / 2;

    Rect bar(double from, double to) => horizontal
        ? Rect.fromLTRB(from, cross - t / 2, to, cross + t / 2)
        : Rect.fromLTRB(cross - t / 2, from, cross + t / 2, to);
    Offset along(double d) => horizontal ? Offset(d, cross) : Offset(cross, d);

    canvas.drawRRect(
      RRect.fromRectAndRadius(bar(0, length), radius),
      Paint()..color = scheme.primary.withValues(alpha: 0.22),
    );

    final marker = (length * position).clamp(0.0, length);
    final filled = inverted ? bar(marker, length) : bar(0, marker);
    if ((horizontal ? filled.width : filled.height) > 0.5) {
      canvas.drawRRect(
        RRect.fromRectAndRadius(filled, radius),
        flat
            ? (Paint()..color = scheme.primary)
            : (Paint()..shader = gradient.createShader(filled)),
      );
    }

    if (count > 1) {
      final onFill = Paint()..color = onGradient.withValues(alpha: 0.45);
      final onTrack = Paint()..color = scheme.onSurface.withValues(alpha: 0.4);
      for (var i = 0; i < count; i++) {
        final frac = i / (count - 1);
        final tickFilled = inverted ? frac >= position : frac <= position;
        canvas.drawCircle(
          along(length * frac),
          1.0,
          tickFilled ? onFill : onTrack,
        );
      }
    }

    final pos = marker;
    const half = 13.0;
    const mkt = 4.0;
    final p1 =
        horizontal ? Offset(pos, cross - half) : Offset(cross - half, pos);
    final p2 =
        horizontal ? Offset(pos, cross + half) : Offset(cross + half, pos);
    if (!flat) {
      canvas.drawLine(
        p1,
        p2,
        Paint()
          ..color = scheme.primary.withValues(alpha: 0.55)
          ..strokeWidth = mkt + 5
          ..strokeCap = StrokeCap.round
          ..maskFilter = const ui.MaskFilter.blur(BlurStyle.normal, 5),
      );
    }
    final markerRect = Rect.fromPoints(p1, p2).inflate(mkt);
    canvas.drawLine(
      p1,
      p2,
      flat
          ? (Paint()
              ..color = scheme.primary
              ..strokeWidth = mkt
              ..strokeCap = StrokeCap.round)
          : (Paint()
              ..shader = gradient.createShader(markerRect)
              ..strokeWidth = mkt
              ..strokeCap = StrokeCap.round),
    );
  }

  @override
  bool shouldRepaint(_SeekPainter old) =>
      old.position != position ||
      old.inverted != inverted ||
      old.axis != axis ||
      old.scheme != scheme ||
      old.gradient != gradient ||
      old.onGradient != onGradient ||
      old.count != count ||
      old.flat != flat;
}
