// Copyright (c) 2022 Contributors to the Suwayomi project
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'dart:math';

import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:flutter/rendering.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../constants/app_sizes.dart';
import '../../../constants/enum.dart';
import '../../../features/manga_book/domain/manga/manga_model.dart';
import '../../../features/offline/data/offline_download_providers.dart';
import '../../../graphql/__generated__/schema.graphql.dart';
import '../../../utils/extensions/custom_extensions.dart';
import '../../../utils/misc/language_flag.dart';
import '../../../utils/theme/brand.dart';
import '../../server_image.dart';
import '../providers/manga_cover_providers.dart';

const double _kBadgeSlant = 6;

const double _kBadgeRadius = 8;

/// Inverse line-height multiplier keeps the emoji line box exactly one strip tall.
const double _kFlagFontRatio = .7;

double _badgeTextScale(BuildContext context) =>
    (MediaQuery.textScalerOf(context).scale(14) / 14).clamp(1.0, 1.4);

double _stripHeight(BuildContext context) => 20 * _badgeTextScale(context);

/// Fill segments have no padding/slant inset so artwork reaches the diagonal.
typedef _Segment = ({Decoration decoration, Widget child, bool fill});

/// Badge corners are physical; pin direction so RTL locales cannot mirror clusters.
const _kPhysical = TextDirection.ltr;

/// Whole calendar months since the latest upload, or null when the badge stays hidden.
int? noNewChaptersAgeMonths({
  required Enum$MangaStatus status,
  required String? uploadDateMillis,
  required bool isLocal,
  required int thresholdMonths,
}) {
  if (isLocal) return null;
  if (status == Enum$MangaStatus.COMPLETED ||
      status == Enum$MangaStatus.CANCELLED ||
      status == Enum$MangaStatus.ON_HIATUS) {
    return null;
  }
  final millis = int.tryParse(uploadDateMillis ?? '');
  if (millis == null || millis <= 0) return null;
  final uploaded = DateTime.fromMillisecondsSinceEpoch(millis);
  final current = DateTime.now();
  if (uploaded.isAfter(current)) return null;
  var months =
      (current.year - uploaded.year) * 12 + (current.month - uploaded.month);
  final lastDay = DateTime(current.year, current.month + 1, 0).day;
  if (current.day < min(uploaded.day, lastDay)) months -= 1;
  if (months < thresholdMonths) return null;
  return months;
}

class MangaBadgesRow extends ConsumerWidget {
  const MangaBadgesRow({
    super.key,
    required this.manga,
    this.showCountBadges = false,
    this.padding,
  });
  final MangaDto manga;

  /// False shows only the library marker; true uses the configured library badge set.
  final bool showCountBadges;
  final EdgeInsetsGeometry? padding;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = context.theme.colorScheme;
    final height = _stripHeight(context);

