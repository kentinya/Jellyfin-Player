/// Build scripts inject the version from pubspec.yaml.
const appVersion = String.fromEnvironment('APP_VERSION', defaultValue: '1.0.0-rc.6');
