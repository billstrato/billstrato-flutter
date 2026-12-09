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

Both packages are released together, in the same version, by the Billstrato monorepo, which this repository mirrors: after each deploy of the API, a change gets the next version (both `pubspec.yaml`, `sdkVersion` in `billstrato/lib/src/transport.dart`, the Flutter package's dependency on the core and both `CHANGELOG.md` are updated in the release commit) and the tag `vX.Y.Z`. The `release` workflow tests and publishes the core, then the Flutter package against it, through pub.dev's GitHub OIDC (no token). A version that is on pub.dev already is skipped.

One-time setup:

- Optionally a verified publisher on pub.dev (e.g. `billstrato.com`, verified through Google Search Console).
- Publish 0.1.0 of both by hand once from the tag `v0.1.0` (pub.dev allows automated publishing only for existing packages): `cd billstrato && dart pub publish`, then `cd ../billstrato_flutter && rm pubspec_overrides.yaml && flutter pub publish` (restore the file afterwards). Move both to the verified publisher.
- On pub.dev, per package: *Admin → Automated publishing → Enable publishing from GitHub Actions*, repository `billstrato/billstrato-flutter`, tag pattern `v{{version}}`, require the environment `pub.dev`.

## License

MIT, see [LICENSE](LICENSE).
