// Copyright (c) 2023 Contributors to the Suwayomi project
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'dart:ui';

import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../utils/extensions/custom_extensions.dart';
import '../../../../utils/theme/brand.dart';
import '../../../settings/presentation/general/quick_search_toggle/quick_search_toggle_tile.dart';
import '../unified_search/phone_search_view.dart';
import '../unified_search/unified_search_providers.dart';
import '../unified_search/unified_search_screen.dart';

class SearchStackScreen extends ConsumerWidget {
  const SearchStackScreen({super.key, this.child});
  final Widget? child;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final isQuickSearchEnabled = ref.watch(quickSearchToggleProvider).ifNull();
    if (!isQuickSearchEnabled) return child!;
    final request = ref.watch(unifiedSearchRequestProvider);
    void hide() => closeUnifiedSearch(ref);
    final phone = context.windowSizeClass == WindowSizeClass.compact;
    return Stack(
      children: [
        ?child,
        // Mounted only while open so Back is taken before the shell and the reader.
        if (request != null)
          BackButtonListener(
            onBackButtonPressed: () async {
              hide();
              return true;
            },
            child: BlockSemantics(
              child: phone
                  ? PhoneSearchOverlay(
                      origin: PhoneSearchOrigin.plain,
                      onClose: hide,
                      openingQuery: request.query,
                      source: request.source,
                    )
                  : GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: hide,
                      child: BrandColors.of(context).flat
                          ? Container(
                              constraints: const BoxConstraints.expand(),
                              child: UnifiedSearchScreen(afterClick: hide),
                            )
                          : BackdropFilter(
                              filter: ImageFilter.blur(sigmaX: 5, sigmaY: 5),
                              child: Container(
                                constraints: const BoxConstraints.expand(),
                                decoration: BoxDecoration(
                                  color: context.theme.canvasColor.withValues(
                                    alpha: .1,
                                  ),
                                ),
                                child: UnifiedSearchScreen(afterClick: hide),
                              ),
                            ),
                    ),
            ),
          ),
      ],
    );
  }
}
