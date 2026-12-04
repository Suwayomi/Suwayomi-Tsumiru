// Copyright (c) 2026 Contributors to the Suwayomi project
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../../../utils/extensions/custom_extensions.dart';
import '../../../utils/theme/brand.dart';

/// Its InkWell consumes the tap so opening the reader does not also open details.
class ContinueReadingButton extends StatelessWidget {
  const ContinueReadingButton({
    super.key,
    required this.onPressed,
    this.size = 32,
    this.iconSize = 20,
  });

  final VoidCallback onPressed;
  final double size;
  final double iconSize;

  @override
  Widget build(BuildContext context) {
    final scheme = context.theme.colorScheme;
    final flat = BrandColors.of(context).flat;
    return Material(
      color: flat
          ? scheme.primaryContainer
          : scheme.primaryContainer.withValues(alpha: 0.9),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
      clipBehavior: Clip.antiAlias,
      elevation: flat ? 0 : 2,
      child: InkWell(
        onTap: onPressed,
        child: SizedBox.square(
          dimension: size,
          child: Icon(
            FluentIcons.play_24_regular,
            size: iconSize,
            color: scheme.onPrimaryContainer,
          ),
        ),
      ),
    );
  }
}
