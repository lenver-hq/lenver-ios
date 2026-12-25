# Lenver iOS

The native SwiftUI client for Lenver, a personal finance project focused on recording transactions and understanding account history.

The published source includes email/password authentication, Sign in with Apple, explicit account linking, and idempotent transaction creation. The I1–I5 account journey is enabled in DeviceDevelopment and non-Debug staging builds, and can be explicitly enabled in Debug staging. It is not enabled by the production environment. It covers a BRL opening balance, account history, dated balance checks, retroactive expense recovery, and audited corrections.

[Read the Lenver case study](https://github.com/lenver-hq/lenver-docs/blob/main/case-studies/lenver/README.md)

### Native onboarding · PR #22

[PR #22](https://github.com/lenver-hq/lenver-ios/pull/22) is merged into
`main` at [`d1a26d6`](https://github.com/lenver-hq/lenver-ios/commit/d1a26d6).
Eligible first launches offer direct authentication or an optional native,
offline demonstration of balance, transactions and balance checks. The demo
uses clearly labeled synthetic data and creates no financial writes. Starting
an account opens the existing authentication flow in context. Session
restoration and the existing financial eligibility and account deletion guards
retain precedence. Only the first-access destination is persisted.

The recorded focal simulator results are 10/10 passed, with no failures or
skips. Login and eligibility used fixtures. Manual VoiceOver, full physical
Release acceptance, isolated staging admission and TestFlight authorization
remain separate gates. See the [onboarding delivery record](https://github.com/lenver-hq/lenver-docs/blob/main/ios/onboarding.md).

## Source checkpoint · 18 December 2026

[iOS PR #17](https://github.com/lenver-hq/lenver-ios/pull/17) is merged at [`c7c18ff`](https://github.com/lenver-hq/lenver-ios/commit/c7c18ff9116fb266aaa724c2629a20991dc5ece8). It adds the native visual foundation across transaction entry, Home, and history. The PR records a focused I1B recovery run on an iPhone 17 Pro simulator with iOS 26.5 (1 passed, 0 failed, 0 skipped), plus scoped appearance, Dynamic Type, contrast, and VoiceOver checks. At XXXL, the history search bar partially obscures a transaction description; its full accessibility label remains available. See [accessibility audit limitations](docs/ACCESSIBILITY_AUDIT_LIMITATIONS.md) for the scope and limits.

This is source integration and reported simulator evidence. It does not establish Product acceptance, comprehensive accessibility conformance, physical-device validation, Release readiness, or distribution authorization. The backend recovery status remains V6B 38/39, D09 0/2, with V7 not started; see the [current engineering record](https://github.com/lenver-hq/lenver-docs/blob/main/architecture/eng01/delivery-and-verification.md).

### Local History accessibility candidate · 23 December 2026

Candidate `1df46a6` uses automatic native search placement at accessibility
text sizes and keeps the standard-size placement. Focused simulator checks
passed in English and Brazilian Portuguese, Light and Dark, on iOS 26.5 and
27.3. VoiceOver automation ran on 27.3 only. Manual speech, focus and navigation
on iOS 26.5 remain unverified, so final accessibility acceptance is NO-GO.
The focused simulator results do not establish a signed StagingRelease Archive,
physical iPhone acceptance or TestFlight authorization. See the
[accessibility audit limits](docs/ACCESSIBILITY_AUDIT_LIMITATIONS.md).

### StagingRelease archive and device launch · 24 December 2026

The signed StagingRelease Archive for candidate `af21d06` passed local
signature verification and matched its provisioning profile. The archived
app used `com.ferrari.lenver.staging` with the staging environment and
Sign in with Apple entitlement. Physical-device launch was approved.

This result covers signing and launch. Manual VoiceOver on the minimum
runtime, full physical-device Release acceptance, isolated staging admission,
and authorized TestFlight upload remain open. The focal integrated financial
journey was blocked during synthetic registration, so it has no functional GO.
Production restore and promotion remain separate gates.

### Historical source checkpoint · 10 December 2026

[iOS PR #15](https://github.com/lenver-hq/lenver-ios/pull/15) is merged into `main`. The reported focal V3 detail audits passed on iPhone and iPad; the V44B Home audit on iPad and movement-detail audit on iPhone also passed. These checks include scoped known-issue baselines; see [accessibility audit limitations](docs/ACCESSIBILITY_AUDIT_LIMITATIONS.md). They do not establish full accessibility conformance, physical Release acceptance, integrated V6-B acceptance or distribution authorization.

### OFX import · PR #25

[PR #25](https://github.com/lenver-hq/lenver-ios/pull/25) was merged at
[`fcaeb2b`](https://github.com/lenver-hq/lenver-ios/commit/fcaeb2b). The final
report records 29 focused tests and one integrated simulator journey passing.
The flow selects an OFX file, reviews each eligible row, confirms the batch,
recovers an uncertain result, and recognizes previously imported identities.
Physical-device acceptance, manual VoiceOver evaluation, and TestFlight
authorization remain pending. See the [OFX import record](https://github.com/lenver-hq/lenver-docs/blob/main/ios/ofx-import.md)
for the supported profile and recovery rules.

## Development

Open `Lenver.xcodeproj` in Xcode and select the `Lenver` scheme. Review the [engineering guide](AGENTS.md) before running checks. Use a fresh, disposable simulator for UI tests and keep live API smoke tests disabled for routine verification.

| Build configuration | Bundle ID | API host |
| --- | --- | --- |
| `Debug` | `com.ferrari.lenver` | Explicit simulator environment selector |
| `Release` | `com.ferrari.lenver` | `fintech-api-87yw.onrender.com` |
| `StagingRelease` | `com.ferrari.lenver.staging` | Explicit HTTPS `LENVER_STAGING_API_BASE_URL` build setting |
| `DeviceDevelopment` | `com.ferrari.lenver.device-development` | Local HTTPS `LENVER_DEVICE_DEVELOPMENT_API_HOST_PORT` build setting |

DeviceDevelopment is a separate physical-device development configuration, with its own Keychain namespace and Apple authorization disabled. It does not authorize staging or production.

The production and staging app IDs use automatic signing and the Sign in with Apple capability. They
use their own default Keychain groups. The first launch of each new app ID
requires a fresh login. To test Apple staging on a device, select
`StagingRelease` in the scheme action. The Debug `-staging` override remains
available for simulator tests and disables Apple authorization when the app
Bundle ID differs from the selected environment. The shared scheme defaults
to the loopback API on port 8080 for Debug runs in Simulator. Set the port in
your local scheme when needed. Enable `LENVER_IDENTITY_UI_TEST_CREDENTIALS=1`
only for an explicit synthetic loopback test.

iOS selects English (US copy and formatting) or Brazilian Portuguese through
system language settings. English is the development language and fallback.
Amounts always represent BRL, in integer minor units on the wire.

## Related repositories

- [Lenver Backend](https://github.com/lenver-hq/lenver-backend)
- [Lenver Docs](https://github.com/lenver-hq/lenver-docs)
