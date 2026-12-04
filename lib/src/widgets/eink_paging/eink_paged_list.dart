// Copyright (c) 2026 Contributors to the Suwayomi project
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:infinite_scroll_pagination/infinite_scroll_pagination.dart';
import 'package:material_ui/material_ui.dart';

import '../../utils/extensions/custom_extensions.dart';
import '../custom_circular_progress_indicator.dart';
import '../emoticons.dart';
import '../inline_retry_row.dart';
import 'eink_page_footer.dart';

export 'eink_page_footer.dart'
    show EinkPageFooter, kEinkAboveFooterFabLocation, kEinkPageFooterHeight;

typedef EinkPageBreaks = ({List<int> starts, bool lastPageFull});

SliverGridRegularTileLayout? einkGridLayout(
  SliverGridDelegate delegate,
  BoxConstraints constraints, {
  double horizontalPadding = 0.0,
  double verticalPadding = 0.0,
}) {
  final width = math.max(1.0, constraints.maxWidth - horizontalPadding);
  final height = math.max(1.0, constraints.maxHeight - verticalPadding);
  final layout = delegate.getLayout(
    SliverConstraints(
      axisDirection: AxisDirection.down,
      growthDirection: GrowthDirection.forward,
      userScrollDirection: ScrollDirection.idle,
      scrollOffset: 0,
      precedingScrollExtent: 0,
      overlap: 0,
      remainingPaintExtent: height,
      crossAxisExtent: width,
      crossAxisDirection: AxisDirection.right,
      viewportMainAxisExtent: height,
      remainingCacheExtent: height,
      cacheOrigin: 0,
    ),
  );
  return layout is SliverGridRegularTileLayout ? layout : null;
}

int einkGridCapacity(
  SliverGridDelegate delegate,
  BoxConstraints constraints, {
  double horizontalPadding = 0.0,
  double verticalPadding = 0.0,
}) {
  final layout = einkGridLayout(
    delegate,
    constraints,
    horizontalPadding: horizontalPadding,
    verticalPadding: verticalPadding,
  );
  if (layout == null) return 1;
  final height = math.max(1.0, constraints.maxHeight - verticalPadding);
  final tileHeight = layout.childMainAxisExtent;
  final stride = layout.mainAxisStride;
  if (tileHeight <= 0 || stride <= 0) return math.max(1, layout.crossAxisCount);
  final rows = height < tileHeight
      ? 1
      : 1 + ((height - tileHeight) / stride).floor();
  return math.max(1, layout.crossAxisCount * rows);
}

int einkListCapacity(
  double rowExtent,
  BoxConstraints constraints, {
  double verticalPadding = 0.0,
}) {
  final height = math.max(1.0, constraints.maxHeight - verticalPadding);
  if (rowExtent <= 0) return 1;
  return math.max(1, (height / rowExtent).floor());
}

EinkPageBreaks einkSectionedPageBreaks<T>({
  required List<T> items,
  required double maxHeight,
  required int crossAxisCount,
  required double rowHeight,
  double rowGap = 0.0,
  required Object? Function(T item) sectionKey,
  required double Function(int index, T item, bool startsRun) headerHeightOf,
  double Function(T item)? rowHeightOf,
}) {
  if (items.isEmpty) return (starts: const [0], lastPageFull: false);
  final cols = math.max(1, crossAxisCount);
  final height = math.max(1.0, maxHeight);
  final safeRowHeight = math.max(1.0, rowHeight);
  final safeGap = math.max(0.0, rowGap);
  final starts = <int>[];
  var i = 0;
  var lastUsed = 0.0;
  var lastTake = cols;
  while (i < items.length) {
    starts.add(i);
    var used = 0.0;
    Object? activeSection;
    var inRun = false;
    while (i < items.length) {
      final key = sectionKey(items[i]);
      final startsRun = !inRun || key != activeSection;
      final headerH = headerHeightOf(i, items[i], startsRun);
      final itemH = rowHeightOf == null
          ? safeRowHeight
          : math.max(1.0, rowHeightOf(items[i]));
      final needed =
          (startsRun ? headerH : (used > 0 ? safeGap : 0.0)) + itemH;
      if (used > 0 && used + needed > height) break;
      var take = 1;
      while (take < cols &&
          i + take < items.length &&
          sectionKey(items[i + take]) == key) {
        take++;
      }
      i += take;
      used += needed;
      lastTake = take;
      activeSection = key;
      inRun = true;
    }
    lastUsed = used;
  }
  return (
    starts: starts,
    lastPageFull: lastTake >= cols && lastUsed + safeGap + safeRowHeight > height,
  );
}

