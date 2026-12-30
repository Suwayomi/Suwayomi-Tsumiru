// Copyright (c) 2023 Contributors to the Suwayomi project
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'dart:ui';

import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:go_router/go_router.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../utils/extensions/custom_extensions.dart';
import '../../../../utils/theme/brand.dart';
import '../unified_search/phone_search_view.dart';
import '../unified_search/unified_search_providers.dart';
import '../unified_search/unified_search_screen.dart';

class SearchStackScreen extends HookConsumerWidget {
  const SearchStackScreen({super.key, this.child});
  final Widget? child;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final request = ref.watch(unifiedSearchRequestProvider);
    useEffect(() {
      final router = GoRouter.of(context);
      void closeOnRouteChange() {
        if (ref.read(unifiedSearchRequestProvider) != null) {
          closeUnifiedSearch(ref);
        }
      }

      router.routerDelegate.addListener(closeOnRouteChange);
      return () => router.routerDelegate.removeListener(closeOnRouteChange);
    }, const []);
    void hide() => closeUnifiedSearch(ref);
    final phone = context.windowSizeClass == WindowSizeClass.compact;
    return Stack(
      children: [
        ?child,
        // Mounted only while open so Back closes the search before the shell handles it.
        if (request != null)
          BackButtonListener(
            onBackButtonPressed: () async {
              if (ModalRoute.of(context)?.isCurrent == false) return false;
              hide();
              return true;
            },
            child: BlockSemantics(
              child: phone && request.query.isNotEmpty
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