    if (!showCountBadges) {
      if (!manga.user.inLibrary.ifNull()) return const SizedBox.shrink();
      return Padding(
        padding: padding ?? KEdgeInsets.a8.size,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          textDirection: _kPhysical,
          children: [
            _BadgeStrip(
              height: height,
              side: BadgeSide.left,
              segments: [
                _iconSegment(
                  FluentIcons.library_24_regular,
                  scheme.primary,
                  scheme.onPrimary,
                  height,
                ),
              ],
            ),
          ],
        ),
      );
    }

    final layout = ref.watch(libraryBadgeLayoutProvider);
    final unreadMode =
        ref.watch(unreadBadgeStyleProvider) ?? UnreadBadgeMode.count;
    final downloadedBadge = ref.watch(downloadedBadgeProvider).ifNull(true);
    final languageBadge = ref.watch(languageBadgeProvider).ifNull(false);
    final sourceBadge = ref.watch(sourceBadgeProvider).ifNull(false);
    final noNewChaptersBadge =
        ref.watch(noNewChaptersBadgeProvider).ifNull(false);
    final noNewChaptersThreshold =
        ref.watch(noNewChaptersThresholdMonthsProvider).ifNull(3);
    final onDevice =
        ref.watch(onDeviceBadgeProvider).ifNull(true) &&
        (ref.watch(offlineDeviceMangaIdsProvider).value ?? const <int>{})
            .contains(manga.id);

    final source = manga.source;
    final isLocal = source?.lang == kLocalSourceLang;
    final langCode = source?.lang;
    final langFlag = isLocal ? null : languageFlagEmoji(langCode);

    _Segment? segmentFor(LibraryBadge badge) {
      switch (badge) {
        case LibraryBadge.unread:
          if (!unreadMode.isVisible ||
              !manga.user.unreadCount.isGreaterThan(0)) {
            return null;
          }
          return unreadMode == UnreadBadgeMode.dot
              ? _plainSegment(scheme.primary, height)
              : _textSegment(
                  '${manga.user.unreadCount.getValueOnNullOrNegative()}',
                  scheme.primary,
                  scheme.onPrimary,
                );
        case LibraryBadge.downloaded:
          if (!downloadedBadge || !manga.user.downloadCount.isGreaterThan(0)) {
            return null;
          }
          return _textSegment(
            '${manga.user.downloadCount.getValueOnNullOrNegative()}',
            scheme.tertiary,
            scheme.onTertiary,
          );
        case LibraryBadge.onDevice:
          if (!onDevice) return null;
          final brand = BrandColors.of(context);
          return (
            decoration: brand.flat
                ? BoxDecoration(color: scheme.primary)
                : BoxDecoration(gradient: brand.gradient),
            child: Icon(
              FluentIcons.checkmark_circle_24_filled,
              color: brand.onGradient,
              size: height * .8,
            ),
            fill: false,
          );
        case LibraryBadge.language:
          if (!languageBadge || langCode == null || isLocal) return null;
          return langFlag != null
              ? (
                  decoration: BoxDecoration(color: scheme.surface),
                  child: Text(
                    langFlag,
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: height * _kFlagFontRatio,
                      // A full-strip line box avoids emoji font ascent/descent shifting the glyph.
                      height: 1 / _kFlagFontRatio,
                      // Trim overflow symmetrically instead of using the font ascent/descent ratio.
                      leadingDistribution: TextLeadingDistribution.even,
                    ),
                  ),
                  fill: false,
                )
              : _textSegment(
                  langCode.toUpperCase(),
                  scheme.secondary,
                  scheme.onSecondary,
                );
        case LibraryBadge.noNewChapters:
          if (!noNewChaptersBadge) return null;
          final ageMonths = noNewChaptersAgeMonths(
            status: manga.status,
            uploadDateMillis: manga.latestUploadedChapter?.uploadDate,
            isLocal: isLocal,
            thresholdMonths: noNewChaptersThreshold,
          );
          if (ageMonths == null) return null;
          return _textSegment(
            context.l10n.noNewChaptersMonths(ageMonths),
            scheme.error,
            scheme.onError,
          );
        case LibraryBadge.source:
          if (!sourceBadge || source == null) return null;
          // Local Source has no extension icon to fetch.
          return isLocal
              ? _iconSegment(
                  FluentIcons.folder_24_regular,
                  scheme.secondary,
                  scheme.onSecondary,
                  height,
                )
              : (
                  decoration: BoxDecoration(color: scheme.surface),
                  child: _SourceIcon(
                    iconUrl: source.iconUrl,
                    size: height * .8,
                  ),
                  fill: false,
                );
      }
    }

    final left = <_Segment>[];
    final right = <_Segment>[];
    _Segment? age;
    BadgeSide? ageSide;
    for (final placement in layout) {
      final segment = segmentFor(placement.badge);
      if (segment == null) continue;
      if (placement.badge == LibraryBadge.noNewChapters) {
        age = segment;
        ageSide = placement.side;
        continue;
      }
      (placement.side == BadgeSide.left ? left : right).add(segment);
    }
    if (age != null) {
      if (ageSide == BadgeSide.left) {
        left.insert(0, age);
      } else {
        right.add(age);
      }
    }
    if (left.isEmpty && right.isEmpty) return const SizedBox.shrink();

    final leftStrip = _BadgeStrip(
      segments: left,
      side: BadgeSide.left,
      height: height,
    );
    final rightStrip = _BadgeStrip(
      segments: right,
      side: BadgeSide.right,
      height: height,
    );

    // List rows provide unbounded width; fall back to a min-width badge row.
    return LayoutBuilder(
      builder: (context, constraints) {
        if (!constraints.hasBoundedWidth) {
          return Padding(
            padding: padding ?? KEdgeInsets.a8.size,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              textDirection: _kPhysical,
              children: [
                if (left.isNotEmpty) leftStrip,
                if (left.isNotEmpty && right.isNotEmpty)
                  const SizedBox(width: 4),
                if (right.isNotEmpty) rightStrip,
              ],
            ),
          );
        }
        // Narrow covers keep a tighter inset so both corner badges fit.
        final inset =
            padding ??
            (constraints.maxWidth < 100
                ? const EdgeInsets.all(4)
                : KEdgeInsets.a8.size);
        return Padding(
          padding: inset,
          child: _BadgeSlots(
            left: left.isEmpty ? null : leftStrip,
            right: right.isEmpty ? null : rightStrip,
            stripHeight: height,
          ),
        );
      },
    );
  }
}

