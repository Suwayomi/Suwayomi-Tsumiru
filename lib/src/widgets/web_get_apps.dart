// Copyright (c) 2026 Contributors to the Suwayomi project
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform;
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../constants/brand_icons.dart';
import '../constants/urls.dart';
import '../features/library/presentation/library/widgets/desktop_library_panels.dart';
import '../features/library/presentation/library/widgets/desktop_library_toolbar.dart';
import '../utils/extensions/custom_extensions.dart';
import '../utils/launch_url_in_web.dart';
import '../utils/misc/toast/toast.dart';
import '../utils/motion/reduce_motion.dart';
import '../utils/theme/brand.dart';
import 'desktop/desktop_top_bar.dart';

enum WebGetAppsTopBarMode { full, iconOnly, hidden }

enum WebAppPlatform { linux, windows, macos, android, ios }

WebAppPlatform? webVisitorPlatformFor(TargetPlatform platform) =>
    switch (platform) {
      TargetPlatform.linux => WebAppPlatform.linux,
      TargetPlatform.windows => WebAppPlatform.windows,
      TargetPlatform.macOS => WebAppPlatform.macos,
      TargetPlatform.android => WebAppPlatform.android,
      TargetPlatform.iOS => WebAppPlatform.ios,
      TargetPlatform.fuchsia => null,
    };

const double _kTrailingSeparatorWidth = 1.0 + kDesktopTopBarGap;
const double _kTrailingEndPadding = kDesktopToolbarSlotHPadding;
const double _kFullPillComfortMargin = 80.0;
const double _kPopoverWidth = 316.0;

double measureWebGetAppsFullTrailingWidth(BuildContext context) {
  final labelWidth = measureToolbarLabelWidth(context, context.l10n.getApps);
  const pillChrome = 10.0 + 20.0 + 8.0 + 12.0 + kToolbarBoxBorderWidth;
  return _kTrailingSeparatorWidth +
      pillChrome +
      labelWidth +
      _kTrailingEndPadding;
}

double get webGetAppsCompactTrailingWidth =>
    _kTrailingSeparatorWidth +
    kDesktopToolbarIconButtonExtent +
    _kTrailingEndPadding;

WebGetAppsTopBarMode webGetAppsTopBarMode({
  required double availableWidth,
  required double slotMinWidth,
  double? slotPreferredWidth,
  required double fullTrailingWidth,
}) {
  final fullThreshold = slotPreferredWidth != null
      ? slotPreferredWidth + fullTrailingWidth
      : slotMinWidth + fullTrailingWidth + _kFullPillComfortMargin;
  if (availableWidth >= fullThreshold) {
    return WebGetAppsTopBarMode.full;
  }
  if (availableWidth - slotMinWidth >= webGetAppsCompactTrailingWidth) {
    return WebGetAppsTopBarMode.iconOnly;
  }
  return WebGetAppsTopBarMode.hidden;
}

({Color fill, Color border}) _tintedSurface(
  ColorScheme scheme,
  BrandColors brand,
) {
  if (brand.flat) {
    return (fill: scheme.primaryContainer, border: scheme.outline);
  }
  final isDark = scheme.brightness == Brightness.dark;
  return (
    fill: isDark
        ? (brand.navSelectedFill ?? scheme.primary).withValues(alpha: 0.25)
        : scheme.primaryContainer,
    border: scheme.primary.withValues(alpha: 0.30),
  );
}

class _PlatformEntry {
  const _PlatformEntry({
    required this.platform,
    required this.name,
    required this.icon,
    required this.meta,
    required this.primaryLabel,
    required this.url,
  });

  final WebAppPlatform platform;
  final String name;
  final IconData icon;
  final String meta;
  final String primaryLabel;
  final String url;
}

List<_PlatformEntry> _platformEntries(BuildContext context) {
  final l10n = context.l10n;
  return [
    _PlatformEntry(
      platform: WebAppPlatform.linux,
      name: 'Linux',
      icon: BrandIcons.linux,
      meta: l10n.getAppsLinuxMeta,
      primaryLabel: l10n.getAppsFlathubAction,
      url: AppUrls.flathub.url,
    ),
    _PlatformEntry(
      platform: WebAppPlatform.windows,
      name: 'Windows',
      icon: BrandIcons.windows,
      meta: l10n.getAppsWindowsMeta,
      primaryLabel: l10n.getAppsAction,
      url: AppUrls.downloadPage.url,
    ),
    _PlatformEntry(
      platform: WebAppPlatform.macos,
      name: 'macOS',
      icon: BrandIcons.apple,
      meta: l10n.getAppsMacOsMeta,
      primaryLabel: l10n.getAppsAction,
      url: AppUrls.downloadPage.url,
    ),
    _PlatformEntry(
      platform: WebAppPlatform.android,
      name: 'Android',
      icon: BrandIcons.android,
      meta: l10n.getAppsAndroidMeta,
      primaryLabel: l10n.getAppsAction,
      url: AppUrls.downloadPage.url,
    ),
    _PlatformEntry(
      platform: WebAppPlatform.ios,
      name: 'iOS',
      icon: BrandIcons.apple,
      meta: l10n.getAppsIosMeta,
      primaryLabel: l10n.getAppsInstallGuideAction,
      url: AppUrls.iosInstallGuide.url,
    ),
  ];
}

