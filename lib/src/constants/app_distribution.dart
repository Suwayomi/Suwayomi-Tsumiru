const isGooglePlayBuild = bool.fromEnvironment(
  'TSUMIRU_GOOGLE_PLAY',
  defaultValue: false,
);

const isSelfUpdateBuild = bool.fromEnvironment(
  'TSUMIRU_SELF_UPDATE',
  defaultValue: false,
);