_Segment _textSegment(String text, Color background, Color foreground) => (
  decoration: BoxDecoration(color: background),
  child: Text(
    text,
    textAlign: TextAlign.center,
    style: TextStyle(color: foreground, fontSize: 12, height: 1),
  ),
  fill: false,
);

_Segment _iconSegment(
  IconData icon,
  Color background,
  Color foreground,
  double height,
) => (
  decoration: BoxDecoration(color: background),
  child: Icon(icon, color: foreground, size: height * .8),
  fill: false,
);

_Segment _plainSegment(Color background, double height) => (
  decoration: BoxDecoration(color: background),
  child: SizedBox(width: height * .3),
  fill: false,
);

class _BadgeStrip extends StatelessWidget {
  const _BadgeStrip({
    required this.segments,
    required this.side,
    required this.height,
  });

  final List<_Segment> segments;
  final BadgeSide side;
  final double height;

  /// Mirror diagonals toward the right-hand corner.
  bool get _mirrored => side == BadgeSide.right;

  @override
  Widget build(BuildContext context) {
    if (segments.isEmpty) return const SizedBox.shrink();

    return ClipRRect(
      borderRadius: BorderRadius.circular(_kBadgeRadius),
      child: _OverlappingRow(
        overlap: _kBadgeSlant,
        height: height,
        side: side,
        children: [
          for (var i = 0; i < segments.length; i++)
            i == 0
                ? _cell(
                    segments[i],
                    isFirst: true,
                    isLast: segments.length == 1,
                  )
                : ClipPath(
                    clipper: _SlantClipper(
                      slant: _kBadgeSlant,
                      mirrored: _mirrored,
                    ),
                    child: _cell(
                      segments[i],
                      isFirst: false,
                      isLast: i == segments.length - 1,
                    ),
                  ),
        ],
      ),
    );
  }

  /// Reserve leading slant for this cut and trailing slant for the next overlap.
  Widget _cell(
    _Segment segment, {
    required bool isFirst,
    required bool isLast,
  }) {
    final content = segment.fill ? 0.0 : 4.0;
    return DecoratedBox(
      decoration: segment.decoration,
      child: Padding(
        padding: EdgeInsets.only(
          left:
              (isFirst || segment.fill ? 0.0 : _kBadgeSlant) +
              (segment.fill ? 0.0 : content + (isFirst ? 2 : 0)),
          right:
              (isLast || segment.fill ? 0.0 : _kBadgeSlant) +
              (segment.fill ? 0.0 : content + (isLast ? 2 : 0)),
        ),
        child: Center(widthFactor: 1, child: segment.child),
      ),
    );
  }
}

/// Unmirrored cuts top-left (/); mirrored cuts bottom-left (\).
class _SlantClipper extends CustomClipper<Path> {
  const _SlantClipper({required this.slant, required this.mirrored});
  final double slant;
  final bool mirrored;

  @override
  Path getClip(Size size) {
    final path = Path();
    if (mirrored) {
      path
        ..moveTo(0, 0)
        ..lineTo(size.width, 0)
        ..lineTo(size.width, size.height)
        ..lineTo(slant, size.height);
    } else {
      path
        ..moveTo(slant, 0)
        ..lineTo(size.width, 0)
        ..lineTo(size.width, size.height)
        ..lineTo(0, size.height);
    }
    return path..close();
  }

  @override
  bool shouldReclip(_SlantClipper old) =>
      old.slant != slant || old.mirrored != mirrored;
}

