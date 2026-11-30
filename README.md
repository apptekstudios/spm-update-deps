# spm-update

[![skills.sh](https://skills.sh/b/apptekstudios/spm-update-deps)](https://skills.sh/apptekstudios/spm-update-deps)

Check and update Swift Package Manager dependencies in `Package.swift` manifests and Xcode
projects (`.xcodeproj`). It works well for people at a terminal and for coding agents.

## Features

- **Package.swift and Xcode projects:** finds every manifest in a folder and its subfolders, so an app and its local packages (`Modules/*`) are checked in one run. `--shallow` looks only at the top level.
- **Patch, minor and major steps:** every package lists the newest patch, minor and major version available. The non-breaking and breaking options are visible side by side.
- **Resolved versions:** reads `Package.resolved`, so "outdated" is measured against the version you actually build with.
- **Per-package decisions in one command:** `spm-update apply Alamofire@minor Kingfisher@8.1.0`, or a JSON plan file. Every decision is validated first, so a bad one means nothing is written.
- **Minimal edits:** only the requirement text changes. Your formatting, comments, extra arguments such as `traits:`, and the requirement style (`from:` vs `.upToNextMajor(from:)`) are kept. Xcode projects get a few-line diff, not a re-serialized file.
- **Requirement kinds are preserved:** an exact pin stays exact, a range stays a range, and branch/revision pins are never changed without an explicit version.
- **Output formats:** a colored table and interactive mode for people; compact TSV and JSON for agents and scripts.
- **Fast lookups:** tags come from a single HTTP request per repository (git protocol v2), 16 in parallel. `git ls-remote` is the fallback for SSH and private repositories, so your credentials still work. Lookups never hang on prompts and are cached for 10 minutes. A 146-manifest repo with 210 dependencies checks in about a second, and cached runs take tens of milliseconds.
- **Prerelease aware:** if you're on a beta or rc (`from: "5.0.0-beta"`) and the release is out, it's flagged so you move to the real release. A release older than the version you already resolved (say 2.0.0 when you're on 2.1.0-beta.1) is never offered.

## Installation

### Homebrew (macOS and Linux)

```bash
brew install apptekstudios/tap/spm-update
```

### Prebuilt binaries

Each [release](https://github.com/apptekstudios/spm-update-deps/releases) has:

| Asset | Runs on |
|---|---|
| `spm-update-<version>-macos-universal.tar.gz` | macOS 13+, Apple silicon and Intel |
| `spm-update-<version>-linux-x86_64.tar.gz` | any x86_64 Linux: fully static, no Swift or libc requirements |
| `spm-update-<version>-linux-aarch64.tar.gz` | any arm64 Linux, also fully static |

```bash
curl -L https://github.com/apptekstudios/spm-update-deps/releases/latest/download/spm-update-<version>-linux-x86_64.tar.gz | tar -xz
./spm-update --version
```

At runtime the tool needs `git`, and on Linux also `curl`, on your `PATH`.

### From source

Requires Swift 5.9 or later.

```bash
swift build -c release            # .build/release/spm-update
```

## Usage

### Check

```bash
spm-update                    # current directory
spm-update path/to/project
spm-update --shallow .        # don't search subfolders
```

```
Package.swift
──────────────────────────────────────────────────────────────────────────────────────
 Package               │ Requirement │ Resolved │ Patch │ Minor  │ Major  │ Status
──────────────────────────────────────────────────────────────────────────────────────
 Alamofire             │ ^5.0.0      │ 5.8.1    │ —     │ 5.12.2 │ —      │ minor update
 Kingfisher            │ ~7.0.0      │ —        │ —     │ 7.12.0 │ 8.13.0 │ major update
 swift-log             │ ^1.4.0      │ —        │ 1.4.4 │ 1.16.1 │ —      │ minor update
 swift-argument-parser │ branch:main │ —        │ —     │ —      │ —      │ pinned (latest 1.8.2)
──────────────────────────────────────────────────────────────────────────────────────

3 outdated (1 major, 2 minor)
1 pinned to a branch/revision

Next steps:
  spm-update update                  # apply non-breaking updates
  spm-update apply Kingfisher@major  # apply breaking updates
  spm-update -i                      # choose interactively
```

- **Requirement**: what the manifest allows. `^` is upToNextMajor, `~` upToNextMinor and `=` exact; ranges show as `>=a <b`, and pins as `branch:x` or `rev:x`.
- **Resolved**: the version locked in `Package.resolved`, if there is one.
- **Patch / Minor / Major**: the newest version at each step above the resolved version (or above the requirement's lower bound).

Options: `--outdated` (only the rows that need attention), `--versions[=N]` (list newer versions), `--urls`, `--include-prerelease`, `--fail-on-outdated` (exit 2, for CI), `--jobs N` (parallel lookups, default 16).

Versions follow SwiftPM's rules:

- **Tags:** `1.2.3`, `v1.2.3` and `1.2` (read as `1.2.0`) count; `V1.2.3`, `1` and prefixed tags such as `release/1.0` don't.
- **Swift-specific tags:** if a repository has tags for your Swift version (`1.2.0@swift-6`, `@swift-6.0` or `@swift-6.0.3`), only those count, as in SwiftPM. The version comes from `swift --version`, which runs only when such tags exist. `SPM_UPDATE_SWIFT_VERSION=6.0` overrides it.
- **Prereleases in ranges:** a prerelease is in range only when the requirement itself names a prerelease, so `2.0.0-beta` is never inside `..<2.0.0`.
- **Unresolvable requirements:** a requirement that no tag satisfies, or a repository with no version tags, is shown as an error, because SwiftPM can't resolve it either.
- **Which Package.resolved:** for an `.xcodeproj` that a workspace references (`App.xcworkspace` next to it, or one folder up), the workspace's `Package.resolved` is used, since that is the one Xcode updates when the workspace is open. Otherwise the project's own file is used. This assumes the workspace is what your team opens: Xcode reads and writes only the opened container's file, so `xcodebuild -project` builds use the project's own copy and ignore the workspace's.
- **Version literals:** the version strings written in `Package.swift` need three parts and no prefix, even though tags may be `v1.2.3` or `1.2`. `from: "1.2"` or `exact: "v1.2.3"` stops the manifest from loading, so it shows as `error: invalid version "1.2" (Package.swift needs 1.2.0)`. Fix it with an explicit version, for example `apply Pkg@1.2.0`. Xcode accepts `1.2` in a `.pbxproj`, so there it is read as `1.2.0`.
- **Old manifests:** `exact:` needs tools version 5.6, so older manifests get `.exact("1.2.3")` instead.
- **Not checked:** the tool reads tags only. A tag whose `Package.swift` needs a newer Swift than yours is still listed.

### Interactive

```bash
spm-update -i
```

Steps through each outdated package and lets you pick Patch, Minor, Major or Skip. Minor and Major are always listed, greyed out when there is nothing newer, so you can see whether a breaking update exists. The newest non-breaking step is highlighted. It shows the planned changes and asks before writing.

### Apply decisions

```bash
spm-update apply Alamofire@minor Kingfisher@major swift-log@1.6.0
spm-update apply Kingfisher@=8.1.0          # ^ ~ = prefix changes the requirement kind
spm-update apply swift-argument-parser@1.5.0  # replace a branch pin with ^1.5.0
spm-update apply --plan decisions.json --dry-run
```

| Target | Meaning |
|--------|---------|
| `patch` | newest version in the current minor (`1.2.x`) |
| `minor` | newest version in the current major (`1.x`) |
| `major`, `latest` | newest version overall |
| `1.4.2` | that exact tag (`--force` allows untagged versions and downgrades) |

Packages are matched by name, by identity (case-insensitive) or by repository URL. A decision applies to every manifest that contains the package, unless you pass `--manifest <path>`.

The plan file format (also read from stdin with `--plan -`):

```json
{ "decisions": [
    { "package": "Alamofire", "target": "minor" },
    { "package": "Kingfisher", "target": "8.1.0", "requirement": "exact", "manifest": "App.xcodeproj" }
] }
```

### Bulk update

```bash
spm-update update                  # non-breaking steps only; majors are held back
spm-update update --major          # also move to newer majors (same as --level major)
spm-update update --level patch    # patch steps only
spm-update update --resolve        # then refresh Package.resolved
spm-update update --skip SomePackage --only Alamofire,Kingfisher
spm-update . update --skip Foo     # the older argument order still works
```

In a terminal, `apply` and `update` show the changes and ask before writing. When `update` holds majors back (no `--level` or `--major`), the prompt offers "Non-breaking only" or "Include majors" and names the majors. Pass `-y` to skip the prompt. Use `--dry-run` to preview without writing. The tool never edits `Package.resolved` itself; run the printed `swift package resolve` / `xcodebuild -resolvePackageDependencies` afterwards, or pass `--resolve` to `apply`/`update` to have it run them:

- each changed `.xcodeproj` is resolved through the workspace that references it (`-workspace … -scheme <first scheme>`), or with `-project` when there is none;
- each changed `Package.swift` that has its own `Package.resolved` gets `swift package resolve` (a library without one has nothing to refresh);
- a `Package.swift` change re-resolves every project and every package with a `Package.resolved`, because a local package feeds the `Package.resolved` of whatever uses it.

## For agents and scripts

Piped output has no colors, progress output or prompts. Two machine formats are available:

```bash
spm-update check --tsv --outdated     # compact, the cheapest for an LLM to read
spm-update check --json [--pretty]    # structured; empty fields are omitted
export SPM_UPDATE_FORMAT=tsv          # set a default format
```

```
#0 Package.swift
m	pkg	req	resolved	patch	minor	major	status
0	Alamofire	^5.0.0	5.8.1	-	5.12.2	-	minor
0	Kingfisher	~7.0.0	-	-	7.12.0	8.13.0	major
```

A JSON dependency looks like this. The `inRange` field means the current requirement already allows the update, so no manifest edit is needed: `swift package update <pkg>` (or Xcode's Update to Latest Package Versions) picks it up. A plain resolve keeps the existing pin.

```json
{"m":0,"name":"Alamofire","url":"https://github.com/Alamofire/Alamofire.git","req":"^5.0.0",
 "resolved":"5.8.1","status":"outdated","update":"minor","minor":"5.12.2","inRange":true}
```

`apply`/`update` print only what changed, plus a `next:` line (with `--resolve`, a `resolved <path>` or `error: resolving <path> failed: …` line per container instead). With `--json` they return `{v, dryRun?, changes:[{m,name,from,to}], skipped?, errors?, next?, resolved?:[{path,err?}]}`.

| Exit code | Meaning |
|-----------|---------|
| 0 | success |
| 1 | usage or validation error; nothing was written |
| 2 | outdated dependencies found (only with `--fail-on-outdated`) |
| 3 | changes were written, but `--resolve` failed for at least one container |

### Agent skill

[`skills/spm-update/SKILL.md`](skills/spm-update/SKILL.md) gives agents the full check → decide → apply recipe. It follows the [Agent Skills](https://agentskills.io) format, so it installs into Claude Code, Codex, Cursor, Gemini CLI, GitHub Copilot and the other agents listed on [skills.sh](https://skills.sh):

```bash
npx skills add apptekstudios/spm-update-deps
```

If the agent doesn't find `spm-update` installed, the skill tells it to install it, asking you first. It uses Homebrew when that's available; otherwise it runs the skill's `scripts/install.sh`, which downloads the release binary for the OS and CPU and checks it against the release's `SHA256SUMS`.

## Development

```bash
swift build                     # debug build: .build/debug/spm-update
swift test                      # unit and end-to-end tests (e2e uses local git repos, no network)
swift run spm-update --help
```

CI builds and tests on macOS and Linux, and reports the release binary's size.

## License

MIT. See [LICENSE](LICENSE).
