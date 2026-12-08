![](https://github.com/user-attachments/assets/054e40c6-e796-4c6b-9700-7b7c3c4bfc18)

<div align="center">
  
  ![Gua Logo](https://github.com/user-attachments/assets/33d5300f-24ac-42fe-84c2-37ca84920bd1)
  
  <h1>Gua for iOS</h1>
</div>

**Gua** is a private messenger built on the open [Matrix](https://matrix.org/) protocol. Conversations are end-to-end encrypted and run on a federated network. The app feels like the messengers people already use: sign in with something you already have, find the friends who are already on Gua, and start talking.

Sign-in is simple. Today it uses a code sent to your phone number, followed by the account's passkey or PIN. The account model is designed to stay flexible, and institutional SSO is planned for organizations that bring their own identity.

This repository is the Gua iOS client. It began as a fork of [`element-hq/element-x-ios`](https://github.com/element-hq/element-x-ios) and keeps its Matrix core: the Matrix Rust SDK, timelines, calls, and encryption. On top of that core, Gua adds its own product layer: routing, onboarding, account security, contact discovery, and the day-to-day experience.

## Get the app

Gua for iOS is in an invite-only beta on TestFlight. Request access with the beta form at [gua.global/support](https://gua.global/support#beta-form). Approved testers receive a TestFlight invitation by email. The Android app lives in [`gua-android`](https://github.com/Gua-ra/gua-android).

---

## What the app does today

Sign-in takes three steps. The user sees none of the routing behind them.

1. **Ask the resolver which homeserver to use.** The app sends the phone number to the Gua resolver. The resolver answers with the homeserver from its roster that this account should use. The roster decides where new Gua accounts are created.
2. **Sign in through the Gua identity host.** The app runs a standard OIDC sign-in (authorization code with PKCE) against [`gua-auth-service`](https://github.com/Gua-ra/gua-auth-service), Gua's fork of the Matrix Authentication Service.
3. **Delegate to the identity service.** The MAS fork hands sign-in to the [Gua Identity Service](https://github.com/Gua-ra/identity-service). The identity service verifies the phone number with a one-time code and then checks the account's passkey or PIN. A code alone never completes a sign-in.

The app then connects to the homeserver the resolver named. Users never pick, type, or see a server name.

Beyond sign-in, the Gua product layer adds:

- **Homeserver abstraction.** Server details stay out of the product. People appear as simple usernames rather than full Matrix IDs. The homeserver behind an account never shows in the interface.
- **Simplified onboarding.** A native welcome and sign-in flow, all inside the app: enter a phone number, confirm a one-time code, set up a profile, and secure the account. The pieces behind it are described under [Architecture](#architecture).
- **Two-step verification (passkey or account PIN).** After the one-time code, sign-in needs the account's passkey or six-digit PIN. A passkey or PIN is set up during onboarding and is required for sensitive operations. The PIN can be changed or reset with verification. The client mirrors the server's PIN strength policy: no repeated, sequential, or common PINs.
- **Contact discovery.** Find Friends shows which of your contacts are already on Gua. It needs address-book permission to run. The app normalizes the phone numbers on the device and sends them over TLS in capped batches to the Gua identity service, which digests them with a secret pepper, matches them in memory and does not store them. Contact names stay on the device.
- **Phone number changes.** The number linked to an account can be changed from Settings. The new number is verified with a one-time code, and the account's passkey or PIN is required as well.
- **Welcome experience.** A localized welcome screen (en, fr, es, pt, pt-BR) with the animated glass Gua logo.
- **Safe defaults.** End-to-end encryption stays on with sensible defaults, and advanced encryption controls are hidden. The app-lock code is called a passcode so it is never confused with the account PIN.

### Architecture

```
Gua iOS app
    |  1. resolver lookup by phone number: which homeserver to use
    ▼
Gua resolver
    |  2. OIDC authorization code + PKCE against the resolved server
    ▼
Matrix Authentication Service (gua-auth-service)
    |  3. delegated sign-in (phone + one-time code, then passkey or PIN; institutional SSO planned)
    ▼
Gua Identity Service
    |
    ▼
Matrix homeserver in the Gua federation
```

- The resolver tells the app which homeserver to use. The client stays universal and never hardcodes a server.
- [`gua-auth-service`](https://github.com/Gua-ra/gua-auth-service) is Gua's fork of the Matrix Authentication Service. Today it delegates identity upstream to the identity service.
- The [Gua Identity Service](https://github.com/Gua-ra/identity-service) implements verification codes, the account PIN, passkeys, contact lookup, and phone number changes.
- Every sign-in performs a fresh upstream authentication. The app uses an ephemeral web session with `prompt=login`, so a cached browser session never bypasses verification.

## Today versus the target

Everything above describes the app as it ships today. Three parts of the target design are not shipped yet:

- **Per-homeserver authentication.** Today every sign-in completes at the single Gua identity host.
- **Verified routing.** Today the app follows the resolver's answer without verifying it against signed federation state. It does not check the roster's signatures yet.
- **Federation limited to the roster.** Today federation is open at the Matrix layer, so a Gua homeserver can also exchange messages with other Matrix servers. Limiting federation to the homeservers on the roster is a proposal and is not in place yet.

[Gua identity and federation](https://github.com/Gua-ra/gua-resolver/blob/main/docs/architecture/gua-identity-and-federation.md) describes the system as it runs today, in plain language. [Planned federation work](https://github.com/Gua-ra/gua-resolver/blob/main/docs/architecture/planned-federation-work.md) describes the target and the rules it must keep.

---

## Building

Requirements: **Xcode 26.5** and an iOS simulator (iOS 18.5 or newer).

```bash
git clone git@github.com:Gua-ra/gua-ios.git
cd gua-ios
open Gua.xcodeproj
```

Select the **Gua** scheme and run. Use `Gua.xcodeproj`; the `ElementX.xcodeproj` next to it is an upstream leftover and is not maintained.

Things to know:

- **Secrets.** `Components/Secrets/Secrets.swift` is committed with placeholder values, so the project always compiles. The placeholders are localhost development endpoints and dummy analytics keys. Debug builds read their development backend endpoints from this file. Point them at your own backend locally and keep those edits out of your commits. Release builds use the production configuration instead.
- **Project generation.** The Xcode project is generated from `project.yml` / `app.yml` with XcodeGen. If you change project configuration, run `xcodegen` and rebuild.
- **Forking.** Bundle identifiers, app groups and team configuration are covered in [docs/FORKING.md](docs/FORKING.md). Gua's OIDC settings live in `ElementX/Sources/Gua/AppHooks/AppHooks+Gua.swift`.
- **Everything else.** Setup tooling, checks and tests are described in the [contribution guide](CONTRIBUTING.md).

---

## Reporting problems

- Bugs and requests: [open an issue](https://github.com/Gua-ra/gua-ios/issues).
- Security problems: follow [SECURITY.md](SECURITY.md). Never put them in a public issue.
- Anything else: the [support form](https://gua.global/support) or [support@gua.global](mailto:support@gua.global).

---

## Upstream relationship

This fork tracks [`element-hq/element-x-ios`](https://github.com/element-hq/element-x-ios) as its upstream and shares its git history: it was forked from an upstream commit of September 2025. Catching up with upstream is a regular `git merge` of an upstream release tag. See [docs/FORKING.md](docs/FORKING.md) for the fork configuration itself.

Element X iOS is the Matrix client made by [Element](https://element.io/), built on the [Matrix Rust SDK](https://github.com/matrix-org/matrix-rust-sdk). Gua inherits its code, tooling and tests. Element X's own App Store listing, translation project, community rooms and support channels are Element's and do not cover Gua.

---

## License

Copyright (c) 2025-2026 Element Creations Ltd (upstream code)
Copyright (c) 2022-2025 New Vector Ltd (upstream code)
Copyright (c) 2025-2026 Gua (Gua modifications)

Licensed under the GNU Affero General Public License v3.0 (AGPL-3.0), see [LICENSE](LICENSE).

Alternatively available under a paid Element Commercial License for the upstream portions; see [LICENSE-COMMERCIAL](LICENSE-COMMERCIAL) if applicable.

Gua's modifications are available under AGPL-3.0-only. The Element Commercial License applies only to the upstream portions.

The photo wallpapers (`ElementX/Resources/Wallpapers/photo-*.webp`) are not under the AGPL. Each keeps its own licence; see [Tools/Wallpapers/THIRD_PARTY_NOTICES.md](Tools/Wallpapers/THIRD_PARTY_NOTICES.md). `photo-maned-wolf-smiling.webp` is licensed to Gua for its official apps only, so it is not in this repository: Gua's official builds add it from a private store, and other builds show a plain wallpaper in its place.
