# Dynamic Type audit limits

## History search candidate · 23 December 2026

Candidate `1df46a6` changes native search placement to automatic at
accessibility text sizes. The standard-size placement remains always visible.
Focused simulator runs covered English and Brazilian Portuguese in Light and
Dark at XXXL on iOS 26.5 and 27.3. Each 26.5 appearance passed two localized
cases with zero skips. Each 27.3 appearance passed both localized cases and
the automated VoiceOver case with zero skips. A controlled comparison with
always-visible placement reproduced the overlap on iOS 26.5.

The manual iOS 26.5 attempt established that VoiceOver was enabled. App speech,
focus order and navigation were not observed. Final accessibility acceptance
remains NO-GO until that manual gate is completed. The five previously failing unit tests were resolved by local signing. All 15 unit tests passed with the required Keychain entitlement. These results do not establish
physical Release acceptance or TestFlight authorization.

## Post-merge focal evidence · 18 December 2026

[iOS PR #17](https://github.com/lenver-hq/lenver-ios/pull/17) records a focused I1B recovery run on an iPhone 17 Pro simulator with iOS 26.5 (1 passed, 0 failed, 0 skipped), along with validation of transaction entry in Light Mode, Dark Mode, and XXXL Dynamic Type; history filtering in both appearance modes; and VoiceOver announcements in en-US at the default text size on an iOS 27.2 simulator. The PR also records timestamp contrast ratios of 20.75:1 in Light Mode and 15.03:1 in Dark Mode.

At XXXL Dynamic Type, the history search bar partially obscures a transaction description, although its complete accessibility label remains available. These scoped simulator results do not establish comprehensive accessibility conformance or physical-device behavior. Product acceptance and Release gates remain separate.

## Focal validation

`testV44BMovementDetailDynamicTypeAuditAtAX5` runs only on iPhone; `testV44BHomeDynamicTypeAuditAtAX5` runs only on iPad. Both use `UIDevice.current.userInterfaceIdiom`, audit one named screen at XXXL, and retain a screenshot. Their exact baselines are screen- and device-specific: zero known issues on the isolated iPhone movement-detail audit; one on the iPhone V3 movement detail; and three on iPad screens with the native `TabView` visible. The V3 iPad movement-detail baseline is three because the same three tab labels remain in that screen hierarchy. A/B isolation maps one exact, elementless `UILabel` warning to each native tab title. Each baseline is passed explicitly to the audit, so a known issue disappearing or an extra identical issue appearing fails.

`testKnownDynamicTypeIssueNegativeControlsRejectMissingExtraAndWrongDevice` exercises missing and extra counts, duplicate identical signatures, wrong-device signatures, and a new warning against the iPhone's zero-issue baseline. The movement-detail coverage also checks that the original-version header grows from standard text size and remains fully visible.

## XCTest attribution limit and residual risk

For the known iPad reports, XCTest can return `issue.element == nil`; the detail string is shared by multiple elements. Separate device and screen audits, exact per-screen counts, element checks when XCTest supplies them, and negative controls reduce masking. They cannot detect a same-count replacement by another issue with the identical signature on the same screen. The callback does not expose enough identity to prove that each ignored report still comes from the same control.

The iPad test verifies that all three tab controls exist, but that alone does not prove their text scales. The user reports that manual element-level inspection has been completed for this checkpoint; no Inspector notes or captures were included with this evidence bundle, so this document does not infer specific findings from it. Screenshots and the iPhone header-size check remain separate automated evidence. Do not claim full Dynamic Type conformance from the XCTest baseline allowance or this evidence bundle alone.

## Normative status

WCAG 2.2 Success Criterion 1.4.4 requires text to resize up to 200% without loss of content or functionality, with exceptions for captions and images of text. W3C's WCAG2ICT document is a **Note**, not a normative WCAG exception; it explains how non-web software can rely on platform text-sizing capabilities where those are the available mechanism. Apple also says the Large Content Viewer is not a replacement for proper Dynamic Type support.

Because XCTest omits the affected element identity here, this evidence does not establish that the reports concern platform-controlled text or that a platform-capability exception applies. The filter is only a scoped XCTest allowance. It is not a conformance waiver, and this test suite must not report full accessibility conformance on this evidence alone.

References: [Apple accessibility audits](https://developer.apple.com/documentation/accessibility/performing-accessibility-audits-for-your-app), [WCAG 2.2 SC 1.4.4](https://www.w3.org/TR/WCAG22/#resize-text), [W3C WCAG2ICT guidance](https://www.w3.org/TR/wcag2ict-22/#sc1-4-4-resize-text), [Apple Large Content Viewer](https://developer.apple.com/documentation/swiftui/view/accessibilityshowslargecontentviewer()).
