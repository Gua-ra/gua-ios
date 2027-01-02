# One-tap TestFlight release

The [`TestFlight` workflow](../.github/workflows/testflight.yml) archives, signs, and
uploads the Gua iOS app to TestFlight from a single button press in the GitHub
Actions UI. No local Xcode, no Match repo, no manual certificate juggling.

## How to release

1. Push the commit you want to ship to its branch (the workflow runs from the
   branch/ref you pick).
2. GitHub -> **Actions** tab -> **TestFlight** (left sidebar) -> **Run workflow**.
3. Pick the branch, optionally type a "What to Test" note, and **Run workflow**.
4. Wait for the run to go green (~30-60 min on a cold cache). The build then shows
   up in App Store Connect -> TestFlight after Apple finishes processing
   (usually another 5-15 min).

The build number defaults to the current UTC time in `YYMMDDHHMM` format. TestFlight
requires a higher build number for each upload.

## Signing: manual, at archive time

Cloud signing (`-allowProvisioningUpdates` with the API key) is refused for this App
Store Connect key, so the workflow never passes that flag or the key to `xcodebuild`.

- **Certificate:** the Apple Distribution identity comes from `GUA_DIST_CERT_P12` and
  is imported into a keychain that exists only for the run.
- **Profiles:** `sigh` fetches (or creates) an App Store profile for the app and both
  extensions through the provisioning API, which this key may use.
- **Archive:** signed per target (`ElementX`, `NSE`, `ShareExtension`) through a
  generated xcconfig. `exportArchive` cannot add entitlements the archive lacks.
- **Gate:** "Verify entitlements" fails the run unless the app and both extensions
  carry the app group and keychain group named in their Info.plist, and the app
  carries production `aps-environment` and associated domains.

To produce the `.p12`, export the Apple Distribution certificate together with its
private key from Keychain Access, then store `base64 -i dist.p12` as
`GUA_DIST_CERT_P12` and the export password as `GUA_DIST_CERT_PASSWORD`.

## Required GitHub secrets

Add these under **Settings -> Secrets and variables -> Actions -> New repository secret**.
These are the same App Store Connect API key credentials already used by the
feedback bot.

| Secret | What it is | Where to get it |
| --- | --- | --- |
| `ASC_ISSUER_ID` | App Store Connect API **issuer id** (a UUID) | App Store Connect -> Users and Access -> Integrations -> App Store Connect API -> the "Issuer ID" shown at the top |
| `ASC_KEY_ID` | The API **key id** (~10 chars) | Same page, the "Key ID" column for your key |
| `ASC_PRIVATE_KEY` | The full contents of the `AuthKey_<KEY_ID>.p8` file | Downloaded once when the key was created. Paste the whole PEM block, `-----BEGIN PRIVATE KEY-----` through `-----END PRIVATE KEY-----`, including newlines. |
| `ASC_APP_ID_DEV` | The **dev** app record's numeric Apple ID (only needed for `environment=dev`) | Same place, on the `Gua Dev` app record. |
| `ASC_APP_ID` | The app's **numeric Apple ID** | App Store Connect -> Apps -> (the Gua app) -> App Information -> "Apple ID". The upload pins this so the build can't be routed to the wrong app record on a multi-app account. |
| `GUA_DIST_CERT_P12` | Base64 of the Apple Distribution certificate and private key, as a `.p12` | See "Signing" above. |
| `GUA_DIST_CERT_PASSWORD` | The `.p12` export password | Chosen when exporting. |
| `GUA_DEV_RESOLVER_BASE_URL` | **HTTPS** base URL of the dev **resolver** (resolver routing) | The dev cluster's resolver ingress, e.g. `https://resolver.dev.gua.<dev-zone>` |
| `GUA_DEV_IDENTITY_SERVICE_BASE_URL` | **HTTPS** base URL of the dev **identity-service** (phone/OTP IdP) | The dev cluster's identity ingress, e.g. `https://identity.dev.gua.<dev-zone>` |
| `GUA_DEV_ACCOUNT_PROVIDER` | The dev **homeserver server-name** offered at login (host, no scheme) | The `serverName` the resolver returns, e.g. `dev.gua.<dev-zone>` |
| `GUA_DEV_RESOLVER_TRUST_ROOTS` | The dev resolver's trust roots as space-separated tokens, the same format as Android: `authority:<keyId>:<spkiBase64>`, `policy:<keyId>:<spkiBase64>`, and optionally `authority-threshold:<n>` and `policy-threshold:<n>` (1 by default). No key is copied from one list to the other. Optional; empty or malformed leaves resolver verification without trust roots | The `authority-public-key` of the dev resolver secret, listed as both `authority:gua-authority-dev:<base64>` and `policy:gua-authority-dev:<base64>`, because that key signs the dev policy |

