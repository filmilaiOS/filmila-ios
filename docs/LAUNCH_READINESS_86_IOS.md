# Filmila iOS – Launch Readiness 86 / identity checkpoint

Scope: iOS only, existing public Social profiles; no production or staging database writes, no web deployment, no payment/contract/entitlement changes. Server-side ownership policies remain a separate release blocker.

## Changes under test
- Comment create/delete capture the viewer and compare with the SDK session.
- Forum and film comments prefer a Social profile matched by UUID; no account metadata is rewritten.
- Forum fallback retains existing stored public bylines for older authors without Social profiles.
- Film comment length mirrors the 1000-character database limit; display a counter near the limit.
- Close pending delete on account switch. Reject stale viewer and wrong-author Social identity.
- Added XCTest coverage; compilation and runtime tests require macOS.

## Mac test
Run `bash scripts/test-ios.sh` if present in the repository, or run the Filmila scheme tests in Xcode using an isolated test configuration. Do not use production credentials for automated tests.

Manual verification on a device (only authorized test accounts):
1. Use two accounts with different Social handles. Reply under account A to account B's post, verify author and handle; close/reopen the screen.
2. Comment on a film and a forum article, then on a film-club discussion. If a Social profile exists, the name and handle should match. If it does not, the old public byline or generic member remains.
3. Switch accounts, ensure drafts and pending deletion do not carry over, and verify only your own comments can be deleted.
4. Type above 1000 characters into a film comment; verify counter and disabled send. Under limit, submit and reopen.
5. Check the viewer library and previously acquired film playback unchanged, including resume and background/foreground. Do not create payment transactions.
6. Check Arabic / English, keyboard, Dynamic Type, network failure and recovery.
7. Test notifications with an authorized test account on TestFlight before release.

Do not mark Security or the 86% release gate complete solely on the basis of these client-side changes. The shared RLS changes and regression testing remain outstanding.
