# billstrato-flutter

[![ci](https://github.com/billstrato/billstrato-flutter/actions/workflows/ci.yml/badge.svg)](https://github.com/billstrato/billstrato-flutter/actions/workflows/ci.yml)

Two packages for [Billstrato](https://billstrato.com), one billing layer for Stripe, PayPal, Mollie, Klarna, the App Store and Google Play:

| Package | For |
|---|---|
| [`billstrato`](billstrato/) [![pub](https://img.shields.io/pub/v/billstrato.svg)](https://pub.dev/packages/billstrato) | Pure Dart: the app client (publishable key), a server client (secret key) and webhooks. |
| [`billstrato_flutter`](billstrato_flutter/) [![pub](https://img.shields.io/pub/v/billstrato_flutter.svg)](https://pub.dev/packages/billstrato_flutter) | Flutter: App Store and Google Play purchases, restore, offer codes, entitlement widgets. |

A Flutter app that sells in the stores adds `billstrato_flutter`; it brings `billstrato` along.

## Development

`billstrato_flutter/pubspec_overrides.yaml` points it at the core next door, so both can change in one pull request. The file is not published.

```sh
cd billstrato && dart pub get && dart test --exclude-tags integration
cd ../billstrato_flutter && flutter pub get && flutter test
```

## Releasing

Each package has its own tag pattern:

1. Update `version` in the package's `pubspec.yaml`, `sdkVersion` in `billstrato/lib/src/transport.dart` (core only) and the package's `CHANGELOG.md`.
2. Tag and push: `git tag billstrato-v0.1.0` for the core, `git tag billstrato_flutter-v0.1.0` for the Flutter package. Release the core first when the Flutter package needs its new version.
3. The `release` workflow tests and publishes through pub.dev's GitHub OIDC (no token).

One-time setup:

- Create a verified publisher on pub.dev (e.g. `billstrato.com`, verified through Google Search Console).
- Publish 0.1.0 of both by hand once (pub.dev allows automated publishing only for existing packages): `cd billstrato && dart pub publish`, then `cd ../billstrato_flutter && rm pubspec_overrides.yaml && flutter pub publish` (restore the file afterwards). Move both to the verified publisher.
- On pub.dev, per package: *Admin → Automated publishing → Enable publishing from GitHub Actions*, repository `billstrato/billstrato-flutter`, tag pattern `billstrato-v{{version}}` resp. `billstrato_flutter-v{{version}}`, environment `pub.dev`.
- In this GitHub repository: *Settings → Environments → New environment* `pub.dev`.

## License

MIT, see [LICENSE](LICENSE).
