# One Account, One Profile, One Identity — iOS name transition

Decision: keep existing community display names until each owner explicitly confirms their primary account name. New Social participants use profiles.display_name, not a second editable display name. A handle is a public routing identifier, not a second account. Existing UUIDs, handles, posts, replies, follows, bios, images and account records are preserved.

## Scope
- New composer uses a fresh own-account primary name, rejects missing/email/UUID/control-character/over-limit names and never truncates.
- Existing member can continue posting under their current name until confirmation in composer or cinema activity. Confirmation only updates that owner's social_profiles.display_name with a compare-and-set of the old value, after re-reading the primary row and verifying session. Another device's change is not silently overwritten.
- Cinema activity bio edit does not write display_name. Separate display-name editor removed.
- Film/forum/social display follows the existing candidate UUID-matched social byline compatibility rules, preserving legacy names until adoption. Existing cached screens may need refresh.
- No schema, web, production data, roles, tickets, payments, licenses, or contract edits. No avatar migration: social keys and primary URLs differ, so image unification is a separate controlled task. Server-authoritative synchronization and persistent consent across all clients require a later shared-backend/web stage; changing the primary name later prompts confirmation again. This first stage is not complete global identity unification.
- Staging does not currently match production Social grants. No grants were modified. Test against an isolated matching test environment before deploying. No CI run requested; Xcode tests to run locally.

## Mac acceptance (test identities only, not live users)
1. Account A with mismatched Social name: open composer, dismiss or post without confirmation; Social remains unchanged. Confirm primary name explicitly; refresh community, film comments and forum posts; only own name changes; handle and existing content IDs remain.
2. Account B: verify A's action does not change B; sign out/switch while composer/profile open; old drafts and identity writes cannot target B.
3. New member: only handle is requested, visible primary name is shown before publish, invalid primary name blocks provisioning. No duplicate Social record.
4. Confirm stale primary name or stale Social name from another session: rejected or refreshed, no silent overwrite.
5. Bio editing preserves name. Failed network requests do not create duplicate posts. Verify RTL/English and playback, push, purchases already owned.
6. Run existing XCTest scheme and new primary-name tests in isolated configuration. No production credentials for automated tests.