class EinkPagingShell<T> extends StatelessWidget {
  const EinkPagingShell({
    super.key,
    required this.controller,
    required this.extractItems,
    required this.emptyTitle,
    required this.onRefresh,
    required this.builder,
  });

  final PagingController<int, T> controller;
  final List<T> Function(PagingState<int, T> state) extractItems;
  final String emptyTitle;
  final VoidCallback onRefresh;
  final Widget Function(
    BuildContext context,
    PagingState<int, T> state,
    List<T> items,
    VoidCallback fetchNextPage,
  )
  builder;

  @override
  Widget build(BuildContext context) {
    return PagingListener(
      controller: controller,
      builder: (context, state, fetchNextPage) {
        final items = extractItems(state);
        if (state.pages == null || items.isEmpty) {
          if (state.error != null) {
            return Emoticons(
              title: state.error.toString(),
              button: TextButton(
                onPressed: onRefresh,
                child: Text(context.l10n.retry),
              ),
            );
          }
          if (state.pages != null && !state.hasNextPage && !state.isLoading) {
            return Emoticons(
              title: emptyTitle,
              button: TextButton(
                onPressed: onRefresh,
                child: Text(context.l10n.refresh),
              ),
            );
          }
          if (!state.isLoading && state.hasNextPage) {
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (context.mounted && controller.value == state) fetchNextPage();
            });
          }
          return const CenterTsumiruShimmerIndicator();
        }
        return builder(context, state, items, fetchNextPage);
      },
    );
  }
}

class EinkPagedList<T> extends StatefulWidget {
  const EinkPagedList({
    super.key,
    required this.items,
    this.capacityFor,
    this.pageBreaksFor,
    required this.pageBuilder,
    this.hasMore = false,
    this.isLoadingMore = false,
    this.loadMoreError,
    this.onLoadMore,
    this.resetKey,
    this.hideFooter = false,
    this.bottomBar,
    this.pinItemIndex,
    this.onPageChanged,
    this.topBanner,
  }) : assert((capacityFor != null) != (pageBreaksFor != null));

  final List<T> items;
  final int Function(BoxConstraints constraints)? capacityFor;
  final EinkPageBreaks Function(BoxConstraints constraints, List<T> items)?
  pageBreaksFor;
  final Widget Function(
    BuildContext context,
    List<T> pageItems,
    int startIndex,
  )
  pageBuilder;
  final bool hasMore;
  final bool isLoadingMore;
  final Object? loadMoreError;
  final VoidCallback? onLoadMore;
  final Object? resetKey;
  final bool hideFooter;
  final Widget? bottomBar;
  final int? pinItemIndex;
  final ValueChanged<int>? onPageChanged;
  final Widget? topBanner;

  @override
  State<EinkPagedList<T>> createState() => _EinkPagedListState<T>();
}

class _EinkPagedListState<T> extends State<EinkPagedList<T>> {
  late final FocusNode _focusNode = FocusNode(debugLabel: 'EinkPagedList');
  int _firstItemIndex = 0;
  int? _pendingPinIndex;
  int? _lastNotifiedStart;
  bool _wasTickerEnabled = false;
  double _dragDelta = 0;
  bool _loadRequestedForTail = false;
  EinkPageBreaks _latestBreaks = (starts: const [0], lastPageFull: false);

  @override
  void initState() {
    super.initState();
    _pendingPinIndex = widget.pinItemIndex;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final tickerEnabled = TickerMode.valuesOf(context).enabled;
    if (tickerEnabled && !_wasTickerEnabled) {
      _scheduleFocusRequest();
    } else if (!tickerEnabled && _wasTickerEnabled && _focusNode.hasFocus) {
      _focusNode.unfocus();
    }
    _wasTickerEnabled = tickerEnabled;
  }

