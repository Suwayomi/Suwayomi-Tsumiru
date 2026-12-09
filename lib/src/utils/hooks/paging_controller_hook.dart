// Copyright (c) 2022 Contributors to the Suwayomi project
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:infinite_scroll_pagination/infinite_scroll_pagination.dart';

typedef ServerPage<ItemType> = ({List<ItemType> items, bool hasNextPage});

/// Uses server hasNextPage flags; epoch checks discard flags from requests predating a refresh.
class ServerPagingController<ItemType> extends PagingController<int, ItemType> {
  factory ServerPagingController({
    required int firstPageKey,
    required Future<ServerPage<ItemType>> Function(int pageKey) fetchPage,
    int maxEmptyPageSkips = 0,
  }) =>
      ServerPagingController._(
        _PageFlag(),
        firstPageKey: firstPageKey,
        fetchPage: fetchPage,
        maxEmptyPageSkips: maxEmptyPageSkips,
      );

  ServerPagingController._(
    this._flag, {
    required int firstPageKey,
    required Future<ServerPage<ItemType>> Function(int pageKey) fetchPage,
    required int maxEmptyPageSkips,
  }) : super(
          getNextPageKey: (state) {
            final lastKey = state.keys?.lastOrNull;
            if (lastKey == null) return firstPageKey;
            return _flag.hasNextPage ? _flag.nextKey : null;
          },
          fetchPage: (pageKey) async {
            final epoch = _flag.epoch;
            var key = pageKey;
            var page = await fetchPage(key);
            // Filtering can empty a whole server page; skip ahead so the list is not blank.
            for (
              var skips = 0;
              page.items.isEmpty && page.hasNextPage && skips < maxEmptyPageSkips;
              skips++
            ) {
              key += 1;
              page = await fetchPage(key);
            }
            if (epoch == _flag.epoch) {
              _flag
                ..hasNextPage = page.hasNextPage
                ..nextKey = key + 1;
            }
            return page.items;
          },
        );

  final _PageFlag _flag;

  @override
  void refresh() {
    _flag
      ..epoch += 1
      ..hasNextPage = true;
    super.refresh();
  }
}

class _PageFlag {
  int epoch = 0;
  bool hasNextPage = true;
  int nextKey = 0;
}

/// Disposed automatically; fetchPage is captured once, so read changing values through a ref.
ServerPagingController<ItemType> useServerPagingController<ItemType>({
  required int firstPageKey,
  required Future<ServerPage<ItemType>> Function(int pageKey) fetchPage,
  int maxEmptyPageSkips = 0,
}) {
  final controller = useMemoized(
    () => ServerPagingController<ItemType>(
      firstPageKey: firstPageKey,
      fetchPage: fetchPage,
      maxEmptyPageSkips: maxEmptyPageSkips,
    ),
  );
  useEffect(() => controller.dispose, [controller]);
  return controller;
}
