// Copyright (c) 2026 Contributors to the Suwayomi project
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../utils/extensions/custom_extensions.dart';
import '../../utils/motion/reduce_motion.dart';

const double kEinkPageFooterHeight = 49.0;

const FloatingActionButtonLocation kEinkAboveFooterFabLocation =
    _EinkAboveFooterFabLocation();

class _EinkAboveFooterFabLocation extends FloatingActionButtonLocation {
  const _EinkAboveFooterFabLocation();

  @override
  Offset getOffset(ScaffoldPrelayoutGeometry scaffoldGeometry) {
    final base = FloatingActionButtonLocation.endFloat.getOffset(
      scaffoldGeometry,
    );
    return Offset(base.dx, base.dy - kEinkPageFooterHeight);
  }
}

class EinkPageFooter extends StatelessWidget {
  const EinkPageFooter({
    super.key,
    required this.currentPage,
    required this.totalPages,
    required this.canGoPrevious,
    required this.canGoNext,
    required this.canGoLast,
    required this.onFirst,
    required this.onPrevious,
    required this.onNext,
    required this.onLast,
    required this.onGoToPage,
    this.applyBottomSafeArea = true,
  });

  final int currentPage;
  final int? totalPages;
  final bool canGoPrevious;
  final bool canGoNext;
  final bool canGoLast;
  final VoidCallback onFirst;
  final VoidCallback onPrevious;
  final VoidCallback onNext;
  final VoidCallback onLast;
  final ValueChanged<int> onGoToPage;
  final bool applyBottomSafeArea;

  Future<void> _showGoToPageDialog(BuildContext context, int total) async {
    final parsed = await showDialog<int>(
      context: context,
      animationStyle: context.motionStyle,
      builder: (_) => _GoToPageDialog(currentPage: currentPage, total: total),
    );
    if (!context.mounted) return;
    if (parsed != null) onGoToPage(parsed);
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final label = totalPages != null
        ? context.l10n.pageOfTotal(currentPage, totalPages!)
        : context.l10n.pageNumber(currentPage);
    final canJump = totalPages != null && totalPages! > 1;
    final buttonStyle = IconButton.styleFrom(
      foregroundColor: cs.onSurface,
      disabledForegroundColor: cs.onSurfaceVariant,
      minimumSize: const Size(48, 48),
      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
    );

    return Material(
      color: cs.surface,
      child: DecoratedBox(
        decoration: BoxDecoration(
          border: Border(top: BorderSide(color: cs.outline)),
        ),
        child: SafeArea(
          top: false,
          bottom: applyBottomSafeArea,
          child: SizedBox(
            height: kEinkPageFooterHeight - 1,
            child: Row(
              children: [
                IconButton(
                  style: buttonStyle,
                  icon: const Icon(FluentIcons.chevron_double_left_20_regular),
                  onPressed: canGoPrevious ? onFirst : null,
                ),
                IconButton(
                  style: buttonStyle,
                  icon: const Icon(FluentIcons.chevron_left_20_regular),
                  onPressed: canGoPrevious ? onPrevious : null,
                ),
                Expanded(
                  child: Center(
                    child: InkWell(
                      onTap: canJump
                          ? () => _showGoToPageDialog(context, totalPages!)
                          : null,
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 4,
                        ),
                        child: Text(
                          label,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: Theme.of(context).textTheme.bodyMedium
                              ?.copyWith(color: cs.onSurface),
                        ),
                      ),
                    ),
                  ),
                ),
                IconButton(
                  style: buttonStyle,
                  icon: const Icon(FluentIcons.chevron_right_20_regular),
                  onPressed: canGoNext ? onNext : null,
                ),
                IconButton(
                  style: buttonStyle,
                  icon: const Icon(FluentIcons.chevron_double_right_20_regular),
                  onPressed: canGoLast ? onLast : null,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _GoToPageDialog extends StatefulWidget {
  const _GoToPageDialog({required this.currentPage, required this.total});

  final int currentPage;
  final int total;

  @override
  State<_GoToPageDialog> createState() => _GoToPageDialogState();
}

class _GoToPageDialogState extends State<_GoToPageDialog> {
  late final TextEditingController _controller = TextEditingController(
    text: '${widget.currentPage}',
  );

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _submit() {
    final value = int.tryParse(_controller.text.trim());
    if (value == null) return;
    Navigator.of(context).pop(value.clamp(1, widget.total));
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(context.l10n.goToPage),
    content: TextField(
      controller: _controller,
      autofocus: true,
      keyboardType: TextInputType.number,
      inputFormatters: [FilteringTextInputFormatter.digitsOnly],
      decoration: InputDecoration(hintText: '1–${widget.total}'),
      onSubmitted: (_) => _submit(),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.of(context).pop(),
        child: Text(context.l10n.cancel),
      ),
      TextButton(onPressed: _submit, child: Text(context.l10n.go)),
    ],
  );
}