class WebGetAppsTopBarTrailing extends HookConsumerWidget {
  const WebGetAppsTopBarTrailing({super.key, required this.compact});

  final bool compact;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = Theme.of(context).colorScheme;
    final brand = BrandColors.of(context);
    final buttonKey = useMemoized(GlobalKey.new);
    final focusNode = useMemoized(FocusNode.new);
    final open = useState(false);
    useEffect(() => focusNode.dispose, [focusNode]);

    Future<void> toggle() async {
      open.value = true;
      await showAnchoredPanel(
        context: context,
        buttonKey: buttonKey,
        focusNode: focusNode,
        panelWidth: _kPopoverWidth,
        child: const WebGetAppsPanel(),
      );
      if (context.mounted) open.value = false;
    }

    final isOpen = open.value;
    final tint = _tintedSurface(scheme, brand);

    final icon = Icon(
      FluentIcons.phone_laptop_20_regular,
      size: 20,
      color: isOpen ? scheme.primary : scheme.onSurfaceVariant,
    );

    final Widget trigger = DesktopToolbarBox(
      key: buttonKey,
      width: compact ? kDesktopToolbarIconButtonExtent : null,
      borderColor: isOpen ? tint.border : null,
      child: ColoredBox(
        color: isOpen ? tint.fill : Colors.transparent,
        child: InkWell(
          focusNode: focusNode,
          onTap: toggle,
          child: compact
              ? Center(child: icon)
              : Padding(
                  padding: const EdgeInsetsDirectional.only(start: 10, end: 12),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    spacing: 8,
                    children: [
                      icon,
                      Text(
                        context.l10n.getApps,
                        maxLines: 1,
                        softWrap: false,
                        style: TextStyle(
                          fontWeight: FontWeight.w500,
                          color: isOpen ? scheme.primary : scheme.onSurface,
                        ),
                      ),
                    ],
                  ),
                ),
        ),
      ),
    );

    return Padding(
      padding: const EdgeInsetsDirectional.only(end: _kTrailingEndPadding),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 1,
            height: 20,
            color: scheme.outlineVariant,
          ),
          const SizedBox(width: kDesktopTopBarGap),
          if (compact)
            Tooltip(message: context.l10n.getApps, child: trigger)
          else
            trigger,
        ],
      ),
    );
  }
}

