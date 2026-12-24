# Lineup Desktop project profile

This is the repository-specific reference for the shared `develop-code`,
`design-code`, `review-code`, and `verify-code` skills. Read the sections
relevant to the task. It does not prescribe a model, a fixed agent roster, or a
sequence of review gates.

Recheck the referenced commands, owners, and active branch for the current
task. The paths below are starting points, not permanent restrictions on an
authorized redesign.

## Branches and releases

Target feature, fix, and chore PRs at `pre-release` and squash-merge them.
GitHub's default branch is `main`, so always pass the base explicitly
(`--base pre-release`).
Only release PRs from `pre-release` target `main`. For the release back-merge,
branch `sync/main-X.Y.Z` from current `pre-release`, merge the exact release SHA
into it, then open a PR into `pre-release`. This is the only PR that uses a
merge commit. Afterward, fetch `origin/pre-release` and verify that it contains
the release SHA as an ancestor. Use `--allow-unrelated-histories` only for 0.1.0.
See [Branches and releases](../docs/DEVELOPMENT.md#branches-and-releases).

## Optional delegation presets

The project provides Codex role shortcuts for user-requested delegation. Their
current TOML files own model and reasoning settings; shared skills own the
engineering procedure. Use a named preset when requested, or select among the
presets when the user authorizes that choice. No role is a mandatory phase.

| Shortcut | Configuration | Suitable responsibility |
| --- | --- | --- |
| `worker_luna` | [worker-luna.toml](../.codex/agents/worker-luna.toml) | Bounded implementation with a decision-complete plan and all relevant context |
| `worker` | [worker.toml](../.codex/agents/worker.toml) | Approved implementation requiring more judgment, complex diagnosis, or cross-boundary comprehension |
| `planner` | [planner.toml](../.codex/agents/planner.toml) | Planning and self-contained handoffs; write only requested planning artifacts |
| `reviewer` | [reviewer.toml](../.codex/agents/reviewer.toml) | Independent read-only review of the supplied contract and source state |

`worker` intentionally overrides Codex's built-in role with this project's
preset. Personal `code_reviewer` and `code_investigator` remain available and
inherit model/effort unless explicitly overridden.

For user-requested separate implementation chats, use the personal
`orchestrate-implementation-chats` skill. The controller uses high reasoning or
above and chooses `worker_luna` for a fully specified unit, or `worker` when the
unit needs more implementation judgment. Resolve consequential product, design,
and ownership decisions before dispatch. Supply an accessible detailed plan plus
the exact unit and any additional context, instructions, and proof requirements;
a fresh child does not inherit this conversation. Read the selected preset and
pass its model and effort explicitly to `create_thread`, with its responsibility
instructions in the handoff. Role names alone do not configure separate chats.
Honor the user's original creation/callback authorization and actual host
restrictions. `sandbox_mode` in a role file does not enforce permissions on a
separate chat. The controller inspects returned work and owns integration.

Example request: "Execute this approved plan in separate chats using
orchestrate-implementation-chats. Choose worker_luna or worker per unit and have
them report completion or blockers back to this orchestrator chat."

## Current planning and verification status

[Lineup 0.1.0](../CHANGELOG.md) shipped on November 28, 2026 for Windows and
Android TV. Use [release acceptance](../docs/release-acceptance.md) for
package-specific checks. The [register](../docs/open-obligations.md) retains
dated evidence and outstanding investigations.

macOS remains a private Apple Silicon build. The supported minimum OS family
is macOS 14 Sonoma. The preserved `8c98fb80` candidate has a 12.0 deployment
target. Native default-runtime validation (V-06), live scan Cancel/Retry and
V-07 remain open for that candidate. VM graphics work stopped. Preparation
remains limited to the native installer and test files, with no volume,
installation, reboot or startup-disk change. See the
[port decision](../docs/macos-port-plan.md#3-decisions).

The released playback path is Direct Play. Session playback is integrated on
`pre-release`, with real-Plex and physical acceptance pending. The Plex client and
[native session protocol](../docs/native-player-protocol.md#plex-session-loads-and-media-capabilities)
support session preparation and playback mechanisms. The
[transcoding plan](../docs/plex-transcoding-implementation-plan.md) records
design decisions and dependencies. Preserve its approval requirements for
Settings, protected Player changes and Remote defaults. Preserve the P0b
evidence requirement for stream selection, subtitle and master rules and
session-start acceptance, and the P1 and P2 dependencies for P3. Check the
target branch for integration and runtime evidence before claiming support.
Preserve recorded source and runtime identities and their limits. Workflow
maintenance does not authorize product changes or distribution.

The authenticated-reference positive controls now require both playback
progress and absence of a later rejection. Earlier passes of weaker assertions
do not establish that stronger claim. Preserve the current production
reference restrictions, the corrected existing checker, and the applicable
physical Windows acceptance requirements. This instruction migration itself
does not claim a fresh native CTest or current package result.

## Product and domain

Lineup Desktop is a Flutter/Dart desktop application with a Windows C++/libmpv
media boundary. macOS is not yet a release platform; its adapter implements
[the protocol](../docs/native-player-protocol.md) on the shared core, and
[the port plan](../docs/macos-port-plan.md) owns the remaining packages.
Android TV and Android-based Fire OS use a Kotlin Media3 adapter of the same
protocol ([Android runtime](../docs/android-runtime.md)); the
[TV UI decisions](../docs/design/tv-ui-decisions.md) are the approved TV
interface contract.
Electron history is provenance material, not an application compatibility target.

Preserve the distinction between a product requirement and its current
implementation. In particular:

- Scheduled/current channel, selected library/server/profile, and active media
  load are different identities.
- Requested track selection, completed native command execution, and confirmed
  observed track selection are different states.
- An operation becoming obsolete, a content generation changing, and a native
  load/session retiring are different events. Preserve their semantics; an
  improved implementation need not retain the same counter or helper names.
- A successful save, a committed in-memory state, and successful credential
  cleanup are different obligations.

Read [current ownership](../docs/architecture.md#accepted-ownership) and
[async/persistence contracts](../docs/architecture.md#changing-asynchronous-and-persisted-state)
when those decisions matter. Use the user documentation in [docs/getting-started](../docs/getting-started/index.md), [docs/guides](../docs/guides/index.md) and [docs/reference](../docs/reference/index.md) for intended user behavior and [the documentation index](../docs/README.md) for
unfamiliar areas.

## Architecture and current owners

| Concern | Starting points | Obligation to preserve |
| --- | --- | --- |
| Application policy, mutations, profile/server state | `lib/app/lineup_controller.dart`, `lineup_scenario.dart`, `library_scan_state.dart` | Stale work cannot publish over current state; saves, rollback, and credential actions retain their ordering guarantees |
| Channel resolution and scheduling | `lib/channels/content_resolver.dart`, `scheduler.dart`, `schedule_worker.dart` | One authoritative deterministic schedule policy; measured expensive work stays off the interaction path where needed |
| Persisted state | `lib/persistence/app_store.dart` | Old valid data remains valid or has an explicit migration; recovery preserves original bytes; failed persistence must not masquerade as a commit |
| Plex boundary | `lib/plex/plex_client.dart`, `plex_models.dart` | Validate external values; cancel obsolete IO where possible; preserve authentication and redaction |
| Playback policy and state | `lib/playback/player_coordinator.dart` (including `_ActiveProgram`), `native_player.dart` | Dart owns product decisions; command acceptance is not observed playback or track confirmation |
| Dart/native transport | `lib/playback/method_channel_native_player.dart`, `native_player_factory.dart`; [protocol](../docs/native-player-protocol.md) | Typed bounded payloads, correct lifetime/load/stop correlation, late-event rejection, explicit cleanup |
| Shared native player core | `native/player_core/` | Platform-neutral libmpv lifetime, bounded queues, correlation, token handling, and event encoding; no platform or Flutter types |
| Windows media/presentation | `windows/runner/native_player.*`, `flutter_window.*` | Windows adapter manages the channel, codec conversion, and platform objects; platform-thread and worker-thread responsibilities remain coherent |
| Studio draft, verification and Setup review | `lib/app/manual_rundown.dart`, `air_check_verification.dart`, `setup_review.dart` | Draft occurrences, verified schedule identity and immutable reviewed application remain distinct |
| Channel health and diagnostics | `lib/app/channel_health_monitor.dart`, `lib/diagnostics/diagnostics.dart` | Health jobs are owned outside build; typed events retain separate storage and export privacy policy |
| Flutter surface and interaction | `lib/playback/native_video_surface.dart`, `player_view.dart`, affected `lib/app/` views | Flutter owns focus, semantics, input, overlays, and accessible interaction |

These are existing responsibility boundaries. A design proposal should explain
which maintenance burden disappears and how the same obligations are retained.
Do not freeze the exact queues, class decomposition, file count, or constructor
shape merely to match this table. A broad framework, event bus, dependency
layer, or parallel policy implementation needs a demonstrated current benefit.

The native media interface exists for a real platform boundary. A one-
implementation count does not invalidate that boundary. Keep documentation
that explains lifetime, thread, security, or timing contracts that types and
code cannot communicate adequately.

## UI changes

Use [the approved interface system](../.interface-design/system.md) and the
affected approved design record. Existing Player OSD and Now Playing layout
restrictions are product-design decisions. Workflow consolidation does not
supersede them.

For a requested departure, identify its effect and provide matched real-Flutter
before/after evidence at the relevant sizes. Distinguish visual approval,
widget/semantics verification, adaptive behavior, and physical Windows
acceptance. A golden update does not approve a new design.

Historical UI campaign handoffs may explain an approval or an old observation.
Do not import their model selection, worker allocation, dispatch ledger, or
review-group schedule into a new task.

## Verification selection

The shared `verify-code` skill owns the general test-selection method. Use the
least expensive trustworthy observation that addresses the changed risk.
Reuse existing suites when they cover it. A missing E2E driver is not a reason
to invent one during every task, and one behavior may need distinct evidence
at different boundaries. Do not remove existing protection without mapping the
obligation to retained evidence.

| Changed area | Existing evidence starting points | Limit |
| --- | --- | --- |
| Schedules/resolution | `test/channels/scheduler_test.dart`, `content_resolver_test.dart`, `schedule_worker_test.dart` | Deterministic contracts; inspect relevant inputs and clock assumptions |
| Mutations/currentness/credentials | `test/app/lineup_controller_test.dart`, `test/persistence/app_store_test.dart`, `test/plex/plex_io_transport_test.dart` | Controlled failures, late results, saved state, cancellation and transport; OS-specific behavior still needs platform evidence |
| Playback/native messaging | `test/playback/player_coordinator_test.dart`, `method_channel_native_player_test.dart`, `native_video_surface_test.dart` | Dart contracts and observed widget state, not real media output |
| Interaction/accessibility | Affected widget tests; `test/support/ui_fixture.dart` | Focus, semantics, layout; physical Windows input/assistive technology remain separate when claimed |
| Guide alpha | `test/app/guide_opacity_test.dart` on macOS | Required exact alpha behavior for the relevant Guide surface |
| Visual comparisons | `tool/visual/`, `test/support/golden_test_support.dart` | Optional explicit visual suites; inspect their host restrictions |
| Native encoding | `native/player_core/track_list_encoder_test.cpp` | Real encoder contract; Windows CI CTest and portable CTest, not app or presentation proof |
| Shared player core | `native/player_core/native_playback_state_test.cpp`, `player_core_contract_test.cpp` | Portable CTest (`cmake -S native/player_core`) with fake libmpv operations: correlation, bounds, eviction, token handling, lifecycle; not real media |
| Native display contracts | `windows/runner/display_dynamic_range_test.cpp`, `display_guardian_test.cpp` | Explicitly selected Windows CI CTests; controlled display inputs and real guardian process fixtures, not physical media or HDR proof |
| Authenticated references | `windows/runner/authenticated_reference_test.cpp`, `tool/windows/authenticated-reference-test.py` | Production initialization/load path against the prepared DLL with synthetic HTTPS; no physical Plex or presentation claim |
| Windows runtime/package | [Physical acceptance](../docs/windows-native-validation.md) | Record exact candidate, build/runtime identities, platform, display, scenario and result |

`test_driver/ui_harness.dart` is synthetic and
`test/app/product_spine_test.dart` uses fake Plex/native boundaries.
Android CI launches the normal debug APK on a disposable emulator for the
saved-state startup scenarios in `tool/android/startup-e2e.py`. Native CTest
targets remain excluded from the default application build. Windows CI explicitly
builds and runs the encoder, playback-state, core-contract, codec-conversion,
display-controller, and guardian suites after the stock-engine application
build. Windows CI also selects the player-contract and authenticated-reference
CTests; the runner-lifecycle CTest remains a separate explicit check outside CI.
Report the suites actually executed and their limits accurately.

### Commands and prerequisites

Use the exact toolchain and native identities in
[Development](../docs/DEVELOPMENT.md#portable-commands) and
[Windows build metadata](../tool/windows/build-metadata.psd1). Do not copy
version pins into this profile. Run commands from the repository root.

Portable commands, selected according to the changed area:

```sh
flutter pub get
dart tool/format.dart --check
flutter analyze
TZ=America/New_York flutter test
```

The [canonical formatter](../tool/format.dart) checks tracked and non-ignored new
Dart files, including `lib`, `test`, `tool`, and `test_driver`. Ignored build output
is excluded. Use `dart tool/format.dart` to format those inputs, or
`dart format <changed-paths>` to format an edit, and select affected test
files while iterating. Run the applicable full acceptance checks once before
completion when required. Reuse results until changed code, fixtures,
dependencies, build settings, or relevant environment invalidate them.

On macOS/Linux, the named timezone is used by localized schedule expectations.
On Windows, `TZ` alone does not change Dart's effective Windows timezone.
Record the actual OS timezone; do not silently change a user's system setting.
Use the documented Windows setup when canonical Eastern schedule expectations
are required.

Documentation-only work: `git diff --check`, affected links/examples, and
source/evidence claims. It does not require another product test run.

Native commands have additional prerequisites; consult
[the task verification map](../docs/DEVELOPMENT.md#verification-by-task) first:

- `flutter build windows` with the pinned SDK and prepared libmpv is a stock-
  engine compile/link check. It does not produce a usable native player.
- `pwsh -File .\tool\windows\run.ps1` is the repository development launcher
  after patched-engine and libmpv provisioning. It checks relevant identities
  and selects the intended engine.
- `pwsh -File ./tool/windows/verify-release-policy.ps1` checks package policy
  on a supported PowerShell host; it does not execute the Windows package.
- Native contract and authenticated-reference CTest build/run commands are in
  [current test tiers](../docs/DEVELOPMENT.md#current-test-tiers-and-gaps).
  Select these for relevant changes rather than running them for every edit.
- Release builds use `tool/windows/build-release.ps1` and
  `tool/windows/package.ps1` with the documented clean-checkout, prepared
  runtime, and patched-engine inputs. Packaging is only within task scope.

### Native evidence and reuse

Physical Windows proof remains necessary for claims about native playback,
HDR, composition, fullscreen, input integration, and runnable packages.
Source, widget tests, synthetic media harnesses, screenshots, and compilation
establish different facts.

Record which commit/build was actually tested. A later code or runtime change
invalidates the affected result until rechecked. A prose-only later commit
does not create new physical evidence or erase the earlier observation:
carry it forward as explicitly attributed evidence only after establishing
that the relevant product/build inputs are unchanged. Do not relabel the old
run as a new candidate run. The release package still obeys its exact-artifact
provenance checks.

## Review emphasis and tools

Prioritize currentness/cancellation, atomic mutation and recovery,
credential isolation, native lifetime and thread ownership, track confirmation,
accessible focus, native presentation, and package provenance according to
the changed area. One reviewer can apply both requirements and standards
lenses; add a separate specialist only for a concrete uncovered risk.

Codanna is optional assistance for native owner/caller questions. The inspected
configuration does not supply Dart parsing, so use direct reads and `rg` for
Dart, and confirm important native results in source. A missing local Codanna
server does not block ordinary work.

Reuse bot findings as input to the same adjudication process. A bot assertion
or reviewer consensus is not evidence by itself. Trace the trigger, contract,
path, consequence, and proposed correction.

## Workflow maintenance

`AGENTS.md` owns entry and authority rules. This profile owns project-specific
routing. Existing architecture, development, design, and acceptance documents
own their technical details; shared skills own reusable process.

During explicitly requested workflow maintenance, use meaningful repeated
corrections to improve the responsible location or mechanism and remove
superseded instructions. Do not create a new
skill for a rule that belongs in this profile or a new permanent ledger for a
small task.
