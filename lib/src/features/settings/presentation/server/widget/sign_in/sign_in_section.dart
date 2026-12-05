import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../../../constants/enum.dart';
import '../../../../../../graphql/__generated__/schema.graphql.dart';
import '../../../../../../utils/extensions/custom_extensions.dart';
import '../../../../../../utils/misc/toast/toast.dart';
import '../../../../../../utils/motion/reduce_motion.dart';
import '../../../../../../utils/platform/web_auth_mode.dart';
import '../../../../../../widgets/custom_circular_progress_indicator.dart';
import '../../../../../../widgets/desktop/desktop_page_frame.dart';
import '../../../../../../widgets/input_popup/domain/settings_prop_type.dart';
import '../../../../../../widgets/input_popup/settings_prop_tile.dart';
import '../../../../../../widgets/popup_widgets/radio_list_popup.dart';
import '../../../../../account/data/account_providers.dart';
import '../../../../../account/domain/account_access.dart';
import '../../../../search/settings_search_registry.dart';
import '../../../../widgets/settings_group_card/settings_group_card.dart';
import 'data/sign_in_actions.dart';
import 'data/sign_in_executor.dart';
import 'data/sign_in_repository.dart';
import 'data/sign_in_transition.dart';

final signInAccountsCapabilityProvider =
    FutureProvider.autoDispose<AccountCapability>(
      (ref) => ref.watch(accountRepositoryProvider).capability(),
    );

String signInModeLabel(BuildContext context, AuthType mode) => switch (mode) {
  AuthType.none => context.l10n.serverAuthNone,
  AuthType.basic => context.l10n.serverAuthBasic,
  AuthType.simpleLogin => context.l10n.serverAuthSimple,
  AuthType.uiLogin => context.l10n.serverAuthUi,
};

// Kotlin serializes days as hours (for example, PT1440H for 60 days).
Duration signInDuration(String value) {
  final match = RegExp(
    r'^P(?:(\d+)D)?(?:T(?:(\d+)H)?(?:(\d+)M)?(?:(\d+(?:\.\d+)?)S)?)?$',
  ).firstMatch(value);
  if (match == null) throw FormatException('Invalid server duration');
  return Duration(
    microseconds:
        (((int.parse(match[1] ?? '0') * 86400 +
                        int.parse(match[2] ?? '0') * 3600 +
                        int.parse(match[3] ?? '0') * 60) +
                    double.parse(match[4] ?? '0')) *
                1000000)
            .round(),
  );
}

bool signInAdmin({
  required bool accounts,
  required AuthType mode,
  required int? userId,
}) => !accounts || mode != AuthType.uiLogin || userId == 1;

class SignInSection extends ConsumerStatefulWidget {
  const SignInSection({super.key});

  @override
  ConsumerState<SignInSection> createState() => _SignInSectionState();
}

class _SignInSectionState extends ConsumerState<SignInSection> {
  bool _saving = false;