class WebGetAppsMorePill extends StatelessWidget {
  const WebGetAppsMorePill({super.key});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Center(
      child: Padding(
        padding: const EdgeInsets.only(top: 6, bottom: 2),
        child: Semantics(
          button: true,
          label: context.l10n.getTsumiruApps,
          child: InkWell(
            borderRadius: BorderRadius.circular(12),
            onTap: () => showWebGetAppsSheet(context),
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 48),
              child: Center(
                widthFactor: 1,
                child: DesktopToolbarBox(
                  child: Padding(
                    padding: const EdgeInsetsDirectional.only(
                      start: 12,
                      end: 14,
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      spacing: 8,
                      children: [
                        Icon(
                          FluentIcons.phone_laptop_20_regular,
                          size: 20,
                          color: scheme.primary,
                        ),
                        Text(
                          context.l10n.getTsumiruApps,
                          maxLines: 1,
                          softWrap: false,
                          style: Theme.of(context).textTheme.labelLarge
                              ?.copyWith(color: scheme.onSurface),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

Future<void> showWebGetAppsSheet(BuildContext context) {
  final scheme = Theme.of(context).colorScheme;
  final flat = BrandColors.of(context).flat;
  if (context.windowSizeClass >= WindowSizeClass.medium) {
    return showDialog<void>(
      context: context,
      builder: (context) => Dialog(
        backgroundColor: scheme.surfaceContainer,
        surfaceTintColor: Colors.transparent,
        elevation: flat ? 0 : 3,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
          side: BorderSide(color: scheme.outlineVariant),
        ),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 340),
          child: const WebGetAppsPanel(),
        ),
      ),
      animationStyle: context.motionStyle,
    );
  }
  return showModalBottomSheet<void>(
    context: context,
    useRootNavigator: true,
    useSafeArea: true,
    isScrollControlled: true,
    showDragHandle: true,
    backgroundColor: scheme.surfaceContainer,
    shape: RoundedRectangleBorder(
      borderRadius: const BorderRadius.vertical(top: Radius.circular(16)),
      side: BorderSide(color: scheme.outlineVariant),
    ),
    builder: (context) => const SafeArea(
      top: false,
      child: Padding(
        padding: EdgeInsets.only(bottom: 8),
        child: WebGetAppsPanel(),
      ),
    ),
    sheetAnimationStyle: context.motionStyle,
  );
}

class WebGetAppsPanel extends ConsumerWidget {
  const WebGetAppsPanel({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final textTheme = theme.textTheme;
    final brand = BrandColors.of(context);
    final toast = ref.watch(toastProvider);
    final detected = webVisitorPlatformFor(defaultTargetPlatform);
    final all = _platformEntries(context);
    final current = detected == null
        ? null
        : all.where((e) => e.platform == detected).firstOrNull;
    final others = current == null
        ? all
        : all.where((e) => e.platform != current.platform).toList();

    Future<void> openUrl(String url) async {
      await launchUrlInWeb(context, url, toast);
      if (context.mounted && Navigator.of(context).canPop()) {
        Navigator.of(context).pop();
      }
    }

    final isDark = scheme.brightness == Brightness.dark;
    final tint = _tintedSurface(scheme, brand);
    final ctaBg = isDark
        ? (brand.navSelectedFill ?? scheme.primary)
        : scheme.primary;
    final ctaFg = isDark
        ? (brand.navSelectedFill != null ? scheme.onSurface : scheme.onPrimary)
        : scheme.onPrimary;

    return SingleChildScrollView(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(4, 2, 4, 10),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    context.l10n.getTsumiruApps,
                    style: textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.w600,
                      color: scheme.onSurface,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    context.l10n.getAppsSubtitle,
                    style: textTheme.bodySmall?.copyWith(
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
            if (current != null) ...[
              Container(
                decoration: BoxDecoration(
                  color: tint.fill,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: tint.border),
                ),
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 10,
                ),
                child: Row(
                  spacing: 10,
                  children: [
                    SizedBox(
                      width: 24,
                      child: Center(
                        child: Icon(
                          current.icon,
                          size: 19,
                          color: scheme.primary,
                        ),
                      ),
                    ),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            current.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: textTheme.labelLarge?.copyWith(
                              fontWeight: FontWeight.w600,
                              color: scheme.onSurface,
                            ),
                          ),
                          Text(
                            current.meta,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: textTheme.bodySmall?.copyWith(
                              color: scheme.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ),
                    ),
                    Material(
                      color: ctaBg,
                      borderRadius: BorderRadius.circular(8),
                      child: InkWell(
                        borderRadius: BorderRadius.circular(8),
                        onTap: () => openUrl(current.url),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 6,
                          ),
                          child: Text(
                            current.primaryLabel,
                            style: textTheme.labelMedium?.copyWith(
                              fontWeight: FontWeight.w600,
                              color: ctaFg,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 10),
                child: Divider(
                  height: 1,
                  thickness: 1,
                  color: scheme.outlineVariant,
                ),
              ),
            ],
            for (final entry in others)
              InkWell(
                borderRadius: BorderRadius.circular(8),
                onTap: () => openUrl(entry.url),
                child: SizedBox(
                  height: 36,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                    child: Row(
                      spacing: 10,
                      children: [
                        SizedBox(
                          width: 20,
                          child: Center(
                            child: Icon(
                              entry.icon,
                              size: 16,
                              color: scheme.onSurfaceVariant,
                            ),
                          ),
                        ),
                        Expanded(
                          child: Text(
                            entry.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: textTheme.bodyMedium?.copyWith(
                              fontWeight: FontWeight.w500,
                              color: scheme.onSurface,
                            ),
                          ),
                        ),
                        ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 145),
                          child: Text(
                            entry.meta,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            textAlign: TextAlign.end,
                            style: textTheme.bodySmall?.copyWith(
                              color: scheme.onSurfaceVariant,
                            ),
                          ),
                        ),
                        Icon(
                          FluentIcons.open_24_regular,
                          size: 14,
                          color: scheme.onSurfaceVariant,
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Divider(
                height: 1,
                thickness: 1,
                color: scheme.outlineVariant,
              ),
            ),
            InkWell(
              borderRadius: BorderRadius.circular(8),
              onTap: () => openUrl(AppUrls.downloadPage.url),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(8, 10, 8, 4),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        context.l10n.getAppsAllDownloads,
                        style: textTheme.labelMedium?.copyWith(
                          color: scheme.primary,
                        ),
                      ),
                    ),
                    Icon(
                      FluentIcons.open_24_regular,
                      size: 14,
                      color: scheme.primary,
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
