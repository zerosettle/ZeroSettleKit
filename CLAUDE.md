# CLAUDE.md - ZeroSettleKit (Source SDK)

## Overview
`ZeroSettleKit` is the native iOS/Swift SDK — the **source framework** that all platform wrappers depend on. It provides the public API for configuration, product catalog, payment sheet presentation, entitlement management, and subscription lifecycle.

## Key Files
* `Sources/ZeroSettleKit/ZeroSettle.swift` — Singleton entry point (`ZeroSettle.shared`), all public methods
* `Sources/ZeroSettleKit/UI/ZSPaymentSheet.swift` — Payment sheet UI + `present(from:)` UIKit bridge
* `Sources/ZeroSettleKit/ZeroSettleDelegate.swift` — Delegate protocol for checkout/entitlement events
* `Sources/ZeroSettleKit/Models/` — All public model types (`ZSProduct`, `Price`, `Entitlement`, `ZSTransaction`, etc.)
* `ZeroSettleKit.podspec` — CocoaPods spec (current version: see `s.version`)

## Concurrency
* `ZeroSettle.shared` is `@MainActor`-isolated. All callers from non-main-actor contexts (e.g., Flutter/RN bridge `handle()` methods) must dispatch via `Task { @MainActor in }`.
* Use `async/await` for all asynchronous work. Avoid closure callbacks where possible.

## Cross-Framework API Compatibility
**This is the source SDK.** Changes to its public API surface directly affect all downstream wrapper frameworks:

| Wrapper | Location | Bridge File |
|---------|----------|-------------|
| Flutter (`zerosettle`) | `../ZeroSettle-Flutter/` | `ios/Classes/ZeroSettlePlugin.swift` |
| React Native (`react-native-zerosettle`) | `../ZeroSettle-ReactNative/` | `ios/ZeroSettleKitModule.swift` |

### Before changing any public API:
1. **Audit impact** — Identify which wrapper bridge files reference the type/method being changed
2. **Update wrappers** — Modify bridge code, Dart/JS models, and serialization to match
3. **Build all targets** — Verify each wrapper compiles against the updated SDK
4. **Run all tests** — `flutter test` for Flutter, `npm test` for React Native, plus native tests
5. **Bump versions** — Update `ZeroSettleKit.podspec` version and all wrapper dependency constraints (see root `CLAUDE.md` for the full version file list)

### What counts as a public API change:
* Adding, removing, or renaming `public` types, methods, properties, or enum cases
* Changing method signatures (parameters, return types, throwability)
* Modifying model shapes that cross the bridge (serialization contract)
* Altering delegate/callback protocols

## Backward Compatibility
**Never introduce breaking changes unless explicitly approved by the user.** The SDKs are consumed by third-party apps — breaking their builds or runtime behavior is unacceptable.

Safe (non-breaking) changes:
* Adding new optional properties with defaults (`nil`/`false`/`0`)
* Adding new enum cases (when decoded via `decodeIfPresent` or with an `unknown` fallback)
* Adding new API response fields (old clients ignore unknown keys)
* Adding new methods or types
* Adding new optional parameters with defaults to existing methods

Breaking changes (require explicit approval):
* Removing or renaming public types, methods, properties, or enum cases
* Changing method signatures (parameter types, return types, throwability)
* Changing serialization keys or formats (breaks wire compatibility)
* Removing API response fields that clients depend on
* Changing default values in ways that alter existing behavior

## Release Propagation
When a new tag is pushed to this repo, **you must also update and tag all downstream wrappers**:
1. **Flutter** (`../ZeroSettle-Flutter/`) — bump `ios/zerosettle.podspec` → `s.dependency 'ZeroSettleKit', '~> X.Y.Z'`, update bridge code if API changed, bump `pubspec.yaml` version, commit, tag, push
2. **React Native** (`../ZeroSettle-ReactNative/`) — bump `RNZeroSettleKit.podspec` → SPM `minimumVersion`, update bridge code if API changed, bump `package.json` version, commit, tag, push
3. **Docs** — update version numbers in `/Users/ryanelliott/dev/docs/iap/installation.mdx`

This is not optional — stale wrappers break downstream developer builds.

## Coding Standards
* **Access Control:** `public` for developer-facing API, `internal` for helpers. Be deliberate — every new `public` symbol is a commitment across all wrappers.
* **Error Handling:** Use `ZSError` enum. Never crash silently.
* **Neutral Language:** Use "External Purchase," "Alternative Billing," or "Web Checkout" — never "bypass" or "evade."

## Grow and prune (every session and subagent, Ryan 2026-12-20)

Software here evolves; it does not just accrete. Every change grows the tree and prunes it, so the code stays clean,
generic where it has earned it, fast, and easy for the next session to reason about. Full procedure: the
`grow-and-prune` skill. Copy this section into subagent briefs.

- **Read the area whole first:** callers, siblings, tests, `git log`, and `BACKLOG.md`. Ask what this change lets
  you delete, merge or generalize, and whether an existing abstraction should grow instead of a parallel one appearing.
- **Prune before done:** dead code, unused exports, flags and fixtures, duplicate helpers, stale comments, docs and
  skills. Name the design cause of any mess you find.
- **Abstract when a second real caller exists**, not before. Prefer data over branches and one owner per concern.
- **Take up measurable performance wins** (N+1 queries, unbounded polls, repeated work, oversized payloads, needless
  re-renders). Bigger ones go to the backlog with the evidence.
- **Think in more than one frame:** before converging, try a genuinely different design (delete it, move it into data,
  give it another owner) and say why it lost. Give reviewers distinct angles. Disagree with evidence, including with
  earlier sessions and with Ryan.
- **Size review and release to risk:** architecture (schemas, wire contracts, the phone client, shared abstractions,
  cross-repo APIs) gets a written plan and an independent reviewer before and after code. Small fixes get one targeted
  test and a fast release; never wait hours on a full suite for a one-line patch.
- **Talk to other sessions:** `ListAgents`, then message any peer whose files, routes or contracts you touch. Sessions
  that have ended speak through their plans, commits and backlog entries; read them.
- **Write down what you defer** in `BACKLOG.md` (refactors, speed, admin surfaces, process), and delete entries that
  are done or no longer true.
- **Donate what you learn:** process friction and better ways of working go in the backlog's `Process and tooling`
  section; when a lesson is clear and small, fix the skill or this file directly and say so in your report.
- **UI is clean, smooth, human and animated:** transitions whenever something changes place, size or state; no stray
  whitespace.
- Proactive is not unbounded: held changes, prod deploys, long runs and Stripe writes still need Ryan's go.