/// Row rejects negative spacing; overlap children at a tight height in paint order.
class _OverlappingRow extends MultiChildRenderObjectWidget {
  const _OverlappingRow({
    required this.overlap,
    required this.height,
    required this.side,
    required super.children,
  });

  final double overlap;
  final double height;
  final BadgeSide side;

  @override
  _RenderOverlappingRow createRenderObject(BuildContext context) =>
      _RenderOverlappingRow(overlap: overlap, stripHeight: height, side: side);

  @override
  void updateRenderObject(
    BuildContext context,
    _RenderOverlappingRow renderObject,
  ) {
    renderObject
      ..overlap = overlap
      ..stripHeight = height
      ..side = side;
  }
}

class _OverlapParentData extends ContainerBoxParentData<RenderBox> {}

/// Right strips drop their first badge and left strips their last when too wide; the corner badge stays.
class _RenderOverlappingRow extends RenderBox
    with
        ContainerRenderObjectMixin<RenderBox, _OverlapParentData>,
        RenderBoxContainerDefaultsMixin<RenderBox, _OverlapParentData> {
  _RenderOverlappingRow({
    required double overlap,
    required double stripHeight,
    required BadgeSide side,
  }) : _overlap = overlap,
       _stripHeight = stripHeight,
       _side = side;

  double _overlap;
  double get overlap => _overlap;
  set overlap(double value) {
    if (_overlap == value) return;
    _overlap = value;
    markNeedsLayout();
  }

  double _stripHeight;
  double get stripHeight => _stripHeight;
  set stripHeight(double value) {
    if (_stripHeight == value) return;
    _stripHeight = value;
    markNeedsLayout();
  }

  BadgeSide _side;
  BadgeSide get side => _side;
  set side(BadgeSide value) {
    if (_side == value) return;
    _side = value;
    markNeedsLayout();
  }

  @override
  void setupParentData(RenderBox child) {
    if (child.parentData is! _OverlapParentData) {
      child.parentData = _OverlapParentData();
    }
  }

  double _spanOf(List<double> widths, int first, int end) {
    if (end <= first) return 0;
    var sum = 0.0;
    for (var i = first; i < end; i++) {
      sum += widths[i];
    }
    return sum - (end - first - 1) * overlap;
  }

  ({int first, int end, double width}) _fit(List<double> widths, double maxWidth) {
    final fromStart = side == BadgeSide.right;
    var first = 0;
    var end = widths.length;
    bool trimmed() => first > 0 || end < widths.length;
    while (end - first > 1 &&
        _spanOf(widths, first, end) - (trimmed() ? overlap : 0) > maxWidth) {
      if (fromStart) {
        first++;
      } else {
        end--;
      }
    }
    var width = _spanOf(widths, first, end);
    if (trimmed()) width -= overlap;
    return (first: first, end: end, width: width);
  }

  List<double> _intrinsicWidths() {
    final widths = <double>[];
    var child = firstChild;
    while (child != null) {
      widths.add(child.getMaxIntrinsicWidth(stripHeight));
      child = childAfter(child);
    }
    return widths;
  }

  @override
  void performLayout() {
    final childConstraints = BoxConstraints.tightFor(height: stripHeight);
    final widths = <double>[];
    var child = firstChild;
    while (child != null) {
      child.layout(childConstraints, parentUsesSize: true);
      widths.add(child.size.width);
      child = childAfter(child);
    }
    final fit = _fit(widths, constraints.maxWidth);
    size = constraints.constrain(Size(fit.width, stripHeight));
    var x = side == BadgeSide.right
        ? size.width - _spanOf(widths, 0, widths.length)
        : 0.0;
    child = firstChild;
    var index = 0;
    while (child != null) {
      (child.parentData! as _OverlapParentData).offset = Offset(x, 0);
      x += widths[index++] - overlap;
      child = childAfter(child);
    }
  }

  @override
  Size computeDryLayout(BoxConstraints constraints) {
    final childConstraints = BoxConstraints.tightFor(height: stripHeight);
    final widths = <double>[];
    var child = firstChild;
    while (child != null) {
      widths.add(child.getDryLayout(childConstraints).width);
      child = childAfter(child);
    }
    final fit = _fit(widths, constraints.maxWidth);
    return constraints.constrain(Size(fit.width, stripHeight));
  }

  @override
  double computeMinIntrinsicWidth(double height) {
    if (childCount == 0) return 0;
    final corner = side == BadgeSide.right ? lastChild! : firstChild!;
    return corner.getMaxIntrinsicWidth(stripHeight) -
        (childCount > 1 ? overlap : 0);
  }

  @override
  double computeMaxIntrinsicWidth(double height) {
    final widths = _intrinsicWidths();
    return _spanOf(widths, 0, widths.length);
  }

  @override
  double computeMinIntrinsicHeight(double width) => stripHeight;

  @override
  double computeMaxIntrinsicHeight(double width) => stripHeight;

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) =>
      defaultHitTestChildren(result, position: position);

  @override
  void paint(PaintingContext context, Offset offset) =>
      defaultPaint(context, offset);
}

