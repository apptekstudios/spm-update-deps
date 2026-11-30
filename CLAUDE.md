# SPM Update Script

A CLI tool for viewing and updating Swift Package Manager dependencies in Xcode projects (`.xcodeproj/project.pbxproj`) and `Package.swift` files. It is designed for both humans (tables, interactive mode) and agents (TSV/JSON output, bulk decisions).

## Project Structure

```
Package.swift                                  # no dependencies; library + executable + tests
Sources/spm-update/main.swift                  # entry point
Sources/SPMUpdateCore/CLI.swift                # arg parsing, command dispatch (check/apply/update/interactive), help
Sources/SPMUpdateCore/Model.swift              # shared types (Requirement, Dependency, Manifest, Analysis)
Sources/SPMUpdateCore/SemVer.swift             # SemVer 2.0 + SwiftPM-style tag normalization
Sources/SPMUpdateCore/Requirement.swift        # requirement formatting, satisfies(), bumpRequirement(), identity
Sources/SPMUpdateCore/PackageSwift.swift       # Package.swift scanner (comment/string aware, UTF-8 bytes) + span-based editor
Sources/SPMUpdateCore/Xcode.swift              # pbxproj: scans package-reference objects (no full parse) + surgical block edits
Sources/SPMUpdateCore/Discovery.swift          # finds manifests; Package.resolved (v1/v2/v3)
Sources/SPMUpdateCore/Versions.swift           # tag fetching (git v2 over HTTP, git ls-remote fallback), cache, analysis
Sources/SPMUpdateCore/Apply.swift              # decision parsing, validation (all-or-nothing), writing
Sources/SPMUpdateCore/Output.swift             # table / tsv / json renderers (JSON written by hand: ordered keys)
Sources/SPMUpdateCore/Interactive.swift        # termios prompts for -i and write confirmation
Tests/SPMUpdateCoreTests/                      # XCTest; EndToEndTests runs the binary against local git repos
skills/spm-update/SKILL.md                     # the agent skill (Agent Skills format, published via skills.sh)
skills/spm-update/scripts/install.sh           # installs the release binary (checksum-verified) when it is missing
.claude/skills/spm-update                      # symlink to skills/spm-update, so Claude Code loads it in this repo
```

## Commands

```bash
swift build                  # debug build
swift test                   # all tests (unit + end-to-end)
swift run spm-update [path]  # run in development
swift build -c release       # release binary: .build/release/spm-update
```

## Key Behaviors