  @override
  void didUpdateWidget(EinkPagedList<T> oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.resetKey != oldWidget.resetKey) {
      _firstItemIndex = 0;
      _pendingPinIndex = null;
      _lastNotifiedStart = null;
      _loadRequestedForTail = false;
    }
    if (widget.items.length != oldWidget.items.length ||
        widget.loadMoreError != oldWidget.loadMoreError ||
        widget.isLoadingMore != oldWidget.isLoadingMore) {
      _loadRequestedForTail = false;
    }
    if (widget.pinItemIndex != null &&
        widget.pinItemIndex != oldWidget.pinItemIndex) {
      _pendingPinIndex = widget.pinItemIndex;
    }
  }

  @override
  void dispose() {
    _focusNode.dispose();
    super.dispose();
  }

  static bool _isTextFieldFocus(FocusNode node) {
    final ctx = node.context;
    if (ctx == null) return false;
    return ctx.widget is EditableText ||
        ctx.findAncestorWidgetOfExactType<EditableText>() != null;
  }

  static bool _hasActiveTextFieldFocus() {
    final primary = FocusManager.instance.primaryFocus;
    return primary != null && _isTextFieldFocus(primary);
  }

  void _scheduleFocusRequest() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      scheduleMicrotask(() {
        if (!mounted || !_focusNode.canRequestFocus || _focusNode.hasFocus) {
          return;
        }
        if (!TickerMode.valuesOf(context).enabled) return;
        if (ModalRoute.of(context)?.isCurrent == false) return;
        final scaffold = Scaffold.maybeOf(context);
        if (scaffold != null &&
            (scaffold.isEndDrawerOpen || scaffold.isDrawerOpen)) {
          return;
        }
        final primary = FocusManager.instance.primaryFocus;
        if (primary != null && _isTextFieldFocus(primary)) return;
        if (primary != null && primary is! FocusScopeNode) return;
        final box = context.findRenderObject() as RenderBox?;
        if (box == null || !box.attached || !box.hasSize) return;
        final center = box.localToGlobal(box.size.center(Offset.zero));
        final screenWidth = MediaQuery.sizeOf(context).width;
        if (center.dx <= 0 || center.dx >= screenWidth) return;
        _focusNode.requestFocus();
      });
    });
  }

  void _focusAfterInteraction() {
    if (!mounted || !_focusNode.canRequestFocus || _focusNode.hasPrimaryFocus) {
      return;
    }
    if (_hasActiveTextFieldFocus()) return;
    _focusNode.requestFocus();
  }

  EinkPageBreaks _resolveBreaks(BoxConstraints bodyConstraints) {
    if (widget.pageBreaksFor != null) {
      return widget.pageBreaksFor!(bodyConstraints, widget.items);
    }
    final perPage = math.max(1, widget.capacityFor!(bodyConstraints));
    final count = widget.items.length;
    if (count == 0) return (starts: const [0], lastPageFull: true);
    return (
      starts: [for (var i = 0; i < count; i += perPage) i],
      lastPageFull: count % perPage == 0,
    );
  }

  static int _pageForIndex(List<int> starts, int itemIndex) {
    var lo = 0;
    var hi = starts.length - 1;
    while (lo < hi) {
      final mid = (lo + hi + 1) >> 1;
      if (starts[mid] <= itemIndex) {
        lo = mid;
      } else {
        hi = mid - 1;
      }
    }
    return lo;
  }

  ({
    EinkPageBreaks breaks,
    int loadedPages,
    int pageIndex,
    int startIndex,
    int endIndex,
    int? totalPages,
    bool hasExtraPage,
    bool canGoPrev,
    bool canGoNext,
    bool canGoLast,
    bool onStatusPage,
  })
  _computeMetrics(EinkPageBreaks breaks) {
    final count = widget.items.length;
    final loadedPages = count == 0 ? 0 : breaks.starts.length;
    final hasExtraPage =
        (widget.hasMore || widget.isLoadingMore || widget.loadMoreError != null) &&
        breaks.lastPageFull;
    final maxPageIndex = math.max(
      0,
      loadedPages + (hasExtraPage ? 1 : 0) - 1,
    );
    final rawPage = count == 0
        ? 0
        : _firstItemIndex >= count
        ? (hasExtraPage ? loadedPages : loadedPages - 1)
        : _pageForIndex(breaks.starts, _firstItemIndex);
    final pageIndex = rawPage.clamp(0, maxPageIndex);
    final startIndex = count == 0 || pageIndex >= loadedPages
        ? count
        : breaks.starts[pageIndex];
    final endIndex = pageIndex + 1 < loadedPages
        ? breaks.starts[pageIndex + 1]
        : count;
    final onStatusPage = startIndex >= count && hasExtraPage;
    final totalPages = widget.hasMore || widget.loadMoreError != null
        ? null
        : math.max(1, loadedPages);
    final canGoPrev = pageIndex > 0;
    final canGoNext = pageIndex < maxPageIndex;
    final canGoLast =
        totalPages != null && pageIndex < totalPages - 1 && canGoNext;
    return (
      breaks: breaks,
      loadedPages: loadedPages,
      pageIndex: pageIndex,
      startIndex: startIndex,
      endIndex: endIndex,
      totalPages: totalPages,
      hasExtraPage: hasExtraPage,
      canGoPrev: canGoPrev,
      canGoNext: canGoNext,
      canGoLast: canGoLast,
      onStatusPage: onStatusPage,
    );
  }

  void _goToPageIndex(int nextPageIndex, EinkPageBreaks breaks) {
    if (!mounted) return;
    final clamped = math.max(0, nextPageIndex);
    final target = clamped < breaks.starts.length && widget.items.isNotEmpty
        ? breaks.starts[clamped]
        : widget.items.length;
    if (target == _firstItemIndex) return;
    setState(() => _firstItemIndex = target);
  }

  void _next(
    int pageIndex,
    EinkPageBreaks breaks,
    bool canGoNext,
    int? totalPages,
  ) {
    if (canGoNext) {
      final nextIndex = pageIndex + 1;
      _goToPageIndex(nextIndex, breaks);
      final landsOnStatus =
          widget.items.isEmpty || nextIndex >= breaks.starts.length;
      if (landsOnStatus &&
          widget.hasMore &&
          !widget.isLoadingMore &&
          widget.loadMoreError == null &&
          !_loadRequestedForTail) {
        _loadRequestedForTail = true;
        widget.onLoadMore?.call();
      }
    } else if (totalPages != null && totalPages > 1) {
      _goToPageIndex(0, breaks);
    }
  }

  void _previous(int pageIndex, EinkPageBreaks breaks, int? totalPages) {
    if (pageIndex > 0) {
      _goToPageIndex(pageIndex - 1, breaks);
    } else if (totalPages != null && totalPages > 1) {
      _goToPageIndex(totalPages - 1, breaks);
    }
  }

  KeyEventResult _onKeyEvent(
    FocusNode node,
    KeyEvent event,
    int pageIndex,
    EinkPageBreaks breaks,
    bool canGoNext,
    int? totalPages,
  ) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }
    if (_hasActiveTextFieldFocus()) return KeyEventResult.ignored;
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.pageDown ||
        key == LogicalKeyboardKey.arrowDown) {
      if (canGoNext) _next(pageIndex, breaks, canGoNext, totalPages);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.pageUp || key == LogicalKeyboardKey.arrowUp) {
      if (pageIndex > 0) _previous(pageIndex, breaks, totalPages);
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  void _maybeTriggerTailLoad(
    int endIndex,
    bool lastPageFull,
    bool onStatusPage,
  ) {
    if (_loadRequestedForTail) return;
    if (!widget.hasMore ||
        widget.isLoadingMore ||
        widget.loadMoreError != null) {
      return;
    }
    if (onStatusPage || (endIndex >= widget.items.length && !lastPageFull)) {
      _loadRequestedForTail = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) widget.onLoadMore?.call();
      });
    }
  }

  void _maybeNotifyPageChanged(int startIndex) {
    final cb = widget.onPageChanged;
    if (cb == null || _lastNotifiedStart == startIndex) return;
    _lastNotifiedStart = startIndex;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) cb(startIndex);
    });
  }

  @override
  Widget build(BuildContext context) {
    final isRtl = Directionality.of(context) == TextDirection.rtl;
    final bottomSafeArea = widget.bottomBar == null
        ? MediaQuery.paddingOf(context).bottom
        : 0.0;
    final footerHeight = widget.hideFooter
        ? 0.0
        : kEinkPageFooterHeight + bottomSafeArea;

    return Column(
      children: [
        ?widget.topBanner,
        Expanded(
          child: LayoutBuilder(
            builder: (context, areaConstraints) {
              final bodyConstraints = BoxConstraints(
                maxWidth: areaConstraints.maxWidth,
                maxHeight: math.max(
                  1.0,
                  areaConstraints.maxHeight - footerHeight,
                ),
              );
              final breaks = _resolveBreaks(bodyConstraints);
              _latestBreaks = breaks;
              final pendingPin = _pendingPinIndex;
              if (pendingPin != null) {
                _pendingPinIndex = null;
                if (pendingPin >= 0 && pendingPin < widget.items.length) {
                  final currentPage = _pageForIndex(
                    breaks.starts,
                    math.min(_firstItemIndex, widget.items.length - 1),
                  );
                  final pinPage = _pageForIndex(breaks.starts, pendingPin);
                  if (pinPage != currentPage) {
                    _firstItemIndex = breaks.starts[pinPage];
                  }
                }
              }

              final m = _computeMetrics(breaks);
              if (!widget.isLoadingMore &&
                  !m.onStatusPage &&
                  _firstItemIndex >= widget.items.length) {
                _firstItemIndex = m.startIndex;
              }
              _maybeTriggerTailLoad(
                m.endIndex,
                breaks.lastPageFull,
                m.onStatusPage,
              );
              _maybeNotifyPageChanged(m.startIndex);

              final pageItems = m.startIndex < m.endIndex
                  ? widget.items.sublist(m.startIndex, m.endIndex)
                  : const <Never>[];

              final showInlineStatus =
                  m.onStatusPage ||
                  (!m.hasExtraPage && m.endIndex == widget.items.length);
              Widget? trailingStatus;
              if (widget.loadMoreError != null && showInlineStatus) {
                trailingStatus = InlineRetryRow(
                  message: widget.loadMoreError.toString(),
                  onRetry: () {
                    _loadRequestedForTail = false;
                    widget.onLoadMore?.call();
                  },
                );
              } else if (widget.isLoadingMore && showInlineStatus) {
                trailingStatus = const Padding(
                  padding: EdgeInsets.symmetric(vertical: 12),
                  child: Center(child: BusyCircularProgressIndicator()),
                );
              }

              final Widget body = m.onStatusPage
                  ? Center(
                      child:
                          trailingStatus ??
                          const CenterTsumiruShimmerIndicator(),
                    )
                  : widget.pageBuilder(context, pageItems, m.startIndex);

              return Focus(
                focusNode: _focusNode,
                onKeyEvent: (node, event) => _onKeyEvent(
                  node,
                  event,
                  m.pageIndex,
                  breaks,
                  m.canGoNext,
                  m.totalPages,
                ),
                child: Listener(
                  behavior: HitTestBehavior.translucent,
                  onPointerDown: (_) => _focusAfterInteraction(),
                  child: GestureDetector(
                    behavior: HitTestBehavior.translucent,
                    onHorizontalDragStart: (_) => _dragDelta = 0,
                    onHorizontalDragUpdate: (d) => _dragDelta += d.delta.dx,
                    onHorizontalDragCancel: () => _dragDelta = 0,
                    onHorizontalDragEnd: (details) {
                      final velocity = details.primaryVelocity ?? 0;
                      final delta = _dragDelta;
                      _dragDelta = 0;
                      const minVelocity = 250.0;
                      const minDistance = 48.0;
                      final swipedLeft =
                          velocity < -minVelocity || delta < -minDistance;
                      final swipedRight =
                          velocity > minVelocity || delta > minDistance;
                      if (!swipedLeft && !swipedRight) return;
                      final forward = isRtl ? swipedRight : swipedLeft;
                      if (forward) {
                        _next(m.pageIndex, breaks, m.canGoNext, m.totalPages);
                      } else {
                        _previous(m.pageIndex, breaks, m.totalPages);
                      }
                    },
                    child: Column(
                      children: [
                        Expanded(
                          child: MediaQuery.removePadding(
                            context: context,
                            removeBottom:
                                !widget.hideFooter || widget.bottomBar != null,
                            child: body,
                          ),
                        ),
                        if (!m.onStatusPage && trailingStatus != null)
                          trailingStatus,
                        if (!widget.hideFooter)
                          EinkPageFooter(
                            currentPage: m.pageIndex + 1,
                            totalPages: m.totalPages,
                            canGoPrevious: m.canGoPrev,
                            canGoNext: m.canGoNext,
                            canGoLast: m.canGoLast,
                            onFirst: () => _goToPageIndex(0, breaks),
                            onPrevious: () {
                              if (m.canGoPrev) {
                                _goToPageIndex(m.pageIndex - 1, breaks);
                              }
                            },
                            onNext: () {
                              if (m.canGoNext) {
                                _next(
                                  m.pageIndex,
                                  breaks,
                                  m.canGoNext,
                                  m.totalPages,
                                );
                              }
                            },
                            onLast: () {
                              if (m.totalPages != null) {
                                _goToPageIndex(m.totalPages! - 1, breaks);
                              }
                            },
                            onGoToPage: (p) =>
                                _goToPageIndex(p - 1, _latestBreaks),
                            applyBottomSafeArea: widget.bottomBar == null,
                          ),
                      ],
                    ),
                  ),
                ),
              );
            },
          ),
        ),
        ?widget.bottomBar,
      ],
    );
  }
}