enum _BadgeSlot { left, right }

const double _kSlotGap = 4;

BoxConstraints _stripConstraints(double maxWidth, double height) =>
    BoxConstraints(maxWidth: maxWidth, minHeight: height, maxHeight: height);

/// Lays out the left corner strip first; the right strip takes what remains or is hidden.
class _BadgeSlots
    extends SlottedMultiChildRenderObjectWidget<_BadgeSlot, RenderBox> {
  const _BadgeSlots({
    this.left,
    this.right,
    required this.stripHeight,
  });

  final Widget? left;
  final Widget? right;
  final double stripHeight;

  @override
  Iterable<_BadgeSlot> get slots => _BadgeSlot.values;

  @override
  Widget? childForSlot(_BadgeSlot slot) =>
      slot == _BadgeSlot.left ? left : right;

  @override
  _RenderBadgeSlots createRenderObject(BuildContext context) =>
      _RenderBadgeSlots(stripHeight: stripHeight);

  @override
  void updateRenderObject(
    BuildContext context,
    covariant _RenderBadgeSlots renderObject,
  ) {
    renderObject.stripHeight = stripHeight;
  }
}

class _RenderBadgeSlots extends RenderBox
    with SlottedContainerRenderObjectMixin<_BadgeSlot, RenderBox> {
  _RenderBadgeSlots({required double stripHeight})
    : _stripHeight = stripHeight;

  double _stripHeight;
  double get stripHeight => _stripHeight;
  set stripHeight(double value) {
    if (_stripHeight == value) return;
    _stripHeight = value;
    markNeedsLayout();
  }

  bool _rightShown = false;

  RenderBox? get _left => childForSlot(_BadgeSlot.left);
  RenderBox? get _right => childForSlot(_BadgeSlot.right);

  @override
  void setupParentData(RenderBox child) {
    if (child.parentData is! BoxParentData) {
      child.parentData = BoxParentData();
    }
  }

  ({double width, double leftWidth, double rightWidth, bool rightShown})
  _arrange(
    BoxConstraints constraints,
    Size Function(RenderBox child, BoxConstraints childConstraints) measure,
  ) {
    final h = stripHeight;
    final left = _left;
    final right = _right;
    final leftFull = left?.getMaxIntrinsicWidth(h) ?? 0.0;
    final rightFull = right?.getMaxIntrinsicWidth(h) ?? 0.0;
    final width = constraints.hasBoundedWidth
        ? constraints.maxWidth
        : leftFull +
              rightFull +
              (left != null && right != null ? _kSlotGap : 0.0);
    if (left == null || right == null) {
      final only = left ?? right;
      final onlyWidth = only == null
          ? 0.0
          : measure(only, _stripConstraints(width, h)).width;
      return (
        width: width,
        leftWidth: left == null ? 0.0 : onlyWidth,
        rightWidth: right == null ? 0.0 : onlyWidth,
        rightShown: right != null,
      );
    }
    final leftMin = left.getMinIntrinsicWidth(h);
    final rightMin = right.getMinIntrinsicWidth(h);
    if (leftMin + _kSlotGap + rightMin > width) {
      return (
        width: width,
        leftWidth: measure(left, _stripConstraints(width, h)).width,
        rightWidth: 0.0,
        rightShown: false,
      );
    }
    final leftMax = max(
      width / 2,
      width - _kSlotGap - rightFull,
    ).clamp(leftMin, width - _kSlotGap - rightMin);
    final leftWidth = measure(left, _stripConstraints(leftMax, h)).width;
    final rightWidth = measure(
      right,
      _stripConstraints(width - _kSlotGap - leftWidth, h),
    ).width;
    return (
      width: width,
      leftWidth: leftWidth,
      rightWidth: rightWidth,
      rightShown: true,
    );
  }

  @override
  void performLayout() {
    final arranged = _arrange(constraints, (child, childConstraints) {
      child.layout(childConstraints, parentUsesSize: true);
      return child.size;
    });
    final left = _left;
    final right = _right;
    _rightShown = arranged.rightShown;
    if (right != null && !_rightShown) {
      right.layout(_stripConstraints(0, stripHeight), parentUsesSize: true);
    }
    size = constraints.constrain(Size(arranged.width, stripHeight));
    if (left != null) {
      (left.parentData! as BoxParentData).offset = Offset.zero;
    }
    if (right != null) {
      (right.parentData! as BoxParentData).offset = Offset(
        size.width - arranged.rightWidth,
        0,
      );
    }
  }

  @override
  Size computeDryLayout(BoxConstraints constraints) {
    final arranged = _arrange(constraints, (child, childConstraints) {
      return child.getDryLayout(childConstraints);
    });
    return constraints.constrain(Size(arranged.width, stripHeight));
  }

  @override
  double computeMinIntrinsicWidth(double height) =>
      _left?.getMinIntrinsicWidth(stripHeight) ??
      _right?.getMinIntrinsicWidth(stripHeight) ??
      0;

  @override
  double computeMaxIntrinsicWidth(double height) {
    final left = _left;
    final right = _right;
    return (left?.getMaxIntrinsicWidth(stripHeight) ?? 0) +
        (right?.getMaxIntrinsicWidth(stripHeight) ?? 0) +
        (left != null && right != null ? _kSlotGap : 0);
  }

  @override
  double computeMinIntrinsicHeight(double width) => stripHeight;

  @override
  double computeMaxIntrinsicHeight(double width) => stripHeight;

  Iterable<RenderBox> get _shownChildren => [
    ?_left,
    if (_rightShown) ?_right,
  ];

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) {
    for (final child in _shownChildren) {
      final offset = (child.parentData! as BoxParentData).offset;
      if (result.addWithPaintOffset(
        offset: offset,
        position: position,
        hitTest: (result, transformed) =>
            child.hitTest(result, position: transformed),
      )) {
        return true;
      }
    }
    return false;
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    for (final child in _shownChildren) {
      context.paintChild(
        child,
        offset + (child.parentData! as BoxParentData).offset,
      );
    }
  }
}

