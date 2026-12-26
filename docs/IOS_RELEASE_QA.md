# Filmila iOS — V2.7 release QA (Phase 5)

## Gate status

The code audit, shell syntax check, and source checks can be performed without Xcode.
**A successful simulator test run and a real-device acceptance test are mandatory before release.**
The checklist below is not a record of executed device tests.

## Isolated XCTest

From an up-to-date checkout on a Mac with Xcode and an iOS simulator runtime:

```sh
bash scripts/test-ios.sh
```

This creates and deletes only a new QA simulator. The checked-in package lock is used,
the test-host UI is isolated in Debug, and placeholder endpoints are used instead of production.
The log and .xcresult remain in the printed temporary QA output directory.
No App Store distribution, production account, payment, or database write is required.
A nonzero exit means the gate has not passed.

## Real-device acceptance (test account and approved QA content)

Use the normal app build on a device. Confirm the server environment is staging or that
all writes are explicitly approved test-account activity. Do not buy actual tickets as
part of this checklist. Use pre-existing approved entitlements for paid playback.
Mark each row PASS/FAIL, capture OS/device/build and attach a screenshot or logs for failures.

| ID | Screen or journey | Expected result |
|---|---|---|
| A01 | Cold launch, guest, Arabic | Splash exits; Home renders once; RTL and root tab bar correct. |
| A02 | Cold launch, valid stored session | Existing viewer remains signed in without duplicate loading. |
| A03 | Offline cold launch / reconnect | Recoverable message, no destructive sign-out for transient errors. |
| A04 | Login with valid test viewer | Returns to intended film or tab without duplicate navigation. |
| A05 | Wrong password / invalid fields | Clear message; no stuck spinner; no unintended account change. |
| A06 | Sign out then log in as another viewer | Previous library, comments draft and private state do not leak. |
| A07 | Deep links to a film / profile / search | Correct destination; back returns to expected root. |
| A08 | Invalid or unrelated deep link | No accidental film open or entitlement change. |
| H01 | Home hero / rows / watchlist | Posters remain aligned; controls respond once; scrolling smooth. |
| D01 | Discover empty query, genre, short/long query | Relevant loading/empty/results states; no stale result flash. |
| D02 | Search typing / keyboard / back | Search footer and root tab bar do not overlap keyboard. |
| F01 | Paid film without entitlement | Reader app shows locked state; no full playback. |
| F02 | Paid film with existing approved entitlement | Authoritative server permits signed playback; no purchase prompt. |
| F03 | Authorization request timeout | Retry message differs from confirmed denial; no bypass. |
| F04 | Public trailer | Only public preview plays. Closing returns to details. |
| F05 | Film comments / keyboard / sending | Root bar absent; composer above keyboard; one comment on success. |
| F06 | Comment submission error | Draft remains; inline readable error and retry possible. |
| F07 | Rating, watchlist, favorites | Single mutation; state consistent after revisit and account change. |
| P01 | Native AWS playback with private object key | Signing endpoint is used; film starts, pause/seek and close respond. |
| P02 | Native playback after Wi-Fi/cellular transition | No unwanted resume of a manually paused film; recovery bounded. |
| P03 | Native progress, close and reopen | Resumes near last saved position; previous viewer's progress never used. |
| P04 | Bunny playback with existing approved entitlement | Correct signed embed, real picture/audio; retry after connection loss. |
| P05 | Bunny progress / resume | Pending feature verification; wrapper loading is not proof of media readiness. |
| C01 | Community landing and film club | Cards, filters and back navigation work; no tab bar on pushed detail. |
| C02 | Create/edit post with text/photo | Scrollable with keyboard; loading and failure feedback; no duplicate send. |
| C03 | Reply to forum/social post | Composer visible, error nearby, draft retained after failure. |
| C04 | Report/block/delete (approved test fixtures only) | Controls accessible; no unauthorized mutation. |
| L01 | Library owned/watchlist/favorites | Correct account only; narrow and large type grids fit. |
| L02 | Remove saved film | Remove is separate from opening the film. |
| N01 | Notification list / settings / denied permission | Proper back, empty state, errors and toggles; permission not forced. |
| R01 | Profile / account management / language | RTL/LTR reflows; long labels readable; navigation preserved. |
| R02 | Small and large iPhone, accessibility type / VoiceOver | No inaccessible primary buttons, keyboard overlaps or clipped critical text. |
| R03 | Background/foreground and repeat open/close | No crash or continuing audio; app recovers state. |

## Release gates

- Build: Xcode Debug simulator XCTest successful; release configuration compile verified.
- Runtime: A01–R03 completed on approved device/test environment (P05 explicitly release-owner decision if still unsupported).
- Security: unpaid/private video not playable; existing server ticket/entitlement rules unchanged.
- Performance: measure cold start, first poster, search latency, playback startup, memory after repeat open/close, and energy/scrolling on device. Record device, OS, network, and actual timings; no theoretical benchmark is a measured result.
- Release: only after review of actual results; no App Store submission from this QA workflow.
