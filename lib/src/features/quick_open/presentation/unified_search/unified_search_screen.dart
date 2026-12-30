// Copyright (c) 2026 Contributors to the Suwayomi project
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:flutter/services.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../utils/extensions/custom_extensions.dart';
import '../../../../utils/platform/platform_runtime.dart';
import '../../../../utils/theme/brand.dart';
import '../../../../widgets/search_field.dart';
import 'unified_search_autocomplete.dart';
import 'unified_search_providers.dart';
import 'unified_search_results.dart';

class _MoveSearchHighlightIntent extends Intent {
  const _MoveSearchHighlightIntent(this.delta);

  /// +1 for Down, -1 for Up.
  final int delta;
}

class _MoveSearchHighlightAction extends Action<_MoveSearchHighlightIntent> {
  _MoveSearchHighlightAction({required this.onInvoke});

  final void Function(int delta) onInvoke;

  @override
  Object? invoke(_MoveSearchHighlightIntent intent) {
    onInvoke(intent.delta);
    return null;
  }
}

class UnifiedSearchScreen extends HookConsumerWidget {
  const UnifiedSearchScreen({super.key, required this.afterClick});

  final VoidCallback afterClick;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = context.l10n;

    final initialQuery = useMemoized(
      () => ref.read(unifiedSearchRequestProvider)?.query ?? '',
      const [],
    );
    final controller = useMemoized(
      () => DslSearchController(text: initialQuery),
      const [],
    );
    final focusNode = useFocusNode();
    final wrapperFocus = useFocusNode();
    useEffect(() {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!context.mounted) return;
        if (initialQuery.isEmpty || isDesktopTarget) {
          focusNode.requestFocus();
        } else {
          wrapperFocus.requestFocus();
        }
      });
      return null;
    }, const []);
    final selection = useMemoized(UnifiedSearchSelection.new);
    useEffect(() => selection.dispose, [selection]);
    useEffect(() {
      var lastText = controller.text;
      void sync() {
        if (controller.text == lastText) return;
        lastText = controller.text;
        selection.reset();
      }

      controller.addListener(sync);
      return () {
        controller.removeListener(sync);
        controller.dispose();
      };
    }, const []);
    useListenable(controller); // rebuild on text OR caret move

    final query = controller.text;
    final source = ref.watch(unifiedSearchRequestProvider)?.source;

    final caretRaw = controller.selection.baseOffset;
    final caret = caretRaw < 0 ? controller.text.length : caretRaw;
    final token = activeTokenAt(controller.text, caret);

    void close() => afterClick();

    void setQuery(String text) {
      controller.value = TextEditingValue(
        text: text,
        selection: TextSelection.collapsed(offset: text.length),
      );
      focusNode.requestFocus();
    }

    void applyAndStay(SearchSuggestion s) {
      final edit = applySuggestion(controller.text, token, s);
      setQuery(edit.text);
      controller.selection = TextSelection.collapsed(offset: edit.caret);
    }

    return SafeArea(
      child: Padding(
        padding: EdgeInsets.fromLTRB(
          16,
          16,
          16,
          16 + MediaQuery.viewInsetsOf(context).bottom,
        ),
        child: Align(
          alignment: Alignment.topCenter,
          // Absorb blank-card taps so they do not dismiss the outer overlay.
          child: GestureDetector(
            onTap: () {},
            behavior: HitTestBehavior.opaque,
            child: ConstrainedBox(
              constraints: BoxConstraints(
                maxWidth: 640,
                maxHeight: MediaQuery.sizeOf(context).height * 0.75,
              ),
              child: Material(
                color: context.colorScheme.surfaceContainer,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(16),
                  side: BorderSide(
                    color: BrandColors.of(context).flat
                        ? context.colorScheme.outline
                        : context.colorScheme.outlineVariant,
                  ),
                ),
                clipBehavior: Clip.antiAlias,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Padding(
                      padding: const EdgeInsets.all(12),
                      child: Shortcuts(
                        shortcuts: const {
                          SingleActivator(LogicalKeyboardKey.arrowDown):
                              _MoveSearchHighlightIntent(1),
                          SingleActivator(LogicalKeyboardKey.arrowUp):
                              _MoveSearchHighlightIntent(-1),
                        },
                        child: Actions(
                          actions: {
                            _MoveSearchHighlightIntent:
                                _MoveSearchHighlightAction(
                                  onInvoke: (delta) {
                                    if (!focusNode.hasFocus) focusNode.requestFocus();
                                    if (delta > 0) {
                                      selection.moveDown();
                                    } else {
                                      selection.moveUp();
                                    }
                                  },
                                ),
                          },
                          child: Focus(
                            // Touch keeps the keyboard down by focusing this wrapper, not the field.
                            focusNode: wrapperFocus,
                            child: TextField(
                              controller: controller,
                              focusNode: focusNode,
                              decoration: InputDecoration(
                                hintText: l.unifiedSearchHint,
                                prefixIcon: const Icon(FluentIcons.search_24_regular),
                                border: InputBorder.none,
                              ),
                              onSubmitted: (_) {
                                if (selection.activateSelected()) return;
                                submitUnifiedQuery(
                                  context,
                                  ref,
                                  query,
                                  includeLibrary: true,
                                  close: close,
                                  source: source,
                                );
                              },
                            ),
                          ),
                        ),
                      ),
                    ),
                    Flexible(
                      child: UnifiedSearchResults(
                        query: query,
                        close: close,
                        caret: caret,
                        onSetQuery: setQuery,
                        onApplySuggestion: applyAndStay,
                        selection: selection,
                        openedQuery: initialQuery,
                        source: source,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