  @override
  Widget build(BuildContext context) {
    final settings = ref.watch(signInSettingsProvider);
    final accountCapability = ref.watch(signInAccountsCapabilityProvider);
    void retry() {
      ref.invalidate(signInSettingsProvider);
      ref.invalidate(signInAccountsCapabilityProvider);
    }

    if (settings.isLoading || accountCapability.isLoading) {
      return const Center(child: BusyCircularProgressIndicator());
    }
    final capability = accountCapability.value;
    if (settings.hasError ||
        accountCapability.hasError ||
        capability == null ||
        capability == AccountCapability.unknown) {
      return Column(
        children: [
          Text(context.l10n.serverSignInUnknown),
          TextButton(onPressed: retry, child: Text(context.l10n.retry)),
        ],
      );
    }
    final data = settings.value;
    if (data == null) return const SizedBox.shrink();
    final before = signInValues(data);
    final accounts = capability == AccountCapability.supported;
    final admin = signInAdmin(
      accounts: accounts,
      mode: before.mode,
      userId: ref.watch(currentAccountProvider)?.id,
    );
    final web = ref.watch(isWebProvider);
    final sameOrigin = ref.watch(webSameOriginProvider);
    final canManage =
        !_saving &&
        ref
            .watch(settledAccountAccessProvider)
            .allows(Enum$UserPermission.MANAGE_SETTINGS);
    final l = context.l10n;

    String refusal(SignInRefusal reason) => switch (reason) {
      SignInRefusal.credentialsRequired => l.serverSignInCredentialsRequired,
      SignInRefusal.adminOnly => l.serverSignInAdminOnly,
      SignInRefusal.unsupportedWebMode => l.serverSignInWebMode,
      SignInRefusal.webCredentials => l.serverSignInWebCredentials,
      SignInRefusal.separateSaves => l.serverSignInSeparateSaves,
    };

    Future<void> save(SignInValues values) async {
      if (_saving) return;
      setState(() => _saving = true);
      try {
        var proposed = values;
        final originalDiff = proposed.difference(before);
        if (accounts &&
            !isWebUnsupportedAuthMode(proposed.mode) &&
            (originalDiff.credentials ||
                before.mode != AuthType.uiLogin &&
                    proposed.mode == AuthType.uiLogin)) {
          proposed = proposed.copyWith(
            username: proposed.username.trim(),
            password: proposed.password.trim(),
          );
        }
        final diff = proposed.difference(before);
        final splitUiLogin =
            accounts &&
            proposed.mode == AuthType.uiLogin &&
            before.mode != AuthType.uiLogin &&
            diff.credentials;
        final credsStep = splitUiLogin
            ? before.copyWith(
                username: proposed.username,
                password: proposed.password,
              )
            : null;
        final hasCredentials =
            proposed.username.trim().isNotEmpty &&
            proposed.password.trim().isNotEmpty;
        SignInDecision transition(SignInValues from, SignInValues to) =>
            decideSignInTransition(
              accounts: accounts,
              currentMode: from.mode,
              finalMode: to.mode,
              diff: to.difference(from),
              admin: admin,
              web: web,
              sameOrigin: sameOrigin,
              hasCredentials: hasCredentials,
            );
        final firstRefusal = credsStep == null
            ? null
            : transition(before, credsStep).refusal;
        final decision = transition(credsStep ?? before, proposed);
        final reason = firstRefusal ?? decision.refusal;
        if (reason != null) {
          ref.read(toastProvider)?.show(refusal(reason));
          return;
        }
        final actions = SignInActions(ref);
        await actions.preflight(
          accounts: accounts,
          before: before,
          proposed: proposed,
        );
        if (!context.mounted) return;
        if (proposed.mode != before.mode || diff.credentials || diff.audience) {
          final confirmed = await showDialog<bool>(
            context: context,
            builder: (dialogContext) => AlertDialog(
              title: Text(l.serverSignInConfirmTitle),
              content: Text(l.serverSignInConfirmBody),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(dialogContext, false),
                  child: Text(l.cancel),
                ),
                TextButton(
                  onPressed: () => Navigator.pop(dialogContext, true),
                  child: Text(l.serverSignInChange),
                ),
              ],
            ),
            animationStyle: context.motionStyle,
          );
          if (confirmed != true || !context.mounted) return;
        }
        if (credsStep != null) {
          final container = ProviderScope.containerOf(context, listen: false);
          await actions.save(
            before: before,
            proposed: credsStep,
            accounts: accounts,
            admin: admin,
            web: web,
            scope: container,
          );
          await actions.save(
            before: credsStep,
            proposed: proposed,
            accounts: accounts,
            admin: admin,
            web: web,
            scope: container,
          );
        } else {
          await actions.save(
            before: before,
            proposed: proposed,
            accounts: accounts,
            admin: admin,
            web: web,
          );
        }
      } on SignInPreflightException catch (error) {
        if (!context.mounted) return;
        ref.read(toastProvider)?.show(switch (error.reason) {
          'credentials' => l.serverSignInCredentialsRequired,
          'permission' => l.serverSignInManageUsers,
          'taken' => l.serverSignInUsernameTaken,
          _ => l.serverSignInUnknown,
        });
      } catch (_) {
        if (mounted) ref.read(toastProvider)?.show(l.serverSignInUnknown);
      } finally {
        if (mounted) setState(() => _saving = false);
      }
    }

    Widget target(String id, Widget child) => SettingsHighlightTarget(
      id: id,
      child: Semantics(container: true, explicitChildNodes: true, child: child),
    );
    Widget textRow(
      String id,
      String title,
      String value,
      SignInValues Function(String) update, {
      bool secret = false,
      List<String>? autofillHints,
    }) => target(
      id,
      SettingsPropTile(
        title: title,
        subtitle: secret ? null : value,
        type: SettingsPropType.textField(
          value: value,
          canObscure: secret,
          autofillHints: autofillHints,
          onChanged: canManage ? (value) => save(update(value)) : null,
        ),
      ),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const DesktopPageLeadingGap(16),
        SettingsGroupCard(
          children: [
            target(
              'serverAuthMode',
              ListTile(
                title: Text(l.serverAuthMode),
                subtitle: Text(signInModeLabel(context, before.mode)),
                onTap: canManage
                    ? () async {
                        final selected = await showDialog<AuthType>(
                          context: context,
                          builder: (dialogContext) => RadioListPopup<AuthType>(
                            title: l.serverAuthMode,
                            value: before.mode,
                            optionList: AuthType.values,
                            getOptionTitle: (mode) =>
                                signInModeLabel(context, mode),
                            isOptionEnabled: (mode) =>
                                mode == AuthType.none ||
                                (!(web &&
                                        !sameOrigin &&
                                        isWebUnsupportedAuthMode(mode)) &&
                                    !(accounts &&
                                        !admin &&
                                        isWebUnsupportedAuthMode(mode))),
                            onChange: (mode) =>
                                Navigator.pop(dialogContext, mode),
                          ),
                          animationStyle: context.motionStyle,
                        );
                        if (selected != null &&
                            selected != before.mode &&
                            context.mounted) {
                          if (selected != AuthType.none &&
                              admin &&
                              (before.username.trim().isEmpty ||
                                  before.password.trim().isEmpty)) {
                            final modeTitle = signInModeLabel(
                              context,
                              selected,
                            );
                            final creds = await showDialog<(String, String)>(
                              context: context,
                              builder: (dialogContext) =>
                                  _SignInCredentialsDialog(
                                    title: modeTitle,
                                    usernameLabel: accounts
                                        ? l.serverAdminUsername
                                        : l.serverAuthUsername,
                                    passwordLabel: accounts
                                        ? l.serverAdminPassword
                                        : l.serverAuthPassword,
                                    initialUsername: before.username,
                                    initialPassword: before.password,
                                  ),
                              animationStyle: context.motionStyle,
                            );
                            if (creds == null || !mounted) return;
                            await save(
                              before.copyWith(
                                mode: selected,
                                username: creds.$1,
                                password: creds.$2,
                              ),
                            );
                          } else {
                            await save(before.copyWith(mode: selected));
                          }
                        }
                      }
                    : null,
              ),
            ),
            if (admin) ...[
              textRow(
                'serverAuthUsername',
                accounts ? l.serverAdminUsername : l.serverAuthUsername,
                before.username,
                (value) => before.copyWith(username: value),
                autofillHints: const [AutofillHints.username],
              ),
              textRow(
                'serverAuthPassword',
                accounts ? l.serverAdminPassword : l.serverAuthPassword,
                before.password,
                (value) => before.copyWith(password: value),
                secret: true,
                autofillHints: const [AutofillHints.password],
              ),
            ],
          ],
        ),
        if (before.mode == AuthType.uiLogin) ...[
          SettingsGroupHeading(label: l.serverAuthUi),
          SettingsGroupCard(
            children: [
              textRow(
                'serverJwtAudience',
                l.serverJwtAudience,
                before.audience,
                (value) => before.copyWith(audience: value),
              ),
              target(
                'serverAccessExpiry',
                SettingsPropTile(
                  title: l.serverAccessExpiry,
                  subtitle: l.serverSignInMinutes(
                    signInDuration(before.accessExpiry).inMinutes,
                  ),
                  type: SettingsPropType.numberPicker(
                    min: 1,
                    max: 240,
                    value: signInDuration(
                      before.accessExpiry,
                    ).inMinutes.clamp(1, 240),
                    onChanged: canManage
                        ? (value) =>
                              save(before.copyWith(accessExpiry: 'PT${value}M'))
                        : null,
                  ),
                ),
              ),
              target(
                'serverRefreshExpiry',
                SettingsPropTile(
                  title: l.serverRefreshExpiry,
                  subtitle: l.serverSignInDays(
                    signInDuration(before.refreshExpiry).inDays,
                  ),
                  type: SettingsPropType.numberPicker(
                    min: 1,
                    max: 365,
                    value: signInDuration(
                      before.refreshExpiry,
                    ).inDays.clamp(1, 365),
                    onChanged: canManage
                        ? (value) => save(
                            before.copyWith(refreshExpiry: 'PT${value * 24}H'),
                          )
                        : null,
                  ),
                ),
              ),
            ],
          ),
        ],
      ],
    );
  }
}