/// Bound placeholder/error glyphs to the strip size so loading cannot change badge width.
class _SourceIcon extends StatelessWidget {
  const _SourceIcon({required this.iconUrl, required this.size});
  final String iconUrl;
  final double size;

  @override
  Widget build(BuildContext context) {
    final scheme = context.theme.colorScheme;
    return SizedBox.square(
      dimension: size,
      child: IconTheme.merge(
        data: IconThemeData(size: size, color: scheme.onSurfaceVariant),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(size * .2),
          child: ServerImage(
            imageUrl: iconUrl,
            size: Size.square(size),
            // Contain non-square extension icons so the full glyph remains visible.
            fit: BoxFit.contain,
            progressIndicatorBuilder: (_, _, _) =>
                Center(child: Icon(FluentIcons.puzzle_piece_24_regular, size: size)),
          ),
        ),
      ),
    );
  }
}

class MangaBadge extends StatelessWidget {
  const MangaBadge({
    super.key,
    this.text,
    this.icon,
    required this.color,
    required this.textColor,
    this.side = BadgeSide.left,
  }) : assert(text != null || icon != null);

  final String? text;
  final IconData? icon;
  final Color color;
  final Color textColor;

  final BadgeSide side;

  @override
  Widget build(BuildContext context) {
    final height = _stripHeight(context);
    return _BadgeStrip(
      height: height,
      side: side,
      segments: [
        text.isNotBlank
            ? _textSegment(text!, color, textColor)
            : _iconSegment(icon!, color, textColor, height),
      ],
    );
  }
}
