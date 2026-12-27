# Working on Tide

The app is called **Tides** since 0.9.1 (all visible text). Bundle IDs, the
iCloud container (`iCloud.app.tide.Tide.v2` since 0.10.1; the Mac app uses the
iPhone app's bundle ID), targets, the module, data and sync file names stay `Tide`:
renaming them would lose or orphan data. The label
under the iPhone icon (`CFBundleDisplayName`, app and TideControls) is `Tide`
since 0.9.2: App Store Connect rejects "Tides" there (error 90129).

## How we work

- **Plan first, build only on "run".** When the owner asks for features or
  changes, write up the plan (what, where, open questions) and wait. Start
  changing code only after they say **run**.
- **Small fixes: plan and run together.** For small fixes (a bug, a text or
  layout tweak) write a two-line plan and build in the same turn; wait for
  **run** only for new features or anything touching data, schema or totals.
- **Never leave out what was asked.** When the owner tells you to include
  something in a release, build all of it. If part of it truly can't be done
  (needs a paid account, can't be tested here, a platform limit), say so
  *before* building and ask; never silently defer or shrink it.
- **Release in batches.** Collect related fixes into one release instead of
  one release per fix; the version bump, docs and CI wait cost the same each
  time. Say so when a fix is small enough to wait for the next release.
- **Keep sessions short.** One release (or a few small ones) per session;
  this file carries the context, so a fresh session loses little.
- **Every release bumps the version** in all of these, together:
  - `MARKETING_VERSION` (and `CURRENT_PROJECT_VERSION`, the build number) in
    `Tide.xcodeproj/project.pbxproj` — app, test and TideControls targets
  - `CHANGELOG.md` (new section at the top)
  - the version line in `README.md`
  - `docs/PLAN.md` roadmap status
  - a line in `.github/release-tags.txt` (`v<version> <commit>`) once the
    release commit is green. Neither this environment nor the workflow token
    can push tags (GitHub blocks tags on commits with workflow files), so the
    owner creates them on GitHub → Releases; the CI step only tries and warns.
- The app shows its version via `AppInfo` (Settings → About, Home footer).

## Checking CI (required before calling a release done)

This container has no Swift or Xcode, so the only real build and test is the
GitHub Actions run, which starts on every push to any branch. Pushing is not
the end: wait for the run and read its result.

- Find the run: `gh api "repos/Rainmaker07/budget/actions/runs?branch=<branch>&per_page=1" --jq '.workflow_runs[0] | "\(.head_sha) \(.status) \(.conclusion) \(.id)"'`
- Wait (run in the background, 30 s steps) until `head_sha` is your commit and
  status is `completed`, then read `conclusion`.
- On failure, get the job id from `.../actions/runs/<id>/jobs`, download
  `.../actions/jobs/<jobid>/logs` to a file and grep it for
  `error:|✘|TEST SUCCEEDED|TEST FAILED`. Fix, push, wait again.
- Use `gh api` (REST) only; `gh pr` / `gh run` porcelain is refused here.
- Mac speed work: the Mac job times tab switches (`TABTIMING`) and prints a
  `sample` profile summary of the main thread (`.github/scripts/profile_summary.py`).
  A commit message containing `[mac-profile]` skips the iPhone job for quick
  measuring rounds; a release commit must not carry it. Artifacts can't be
  downloaded from this container, so read results from the job log.
- Only when the run is green: add the `.github/release-tags.txt` line.
- Common traps: test helper structs touching Core Data helpers need
  `@MainActor`; test files using SwiftUI types need `import SwiftUI`; tests
  must not assume the newest schema is `TideModel.history.first` (look old
  versions up by `versionIdentifiers`) or `currentVersion == N` (use `>=`).

## Branches

`main` is the branch the owner builds in Xcode (and the repo default). Each
chat works on its own `claude/...` branch. When a release is green (see
above), merge `origin/main` into your branch, push it, then
`git push origin HEAD:main`. The owner has explicitly allowed chats to push
green releases to `main`. Never push unfinished or red work to `main`.

## Rules from the owner

- **AI stays on-device.** No Claude, OpenRouter or other cloud AI
  integration in the app. Only Apple's on-device models, and only when the
  roadmap says so. Don't change the roadmap order for this.
- **Never commit the owner's real data.** Uploaded CSV exports (Trading 212,
  Revolut, Sparkasse) and screenshots are format reference only. Tests and
  demo data use synthetic values; keep real files out of the repo and out of
  commit history.

## Project facts

- Native iOS 27 and macOS 27 (since 0.6.0), SwiftUI + Liquid Glass. The
  **TideMac** target compiles the same `Tide/` and `Shared/` folders; Mac-only
  code lives in `Tide/Mac/` inside `#if os(macOS)`. Shared views must build on
  both: use the wrappers in `Tide/DesignSystem/PlatformCompat.swift`
  (`.inlineTitle()`, `.tideKeyboard(_:)`, `.tideCapitalization(_:)`,
  `.tideLeading` / `.tideTrailing` toolbar placements, `.tideFullScreenCover`)
  instead of iPhone-only modifiers, and put anything else iPhone-only in
  `#if os(iOS)`. CI's "Mac app build" job must be green too.
- **Add tiles stay beside their tiles.** A row of tiles ending in an "add"
  tile (New goal, …) uses `TileWrap` (`Tide/DesignSystem/TileWrap.swift`):
  the add tile wraps onto its own line only when there's truly no room.
  Make whole tiles and buttons clickable, not just their text
  (`.contentShape` on the label).
- Pure logic lives in `Packages/TideKit` (no Core Data/SwiftUI) with Swift
  Testing tests; app-level tests live in `TideTests/`.
- Core Data schema is built in code (`Tide/Persistence/TideModel.swift`).
  **Never edit an old schema version** — add a new version and keep the old
  one so `StoreMigrator` can upgrade existing stores. Follow the CloudKit
  rules noted there (optional attributes or defaults, optional inverse
  relationships, no unique constraints).
- Xcode uses folder-synced groups: new files under `Tide/`, `TideTests/` or
  `TideControls/` (the Control Center extension) are picked up without editing
  the project file. Info.plist additions live in `Config/`; code used by both the app and the
  extension (the Control Center intents) lives in `Shared/`.
- **Starting:** `Launcher` (`Tide/App/Launcher.swift`) decides what's shown
  first (budget, welcome, waiting for iCloud, a problem). Reading must never
  create a household: use `HouseholdBootstrap.existing`; only the welcome
  screen's choice calls `create`.
- **Widgets** (iPhone, in the TideControls extension) read `WidgetSnapshot`
  (`Shared/`) from the App Group `group.app.tide.Tide`; `WidgetFeed` writes it.
  Their views are in `Shared/WidgetViews.swift` so CI can screenshot them.
- **Settings keys** are all in `SettingsKey` (`Tide/App/AppSettings.swift`).
  Never change a key's text. A new setting also gets a line in
  `SettingsItem.all` (the search in Settings).
- **Reads and animations:** fetch with `context.readAll` / `countAll` (errors
  are reported), animate with `withTideAnimation` / `.tideAnimation` (Reduce
  Motion).
- CI (`.github/workflows/ios.yml`) runs on GitHub macOS runners: TideKit
  tests, app build + tests, simulator screenshots (published to the
  `ci-screenshots` branch), and release tags. If the runner lacks Xcode 27
  it tests against the newest SDK it has.
- Launch arguments for demos/screenshots: `-demo YES`, `-tab`, `-quickadd YES`,
  `-mode everyDollar`, `-activity places`, `-detail YES`, `-sheet settings|categories`,
  `-scrollBottom YES`, `-portfolio YES`, `-subscriptions YES`, `-monthly YES`,
  `-icons YES` (with `-sheet settings`), `-welcome YES`, `-partner YES`,
  `-widgets YES`, `-report recap|yearRecap`; tabs: `home|activity|plan|wealth|reports`
  (`-tab plan` for the Plan tab).