- `check` (default) shows the newest patch/minor/major versions above the baseline. The baseline is the version in `Package.resolved` when it satisfies the requirement; otherwise it is the requirement's lower bound.
- `apply Pkg@target…` / `--plan` applies per-package decisions; `update` bulk-updates within majors (`--major` / `--level` to change that). In a terminal with no level given, `update` asks whether to include the held-back majors; `-i` always lists Minor and Major (greyed out when nothing is newer). Enter never defaults to a breaking step. Requirement kinds are preserved. Branch/revision pins change only when given an explicit version.
- Manifests are found in subfolders too (depth 6, skipping `.build`, `Pods`, `DerivedData`, …); `--shallow` keeps to the top level. A folder's own manifests are listed before its subfolders'.
- `--resolve` (apply/update/-i) runs `xcodebuild -resolvePackageDependencies` (through the owning workspace and its first scheme, else `-project`) and `swift package resolve` (only packages with their own Package.resolved) after writing. Any Package.swift change re-resolves every project, since local packages feed their Package.resolved. Exit 3 means written but a resolve failed.
- Edits replace only the requirement text (Package.swift argument span / pbxproj `requirement = {}` block; a block written on one line stays on one line).
- Tags for http(s) URLs come from one git protocol v2 `ls-refs` request: URLSession on macOS, a `curl` process on Linux (swift-corelibs URLSession runs requests through one queue and was ~2x slower). On any HTTP failure (401 for private repos, old servers), and for ssh/file URLs, the tool falls back to `git ls-remote` with `GIT_TERMINAL_PROMPT=0`, so credential helpers still work. Blocking subprocesses run on dedicated threads, never the CPU-sized dispatch pool. `SPM_UPDATE_GIT_ONLY=1` forces git. Lookups run 16 at a time (`--jobs`) and are cached for 10 minutes, including "not found"/auth failures (`SPM_UPDATE_CACHE_DIR` overrides the location).
- Version semantics mirror SwiftPM (see `reports/SwiftPM versioning semantics audit.md`): tags parse like `Version(tag:)` (lowercase `v` only, `1.2` → `1.2.0`); `@swift-X[.Y[.Z]]` tags for the local toolchain (`swift --version`, run only when such tags exist; `SPM_UPDATE_SWIFT_VERSION` overrides) replace the plain ones; `satisfies()` ports TSC's `Range.contains(version:)` prerelease rules; identity and URL comparison port `PackageIdentityParser` / `CanonicalPackageLocation`. A workspace that references an `.xcodeproj` owns its Package.resolved.
- Prerelease versions are excluded unless `--include-prerelease` is given, or the baseline is itself a prerelease (then later prereleases of that version count). A prerelease requirement (`from: "5.0.0-beta"`) whose release is out is always flagged, even if Package.resolved already has the release, so manifests move off beta/rc.
- Size and speed matter: the release binary is ~2 MB with no package dependencies, startup ~10ms, and lookups dominate. Keep it dependency-free; don't parse whole pbxproj files (that cost up to ~1s on large projects).
- Output is byte-for-byte stable (table/tsv/json); agents and scripts parse it. Change it deliberately and update tests.
- Non-TTY output never contains ANSI codes or prompts. Keep agent-facing output terse: it is optimized for token efficiency.

## Releasing

1. Bump `toolVersion` in `Sources/SPMUpdateCore/CLI.swift` and merge.
2. `git tag v<version> && git push origin v<version>`.

`.github/workflows/release.yml` checks that the tag matches `toolVersion`, then publishes a GitHub Release:
- a macOS universal tarball;
- fully static Linux x86_64 and aarch64 tarballs (Swift Static Linux SDK, musl; ~55 MB, because Foundation embeds ICU);
- `spm-update.rb` (the Homebrew formula, generated by `scripts/make-formula.sh`).

If the `HOMEBREW_TAP_TOKEN` secret is set, the formula is also pushed to the tap repo (the `HOMEBREW_TAP` variable, default `apptekstudios/homebrew-tap`).

`scripts/make-core-formula.sh` prints the homebrew-core style formula, which builds from source (homebrew-core does not take prebuilt binaries). The `homebrew-source` job in `ci.yml` installs it with `--build-from-source`, then runs `brew test`, `brew audit --strict`, `brew style` and `brew linkage --test` on macOS and Linux, so it is ready to submit to Homebrew/homebrew-core once the project meets Homebrew's notability bar.

`build.yml` runs on every PR. It builds all three artifacts, runs each Linux binary on its own architecture, and installs the formula from the local tarballs with `brew install` + `brew test` on macOS and Linux. The static SDK pinned in `build.yml` must match the Swift image version.

## Agent skill

`skills/spm-update/` is published through [skills.sh](https://skills.sh): `npx skills add apptekstudios/spm-update-deps` copies the whole directory into the user's agent. Keep it self-contained, since it is installed into projects that don't have this repo:
- `SKILL.md` follows the [Agent Skills spec](https://agentskills.io/specification). `name` must match the directory name, and `description` must stay under 1024 characters.
- Keep it in sync with the CLI when flags or output change.
- `scripts/install.sh` reads the release asset names (`spm-update-<v>-<target>.tar.gz`) and `SHA256SUMS`, so renaming either in `release.yml` breaks it.

CI validates the skill with `skills-ref`, checks that `npx skills add` finds it, and runs `install.sh` against the built tarballs.

## Development

- Swift 5.9+ tools version, macOS 13+, no external packages. Code must build on macOS and Linux (`#if canImport(...)` where they differ).
- `swift test` before claiming anything works; the end-to-end tests drive the real binary.
