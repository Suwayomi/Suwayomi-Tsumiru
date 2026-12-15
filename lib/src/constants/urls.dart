// Copyright (c) 2022 Contributors to the Suwayomi project
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

enum AppUrls {
  githubUrl(url: "https://github.com/Suwayomi/Suwayomi-Tsumiru"),
  latestReleaseUrl(
    url: "https://github.com/Suwayomi/Suwayomi-Tsumiru/releases/latest",
  ),
  downloadPage(url: "https://tsumiru.app/download/"),
  flathub(url: "https://flathub.org/apps/app.tsumiru.Tsumiru"),
  iosInstallGuide(url: "https://tsumiru.app/docs/guides/install-ios"),
  privacyPolicy(url: "https://tsumiru.app/privacy/"),
  tachideskHelp(url: "https://tsumiru.app/docs/guides/getting-started"),
  whatsNew(url: "https://github.com/Suwayomi/Suwayomi-Tsumiru/releases"),
  latestReleaseApiUrl(
    url:
        "https://api.github.com/repos/Suwayomi/Suwayomi-Tsumiru/releases/latest",
  ),
  weblateTranslate(url: "https://hosted.weblate.org/engage/suwayomi/"),
  flareSolverr(
    url:
        "https://github.com/FlareSolverr/FlareSolverr?tab=readme-ov-file#installation",
  );

  const AppUrls({required this.url});

  final String url;
}