GIF search requires the organization secret `KLIPY_API_KEY`, which the workflow passes only to QA (`dev`) builds. The optional variable `GIF_PROXY_HOST` (`host[:port]`, default port 443) sets an HTTP CONNECT proxy for all GIF requests. GIF search is off by default. Enable it in the developer options.

Service cards are rendered only if their sender, service and room are approved. The optional environment secret `SERVICE_CARD_APPROVALS` contains the allowlist, a comma-separated list of entries. The `dev` and `production` environments each have their own value. An empty value disables service cards. The workflow fails if an entry is malformed.

Each entry is the lowercase hexadecimal SHA-256 hash of the following values, joined by single line feeds with no trailing line feed:

1. The Matrix user ID of the sender.
2. The service origin, exactly as sent in the card, for example `https://service.example.org`.
3. The room ID, or `*` to approve every room. Use `*` only for a service whose identity is public. Otherwise, approve rooms individually.

An optional `:en`, `:pt-BR`, `:es` or `:fr` suffix sets the locale of the localized strings, dates and amounts in the card and its sheets. Without a suffix, they use the app language.

The GitHub environments `dev` and `production` both require the variable `GUA_LICENSED_ASSETS_APP_ID` and the secret `GUA_LICENSED_ASSETS_APP_KEY`. They are the credentials of a GitHub App with read-only access to `Gua-ra/gua-licensed-assets`. The workflow fails without them. See [Licensed artwork](../Tools/Scripts/README.md#licensed-artwork).

## Two apps: prod and dev

The workflow takes an `environment` input and builds one of two apps:

| | `prod` (default) | `dev` |
|---|---|---|
| Bundle id | `global.gua` | `global.gua.dev` |
| App name | Gua | Gua Dev |
| Backend | `gua.global` (committed in `GuaDeployment.swift`) | dev cluster (injected from `GUA_DEV_*` secrets) |
| OIDC redirect | `global.gua:/oidc` | `global.gua.dev:/oidc` |
| App record | `ASC_APP_ID` | `ASC_APP_ID_DEV` |

They install side by side (different bundle ids, and deliberately different URL
schemes since iOS routes a scheme to a single app). The dev app comes from the
XcodeGen overlay `Variants/Dev/dev.yml`, applied by `fastlane config_dev`;
`Release` on its own means production.

The dev redirect scheme still pairs with client_uri `https://gua.global`: MAS
reverses the scheme and requires it to match the client_uri host as a *prefix*,
so `global.gua.dev` satisfies `gua.global` and no new domain or server change is
needed.

Before the first `environment=dev` run, the Apple Developer account needs the
`global.gua.dev`, `global.gua.dev.nse` and `global.gua.dev.shareextension`
identifiers plus the `group.global.gua.dev` App Group, and an App Store Connect
record for the dev app (see the identifier caveats below, which apply equally).

The `GUA_DEV_*` secrets point the **TestFlight build** at the network-reachable
**dev backend** instead of the committed `localhost` placeholders in
`Components/Secrets/Secrets.swift`. On a physical device, `localhost` refers to the device
itself, and sign-in without these endpoints fails at the phone entry screen. The resolver
and identity-service URLs **must use `https://`** because App Transport Security blocks
cleartext HTTP. The "Inject dev backend endpoints" step writes the endpoints to
`Secrets.swift` before the archive and fails if a required secret is missing.

The API key needs the **App Manager** role (or at least access to certificates,
identifiers & profiles + TestFlight) so it can manage signing assets and upload
builds.

> **Precondition (App IDs must already exist).** `sigh` builds each profile from its
> App ID, so `global.gua`, `global.gua.nse` and `global.gua.shareextension` must be
> registered with App Groups (`group.global.gua`) assigned, and the app also with Push
> and Associated Domains. A profile missing an entitlement the target asks for fails
> the archive, which is the intended failure.

## What the workflow does

```
checkout (with LFS)
  -> select Xcode 27
  -> cache SwiftPM + Homebrew
  -> brew install xcodegen (+ xcbeautify if missing)
  -> xcodegen generate            # regenerate Gua.xcodeproj from project.yml
  -> check out Gua-ra/gua-licensed-assets with a read-only GitHub App token and stage its files
       (stage-licensed-assets.mjs --require)
  -> write AuthKey_<id>.p8 from ASC_PRIVATE_KEY where altool looks for it
  -> import GUA_DIST_CERT_P12 into a temporary keychain
  -> sigh: one App Store profile per bundle id, plus the signing xcconfig and export options
  -> xcodebuild archive  -xcconfig <per-target signing>  CURRENT_PROJECT_VERSION=<build #>
  -> xcodebuild -exportArchive  (generated export options, manual, app-store-connect)
  -> verify the IPA's entitlements (app, NSE, share extension)
  -> xcrun altool --validate-app  (fail fast on signing/entitlement/plist rejects)
  -> xcrun altool --upload-package <ipa> --apple-id ASC_APP_ID --bundle-id <prod|dev bundle id>
       (output grepped for "No errors uploading"; altool can exit 0 on failure)
  -> prod only: upload the dSYMs as a run artifact (5-day retention)
  -> always: shred the AuthKey_<id>.p8 from disk
```

Key build facts the workflow relies on:

- **Build system:** Element X fork using **XcodeGen**. `Gua.xcodeproj` is generated
  from `project.yml` + `app.yml` + the per-target `target.yml` files, so the
  workflow regenerates it rather than trusting the committed copy.
- **Scheme:** `Gua`. **Configuration:** `Release`. Only dev builds set the
  `GUA_DEVELOPMENT` compilation condition (`Variants/Dev/dev.yml`).
- **Secrets file:** the committed `Components/Secrets/Secrets.swift` contains placeholders.
  Prod archives require no endpoint secrets. For these archives, the workflow clears the
  analytics, map and bug report placeholders and injects `SERVICE_CARD_APPROVALS` if it is set.

## Caveats

- **macOS minutes:** iOS archiving requires a macOS runner (`xcode-27`). GitHub
  bills macOS minutes at 10x the Linux rate, and private repos have a monthly free
  allowance: a full archive run can use a meaningful chunk of it. Budget
  accordingly or use a self-hosted Mac runner. **If you use a self-hosted runner,**
  note that `$HOME`/`$RUNNER_TEMP` can persist across jobs, so the App Store Connect
  `.p8` key must not be left on disk. The workflow writes the key under
  `~/.appstoreconnect/private_keys` and an always-run "Clean up API key" step shreds it at
  the end of every run (including on failure). Keep that step intact.
- **Run artifacts:** workflow artifacts in a public repository are public. Do not upload the archive
  or the app, which contain licensed artwork. QA builds also contain the dev backend URLs.
- **Xcode version:** the project requires the iOS 27 SDK. The workflow selects Xcode 27
  and fails if the runner image does not include it.
- **`altool` vs `notarytool`:** TestFlight/App Store uploads use `xcrun altool`
  (`--upload-package`, with `--validate-app` first). `notarytool` notarizes Mac apps
  for Gatekeeper and is **not** used for iOS App Store uploads. Note that `altool`
  can exit `0` even when an upload fails, and `--upload-app` cannot pin the target
  app, so the workflow uses `--upload-package` with an explicit `--apple-id`
  (`ASC_APP_ID`) / `--bundle-id` and greps the output for `No errors uploading`
  before treating the run as green.
- **First run is slow:** SwiftPM has to resolve the Matrix Rust SDK and many other
  packages on a cold cache, and Apple has to provision new signing assets the first
  time. Expect the first green run to take longer than subsequent ones.
- **Marketing version:** the workflow does not change `MARKETING_VERSION`. Update it in
  `project.yml` to publish a new version.