class _SignInCredentialsDialog extends StatefulWidget {
  const _SignInCredentialsDialog({
    required this.title,
    required this.usernameLabel,
    required this.passwordLabel,
    required this.initialUsername,
    required this.initialPassword,
  });

  final String title;
  final String usernameLabel;
  final String passwordLabel;
  final String initialUsername;
  final String initialPassword;

  @override
  State<_SignInCredentialsDialog> createState() =>
      _SignInCredentialsDialogState();
}

class _SignInCredentialsDialogState extends State<_SignInCredentialsDialog> {
  late final _userController =
      TextEditingController(text: widget.initialUsername);
  late final _passController =
      TextEditingController(text: widget.initialPassword);
  bool _obscured = true;
  bool _missing = false;

  @override
  void dispose() {
    _userController.dispose();
    _passController.dispose();
    super.dispose();
  }

  void _submit() {
    final user = _userController.text;
    final pass = _passController.text;
    if (user.trim().isEmpty || pass.trim().isEmpty) {
      setState(() => _missing = true);
      return;
    }
    Navigator.pop(context, (user, pass));
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    return AlertDialog(
      title: Text(widget.title),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          TextField(
            controller: _userController,
            autofocus: widget.initialUsername.trim().isEmpty,
            autocorrect: false,
            enableSuggestions: false,
            decoration: InputDecoration(
              labelText: widget.usernameLabel,
              border: const OutlineInputBorder(),
            ),
            textInputAction: TextInputAction.next,
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _passController,
            autofocus: widget.initialUsername.trim().isNotEmpty,
            obscureText: _obscured,
            decoration: InputDecoration(
              labelText: widget.passwordLabel,
              border: const OutlineInputBorder(),
              suffixIcon: IconButton(
                icon: Icon(
                  _obscured
                      ? FluentIcons.eye_24_regular
                      : FluentIcons.eye_off_24_regular,
                ),
                onPressed: () => setState(() => _obscured = !_obscured),
              ),
            ),
            onSubmitted: (_) => _submit(),
          ),
          if (_missing) ...[
            const SizedBox(height: 8),
            Text(
              l.serverSignInCredentialsRequired,
              style: TextStyle(color: context.theme.colorScheme.error),
            ),
          ],
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(l.cancel),
        ),
        TextButton(
          onPressed: _submit,
          child: Text(l.save),
        ),
      ],
    );
  }
}
