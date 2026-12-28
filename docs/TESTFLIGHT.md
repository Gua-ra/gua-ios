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

Each run uses `github.run_number` as the build number, so every upload is unique
and monotonically increasing: TestFlight never rejects a duplicate.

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

KLIPY is for QA builds only. Its key, `KLIPY_API_KEY`, is an **organisation** secret shared with this repository, so it is not added here. The workflow passes it only to `dev` builds, together with the optional **variable** `GIF_PROXY_HOST` (`host[:port]`, port 443 by default), which sends every request to KLIPY through that CONNECT proxy. A build without the key does not offer KLIPY. With the developer setting on, any build also offers the GIF service that the user's homeserver describes in its well-known file, and without a provider there is no GIF tab.

Service cards are drawn only for approved messages. The optional environment secret `SERVICE_CARD_APPROVALS` holds the approvals, separated by commas: each is the lower-case hex SHA-256 of the sender, the service's origin and the room ID (or `*` for any room), joined by line feeds. An approval may end in `:en`, `:pt-BR`, `:es` or `:fr`, the language of the texts, dates and amounts around its cards, which otherwise follow the app language. Without the secret the feature is off.

Every build also needs, in both the `dev` and `production` environments, the variable `GUA_LICENSED_ASSETS_APP_ID` and the secret `GUA_LICENSED_ASSETS_APP_KEY`: the id and private key of a GitHub App installed only on `Gua-ra/gua-licensed-assets` with read-only contents access. The workflow uses them to stage artwork licensed for the official apps only (see `Tools/Scripts/README.md`), and fails without them.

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
`Components/Secrets/Secrets.swift`. `localhost` only resolves on the simulator. On a real
device it's the phone itself, so a build without these is dead at phone entry. The
resolver and identity-service URLs **must be `https://`** (App Transport Security
blocks cleartext on device). The "Inject dev backend endpoints" step writes them
into `Secrets.swift` before the archive and **fails fast** if any is missing, so a
build can never silently ship localhost again.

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
  -> select Xcode 16.x
  -> cache SwiftPM + Homebrew
  -> brew install xcodegen (+ xcbeautify if missing)
  -> xcodegen generate            # regenerate Gua.xcodeproj from project.yml
  -> check out Gua-ra/gua-licensed-assets with a read-only GitHub App token and stage it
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
  -> prod only: upload the archive's dSYMs as a run artifact (5-day retention), never the app
  -> always: shred the AuthKey_<id>.p8 from disk
```

Key build facts the workflow relies on:

- **Build system:** Element X fork using **XcodeGen**. `Gua.xcodeproj` is generated
  from `project.yml` + `app.yml` + the per-target `target.yml` files, so the
  workflow regenerates it rather than trusting the committed copy.
- **Scheme:** `Gua`. **Configuration:** `Release` (which compiles with the
  `GUA_DEVELOPMENT` flag: TestFlight currently points at the dev backend; see the
  note in `ElementX/SupportingFiles/target.yml`).
- **Secrets file:** the committed placeholder `Components/Secrets/Secrets.swift`
  compiles fine for an archive. A prod archive needs no injected secrets.

## Caveats

- **macOS minutes:** iOS archiving requires a macOS runner (`xcode-27`). GitHub
  bills macOS minutes at 10x the Linux rate, and private repos have a monthly free
  allowance: a full archive run can use a meaningful chunk of it. Budget
  accordingly or use a self-hosted Mac runner. **If you use a self-hosted runner,**
  note that `$HOME`/`$RUNNER_TEMP` can persist across jobs, so the App Store Connect
  `.p8` key must not be left on disk. The workflow writes the key under
  `~/.appstoreconnect/private_keys` and an always-run "Clean up API key" step shreds it at
  the end of every run (including on failure). Keep that step intact.
- **Xcode version:** the project requires Xcode 16+. The workflow selects
  `Xcode_16.4` if present, else the newest `Xcode_16*`. If no `Xcode_16*` is found
  it **fails fast** (rather than silently picking an incompatible toolchain), and it
  also asserts the active `xcodebuild` reports major version >= 16. If the runner
  image drops 16.x or the project later requires a newer Xcode, adjust the
  "Select Xcode" step.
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
- **Marketing version:** `MARKETING_VERSION` comes from `project.yml`
  (currently `25.09.12`). Only the build number auto-increments. Bump the marketing
  version in `project.yml` when you want a new TestFlight version string.
