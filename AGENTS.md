# AGENTS.md

Pinax: free, open-source macOS (26+, Apple Silicon) SwiftUI app that finds disk clutter and tidies Downloads. Everything it removes goes to the Trash and is undoable. Version in `VERSION`. Bundle id `com.duchuynguyen93.pinax`.

## Commands

```sh
swift build                       # debug build
swift test                        # core tests
./build.sh                        # release Pinax.app (arm64, ad-hoc signed)
./build.sh dmg                    # dist/Pinax-<version>-arm64.dmg, .zip, SHA256SUMS.txt
./build.sh qa                     # release Pinax.app with the PINAX_QA_* / PINAX_OPEN hooks (never ship it)
# The PINAX_QA_* / PINAX_OPEN variables below work only in debug builds or a `./build.sh qa` app. Read them via QAEnv.
PINAX_SMOKE=1 swift test          # opt-in: read-only scan of the real home
PINAX_REAL_TRASH_QA=1 swift test  # opt-in: real Trash, only files it creates (pinax-qa-*)
PINAX_PERF=1 swift test           # opt-in: 10k-file listing benchmark
PINAX_OPEN=<dir> Pinax.app/Contents/MacOS/Pinax   # QA: first window opens <dir>, no window restoration
PINAX_QA_TRANSFER=<srcPath>:<destDir> Pinax.app/Contents/MacOS/Pinax   # QA: enqueue a copy of srcPath into destDir ~1s after the first window opens
PINAX_QA_DUAL=<dir> PINAX_OPEN=<dir> Pinax.app/Contents/MacOS/Pinax   # QA: first window opens dual pane, right pane at <dir>
PINAX_QA_WORKSPACES=<file>        # QA: read/write workspaces from <file> instead of the real workspaces.json
PINAX_QA_SECTION=uninstall Pinax.app/Contents/MacOS/Pinax   # QA: first window opens on a Pinax section (uninstall|smartClean|downloads|spaceMap|history)
PINAX_QA_UNINSTALL_APP=<path.app> PINAX_QA_SECTION=uninstall Pinax.app/Contents/MacOS/Pinax   # QA: Uninstall view preselects that app
PINAX_QA_SPACEMAP=<dir> Pinax.app/Contents/MacOS/Pinax   # QA: first window opens Space Map and scans <dir>
PINAX_SMOKE=1 swift test --filter spaceMapRealHome   # read-only Space Map scan of the real home, prints time and top folders
PINAX_QA_NOCLONE=1                # QA: transfers use real copyfile instead of APFS clone (to see progress)
PINAX_QA_SEARCH=<folder|subfolders>:<query> PINAX_OPEN=<dir> Pinax.app/Contents/MacOS/Pinax   # QA: first window starts a search (This Folder | Subfolders) after the folder loads
PINAX_QA_BATCH_RENAME=<1|format|replace|add|case> PINAX_OPEN=<dir> Pinax.app/Contents/MacOS/Pinax   # QA: first window selects all items and opens the batch rename sheet in that mode with sample values after the folder loads
PINAX_QA_PREVIEW=1 PINAX_OPEN=<file|dir> Pinax.app/Contents/MacOS/Pinax   # QA: preview pane on (not saved to prefs); a file path also selects that file
PINAX_QA_TAG=<tag name, e.g. Red> PINAX_OPEN=<dir> Pinax.app/Contents/MacOS/Pinax   # QA: first window shows the files carrying that Finder tag (Spotlight, home scope) after the folder loads
PINAX_QA_SCRIPT=<cut|rename|tag|expand> PINAX_OPEN=<dir> Pinax.app/Contents/MacOS/Pinax   # QA: ~1s after the folder loads, runs a scripted scenario through the real model functions (cut/rename/tag/expand; see Browser/QAScript.swift), logs `[Pinax QA] ...` to stderr ending in DONE or FAIL; undo only touches the batch it created. PathGuard refuses /tmp (/private), use a folder under $HOME such as ~/PinaxQA
PINAX_QA_GROUP=kind|modified   # QA: list/icon view start grouped by Kind or Date Modified (not saved to prefs)
PINAX_PERF_LOG=1                  # app prints navigation -> table reload timings to stderr
```

## Repo map

- `Sources/PinaxCore/` logic, no UI: Models, Context, Safety (PathGuard), Scan, Rules, Selection, Tidy, Journal (Executor), Permissions, Apps (AppFootprint, InstalledBundleIndex, TeamID), Space (SpaceScanner fts walk, SizeNode tree), Search (NameMatcher, SpotlightPredicate, NameSearch fts), Browse (BatchRename, DirectoryLister, FileItem, FileSort, FileOps, Transfer (copyfile copy/move + conflicts), WorkspaceStore, GitStatus, PathCompletion, DirectoryWatcher).
- `Sources/Pinax/` SwiftUI: Browser (WindowModel with one or two panes, list/icon views, drag and drop, path bar, thumbnails, context menu), Transfers (queue + progress strip), Integration (OpenRouter for Open With / `pinax://` / Services, HotKey, ExternalApps), ViewModels (incl. UninstallModel, SpaceMapModel), Views (incl. UninstallView, SpaceMapView), `Loc.swift`/`Texts.swift` for bilingual strings.
- `Tests/PinaxCoreTests/` Swift Testing suites.
- `docs/ARCHITECTURE.md` design; `docs/plans/` one plan per milestone.
- `build.sh`, `VERSION`, `CHANGELOG.md`, `GUIDE.md`, `CONTRIBUTING.md`.

## Hard safety rules

Full contract: `docs/ARCHITECTURE.md#safety-contract`. Never break:

1. Delete only via `Trasher` (`FileManager.trashItem`) called from `Executor`. Never `removeItem` on user files.
2. Re-validate each item (exists, size and mtime equal to scan) right before acting.
3. Every path passes `PathGuard`; never touch `~`, `~/Library`, standard home folders, Trash, iCloud containers, `com.apple.*` apps, Pinax.
4. Do not follow symlinks; skip iCloud placeholders.
5. One item failing must not fail the batch; journal before reporting success. One exception: a two-step batch rename (swaps, chains) is all-or-nothing, because its items depend on each other.
6. nil last-used means unknown, never "old".
7. After any change, this must show only `Trasher.swift` and the empty-directory exception in `Executor.swift`:
   `grep -rn "removeItem\|trashItem" Sources`

## Conventions

- Core has no UI imports and no localization; UI text is `L("en","vi")` with both languages.
- Swift 5 language mode, macOS 26 only; no `@available` shims.
- Match surrounding code style and comment density. Do not add dependencies.
- Plans live in `docs/plans/`, one file per milestone. Write the plan before coding.

## Definition of done

- `swift build` and `swift test` green.
- `./build.sh` works; launch `Pinax.app` and visually check the affected screens (tests do not catch layout bugs).
- `CHANGELOG.md` updated; docs updated if behavior changed.

## Do not

- Add Empty Trash or any irreversible action without an explicit design in `docs/plans/`.
- Try to register Pinax as the default folder viewer (`public.folder` default handler, `NSFileViewer`): macOS 27 refuses it, see `docs/plans/M2-file-browser.md` §0.
- Drive the UI with synthetic keystrokes or clicks (cliclick, AppleScript `key code`): focus can move and the keys land in another app. Screenshot with `screencapture -l <windowID>` and ask a human for interactive checks.
- Commit `dist/`, `.build/` or `Pinax.app`.
- Change safety behavior without updating tests and the contract.
