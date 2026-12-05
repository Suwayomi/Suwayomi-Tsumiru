// Copyright (c) 2026 Contributors to the Suwayomi project
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:flutter/services.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:gap/gap.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../constants/enum.dart';
import '../../../utils/extensions/custom_extensions.dart';
import '../../../widgets/custom_circular_progress_indicator.dart';
import '../../../widgets/tsumiru_logo.dart';
import '../../account/presentation/account_code_dialog.dart';
import '../../settings/presentation/server/widget/credential_popup/login_credentials_popup.dart';
import 'auth_failure_text.dart';
import 'sign_in_action.dart';

class HostedLoginScreen extends HookConsumerWidget {
  const HostedLoginScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final formKey = useMemoized(() => GlobalKey<FormState>());
    final username = useTextEditingController(
      text: ref.read(authUsernameProvider) ?? '',
    );
    final password = useTextEditingController();
    final obscured = useState(true);
    final busy = useState(false);
    final error = useState<String?>(null);
    final baseUrl = resolveSignInBaseUrl(ref, watch: true);
    final showAccountCodes = useShowAccountCodes(
      ref,
      baseUrl: baseUrl,
      authType: AuthType.uiLogin,
    );

    Future<void> doLogin() async {
      if (busy.value) return;
      if (!(formKey.currentState?.validate()).ifNull()) return;
      busy.value = true;
      error.value = null;
      try {
        final failure = await submitSignIn(
          ref,
          authType: AuthType.uiLogin,
          serverBaseUrl: resolveSignInBaseUrl(ref),
          username: username.text.trim(),
          password: password.text,
          onAuthenticated: () {
            if (context.mounted) TextInput.finishAutofillContext();
          },
        );
        if (failure != null && context.mounted) {
          error.value = authFailureText(context, failure);
        }
      } finally {
        if (context.mounted) busy.value = false;
      }
    }

    return Scaffold(
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 360),
              child: Form(
                key: formKey,
                child: AutofillGroup(
                  onDisposeAction: AutofillContextAction.cancel,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      const Center(child: TsumiruLogo(size: 72)),
                      const Gap(32),
                      TextFormField(
                        controller: username,
                        autofocus: true,
                        enabled: !busy.value,
                        autocorrect: false,
                        enableSuggestions: false,
                        autofillHints: const [AutofillHints.username],
                        textInputAction: TextInputAction.next,
                        validator: (v) =>
                            v.isBlank ? context.l10n.errorUserName : null,
                        decoration: InputDecoration(
                          labelText: context.l10n.serverAuthUsername,
                          border: const OutlineInputBorder(),
                        ),
                      ),
                      const Gap(12),
                      TextFormField(
                        controller: password,
                        enabled: !busy.value,
                        obscureText: obscured.value,
                        autocorrect: false,
                        enableSuggestions: false,
                        autofillHints: const [AutofillHints.password],
                        textInputAction: TextInputAction.done,
                        onFieldSubmitted: (_) => doLogin(),
                        validator: (v) =>
                            v.isBlank ? context.l10n.errorPassword : null,
                        decoration: InputDecoration(
                          labelText: context.l10n.password,
                          border: const OutlineInputBorder(),
                          suffixIcon: IconButton(
                            icon: Icon(
                              obscured.value
                                  ? FluentIcons.eye_24_regular
                                  : FluentIcons.eye_off_24_regular,
                            ),
                            onPressed: busy.value
                                ? null
                                : () => obscured.value = !obscured.value,
                          ),
                        ),
                      ),
                      const Gap(16),
                      FilledButton(
                        onPressed: busy.value ? null : doLogin,
                        child: busy.value
                            ? const SizedBox(
                                width: 18,
                                height: 18,
                                child: BusyCircularProgressIndicator(
                                  strokeWidth: 2,
                                ),
                              )
                            : Text(context.l10n.logIn),
                      ),
                      if (error.value != null) ...[
                        const Gap(12),
                        SelectableText(
                          error.value!,
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            color: Theme.of(context).colorScheme.error,
                          ),
                        ),
                      ],
                      if (showAccountCodes) ...[
                        const Gap(8),
                        Wrap(
                          alignment: WrapAlignment.center,
                          children: [
                            TextButton(
                              onPressed: busy.value
                                  ? null
                                  : () => openAccountCodeDialog(
                                      context,
                                      ref,
                                      AccountCodeMode.registration,
                                    ),
                              child: Text(context.l10n.accountRegistrationTitle),
                            ),
                            TextButton(
                              onPressed: busy.value
                                  ? null
                                  : () => openAccountCodeDialog(
                                      context,
                                      ref,
                                      AccountCodeMode.recovery,
                                    ),
                              child: Text(context.l10n.accountRecoveryTitle),
                            ),
                          ],
                        ),
                      ],
                    ],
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
