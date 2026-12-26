---
name: filmila-ios-design
description: Design, implement and audit Filmila native SwiftUI screens, Arabic RTL, community interactions and motion without changing playback or entitlement behavior.
---

# Filmila iOS Design Intelligence v1.0

## Product intent
Arabic-first short-film viewing and community. Let real film artwork lead; use quiet native controls, clear typography and purposeful spacing. Preserve existing brand tokens until inspected. Do not invent content or imitate another product wholesale.

## Workflow
1. Inspect existing screen, navigation, view model, design tokens and API contracts.
2. Identify the primary viewer task and capture baseline screenshots.
3. Review visual, structural and conceptual problems. Prioritize blockers over decoration.
4. Implement the smallest coherent native SwiftUI change; reuse existing components.
5. Build and test on supported iOS versions. Capture before/after screenshots in Arabic and English.
6. Record findings, tests and unresolved issues. Never claim a simulator or device test that did not run.

## Native quality rules
- Use semantic typography, Dynamic Type, VoiceOver labels, logical focus order and 44-point minimum interactive targets.
- Use semantic leading/trailing alignment, verify mixed Arabic/Latin text, and avoid double mirroring.
- Respect safe areas, keyboard insets and native navigation gestures. Avoid nested scroll conflicts.
- Use real loading, empty, error, offline and retry states; never fake successful submissions.
- Preserve existing appearance modes and contrast; avoid decorative gradients, gratuitous card nesting and arbitrary shadows. Native system materials are acceptable when appropriate.
- Motion should communicate state; prefer native transitions, respect Reduce Motion and avoid delays on frequent actions.

## Priority acceptance criteria
- Launch: centered brand asset, no clipping or flash; transition after real initialization, no artificial delay.
- Composer: multiline input, visible explicit send action, duplicate-send protection, retain draft on failure; dismiss focus only on successful submission or explicit dismissal. Test keyboard and tab bar behavior.
- Profile: native photo picker, preview and crop if supported, cancel, upload progress, retry, and persistence after relaunch. Do not expose private data or bypass storage authorization.
- Community: create post, comment, reply and navigate back; preserve draft and scroll position where appropriate.
- Film details: readable artwork and metadata; preserve existing player, entitlement and authentication contracts.

## Release gate
P0: crash, authorization regression, lost draft, broken playback, broken navigation.
P1: keyboard obstruction, unusable RTL, inaccessible core actions, failed persistence.
P2: inconsistent spacing, hierarchy, motion and visual polish.
Do not merge functional changes with unresolved P0/P1 or missing required build tests. Documentation changes may be reviewed independently. Verify paid and unpaid viewer behavior without initiating real purchases. No payment, StoreKit, database schema or entitlement changes as part of design work.

## Inspiration and scope
Original project-specific guidance informed by README-level review of:
- https://github.com/pbakaus/impeccable — critique and audit
- https://github.com/nextlevelbuilder/ui-ux-pro-max-skill — design systems
- https://github.com/emilkowalski/skills — motion and native interaction principles
- https://github.com/prathameshagrawal/design-anti-slop — structural review
- https://github.com/agshinrajabov/no-slop-design — intentional visual direction
- https://github.com/Leonxlnx/taste-skill — visual restraint
- https://github.com/LeoStehlik/no-slop-ui — task-oriented review
- https://github.com/anthropics/skills — skill organization
- https://github.com/Nutlope/hallmark — quality gates
- https://github.com/flohoeller/affectui — component inspiration only
No third-party scripts or dependencies installed. Detailed upstream skill and license review is pending before any reuse of upstream code.
