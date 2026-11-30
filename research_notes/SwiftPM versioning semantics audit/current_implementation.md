# SwiftPM versioning semantics audit: what spm-update implements today

How this was checked. I read every file under `Sources/SPMUpdateCore/` and `Tests/SPMUpdateCoreTests/`. Line numbers refer to the working tree at the time of the audit; the repo was not modified. I installed a Swift 6.0.3 toolchain in the scratchpad and used it to:
- compile all of `Sources/SPMUpdateCore/*.swift` together with a throwaway `main.swift` probe, which can call internal functions (`swiftc Sources/SPMUpdateCore/*.swift main.swift`);
- run `swift build` and `swift test` with `--scratch-path` in the scratchpad. All 72 tests passed and `git status` stayed clean;
- run the built `spm-update` binary against scratch git repos with odd tags, and against scratch Package.resolved and .xcworkspace layouts.

Results marked "probe" or "CLI run" come from those runs. The scratch files are in `/tmp/claude-0/-home-user-spm-update-deps/a7295ded-0e41-52ac-9101-871c76c6bf63/scratchpad/` (`probe/main.swift`, `p2/main.swift`, `fx/`). They are throwaway and may be cleared.

Paths below are relative to the repo root, `/home/user/spm-update-deps`.

## 1. Tag to version normalization (which tags are accepted, duplicates, peeled refs, what gets written back)

### Takeaway
All tags go through `parseVersion`, which is lenient. It accepts:
- an optional `v` or `V` prefix;
- 2 or 3 numeric components (a missing patch becomes 0);
- leading zeros in the numeric core.

After the core, the suffix must be a strictly valid SemVer `-prerelease` and/or `+build`. Build metadata is then thrown away. Tags are deduplicated by their parsed value. The tool never keeps the original tag string: it always writes the normalized `major.minor.patch[-pre]` form back to manifests.

### Cited Findings
- **Entry point.** `parseVersion` ([Sources/SPMUpdateCore/SemVer.swift:95-113](Sources/SPMUpdateCore/SemVer.swift#L95-L113)):
  - trims `.whitespaces` (spaces and tabs only, not newlines) and drops one leading `v`/`V`;
  - reads up to 3 runs of ASCII digits separated by `.` and requires at least 2;
  - requires the rest to be empty or to start with `-` or `+`;
  - rebuilds the string as `"\(n0).\(n1).\(n2 or 0)\(suffix)"` and passes it to `SemVer(strict:)`.

  So the numeric parts are re-printed as integers, which strips leading zeros, but the suffix is checked strictly.
- **`SemVer(strict:)`** ([SemVer.swift:19-36](Sources/SPMUpdateCore/SemVer.swift#L19-L36)):
  - splits off `+build` and checks it: non-empty identifiers of `[0-9A-Za-z-]` ([SemVer.swift:79-81](Sources/SPMUpdateCore/SemVer.swift#L79-L81));
  - then splits `-prerelease` at the **first** `-`. Each identifier must be non-empty and `[0-9A-Za-z-]`, and numeric identifiers may not have leading zeros ([SemVer.swift:73-77](Sources/SPMUpdateCore/SemVer.swift#L73-L77));
  - requires exactly 3 numeric parts with no leading zeros ([SemVer.swift:68-71](Sources/SPMUpdateCore/SemVer.swift#L68-L71)).
- **Build metadata is dropped.** The struct has no build field, and `description` is `major.minor.patch[-pre]` ([SemVer.swift:3-16](Sources/SPMUpdateCore/SemVer.swift#L3-L16), [SemVer.swift:43-46](Sources/SPMUpdateCore/SemVer.swift#L43-L46)).
- The doc comment says it normalizes "the way SwiftPM reads tags: optional `v` prefix, `1.2` → `1.2.0`, and numeric components read as integers (`26.09.25` → `26.9.25`, used by calendar versioning)" ([SemVer.swift:89-90](Sources/SPMUpdateCore/SemVer.swift#L89-L90)). This is the author's claim, not something verified here.
- **`parseVersion` results (probe):**

  | Input | Result |
  |---|---|
  | `v1.2.3`, `V1.2.3` | 1.2.3 |
  | `1.2` | 1.2.0 |
  | `1`, `v1` | rejected |
  | `01.2.3`, `1.02.3`, `1.2.03` | 1.2.3 |
  | `1.2.3-beta.1` | 1.2.3-beta.1 |
  | `1.2.3+build`, `1.2.3+build.5` | 1.2.3 |
  | `1.2.3-beta+exp.sha.5114f85` | 1.2.3-beta |
  | `1.2.3-rc.1+b` | 1.2.3-rc.1 |
  | `1.2-beta` | 1.2.0-beta |
  | `v1.2-rc.1` | 1.2.0-rc.1 |
  | `1.2.3-0a` | 1.2.3-0a |
  | `1.2.3--1` | 1.2.3--1 |
  | `" 1.2.3"`, `"1.2.3 "` | 1.2.3 |
  | `release/1.0`, `release-1.0` | rejected |
  | `1.2.3.4` | rejected |
  | `1.2.x`, `1.2.3a` | rejected |
  | `vv1.2.3`, `v.1.2`, `+1.2.3` | rejected |
  | `1.2.`, `1..2` | rejected |
  | `1.2.3-`, `1.2.3-01`, `1.2.3-beta_1`, `1.2.3-ß` | rejected |
  | `1.2.3-alpha..1`, `1.2.3-.` | rejected |
  | `1.2.3+`, `1.2.3+a+b`, `1.2.3-beta+` | rejected |
  | `99999999999999999999.0.0` | rejected (Int overflow) |
  | `٣.1.0` (Arabic-Indic digit) | rejected |

  Probe output: [probe/main.swift](/tmp/claude-0/-home-user-spm-update-deps/a7295ded-0e41-52ac-9101-871c76c6bf63/scratchpad/probe/main.swift).
- **Existing tests:**
  - `normalizeVersion("v1.2.3+build.5") == "1.2.3"`; `1.2.3.4` and `release-1.0` give nil ([Tests/SPMUpdateCoreTests/VersionsTests.swift:41-43](Tests/SPMUpdateCoreTests/VersionsTests.swift#L41-L43));
  - `26.09.25` reads as `26.9.25` ([VersionsTests.swift:26-32](Tests/SPMUpdateCoreTests/VersionsTests.swift#L26-L32));
  - an ls-remote list with `v1.0.1`, `1.2`, `some-release-branch` and `1.1.0^{}` gives `["2.1.0","2.0.0","2.0.0-beta.1","1.2.3","1.2.0","1.1.0","1.0.1","1.0.0"]` ([VersionsTests.swift:5-24](Tests/SPMUpdateCoreTests/VersionsTests.swift#L5-L24)).
- **Ref filtering, duplicates and peeled refs.** `versionsFromRefs` ([Sources/SPMUpdateCore/Versions.swift:10-18](Sources/SPMUpdateCore/Versions.swift#L10-L18)):
  - splits each line on tab or space and keeps only `refs/tags/*`;
  - **skips any ref ending in `^{}`** (line 14);
  - inserts the parsed `SemVer` into a `Set`, then sorts descending.

  Duplicates therefore collapse by value. Probe: refs `1.0`, `1.0.0`, `v1.0.0`, `1.0.0+build.1` and `V1.0.0` give a single `1.0.0`. `1.1.0-beta` and `1.1.0-Beta` are both kept (they are different values). A peeled-only `2.0.0^{}` with no matching plain ref is dropped. `refs/heads/4.0.0` and `refs/tags/release/5.0.0` are dropped. Space-separated `h refs/tags/3.0.0` is accepted.
- **Peeled refs never reach the parser in practice:**
  - git fallback: `git ls-remote --tags --refs` ([Versions.swift:200](Sources/SPMUpdateCore/Versions.swift#L200)). `--refs` suppresses peeled lines;
  - HTTP path: the `ls-refs` body only sends `ref-prefix refs/tags/` and no `peel` argument ([Versions.swift:33-34](Sources/SPMUpdateCore/Versions.swift#L33-L34)). The response parser rejects any line that isn't `<40-64 hex> refs/tags/...` ([Versions.swift:51-52](Sources/SPMUpdateCore/Versions.swift#L51-L52));
  - CLI run: a repo with annotated tags listed only non-peeled refs.
- **The original tag string is not kept.** `TagResult.versions([SemVer])` holds only the values ([Versions.swift:3-6](Sources/SPMUpdateCore/Versions.swift#L3-L6)). The on-disk cache stores `v.map(\.description)` and reloads it with `SemVer(strict:)` ([Versions.swift:265](Sources/SPMUpdateCore/Versions.swift#L265), [Versions.swift:280](Sources/SPMUpdateCore/Versions.swift#L280)).
- **Written text is always the normalized `description`.** `bumpRequirement` uses `let v = version.description` ([Sources/SPMUpdateCore/Requirement.swift:59](Sources/SPMUpdateCore/Requirement.swift#L59)).
  - CLI run: the only `2.x` tag is `02.0.0`, and `apply Dup@latest` wrote `^2.0.0`.
  - E2E test: tag `v2.0.0` is written as `.upToNextMajor(from: "2.0.0")` ([Tests/SPMUpdateCoreTests/EndToEndTests.swift:229-237](Tests/SPMUpdateCoreTests/EndToEndTests.swift#L229-L237)).
  - Probe: `from: "v1.0"` bumped to tag `v2.0.0` becomes `from: "2.0.0"`.
- **Explicit targets and spelling:**
  - an explicit `apply` target is also parsed leniently: `X@v2.0` against tag `v2.0.0` gives `^2.0.0`, and `X@1.1` gives `^1.1.0` (probe, via [Sources/SPMUpdateCore/Apply.swift:154](Sources/SPMUpdateCore/Apply.swift#L154));
  - `sameRequirement` compares normalized strings, so `=v1.0.0` equals `=1.0.0` and `^1.0` equals `^1.0.0` ([Requirement.swift:75-85](Sources/SPMUpdateCore/Requirement.swift#L75-L85); probe). An explicit target equal to the current requirement in meaning is skipped as "unchanged", which keeps the author's spelling.

### Inferences
- Because the tool writes the normalized version instead of the tag name, these cases depend on whether SwiftPM maps the normalized version back to that tag:
  - repos tagged `v1.2.3`, which the tool writes as `1.2.3`;
  - repos tagged `1.2`, written as `1.2.0`;
  - zero-padded tags such as `26.09.25`, written as `26.9.25`;
  - tags with build metadata such as `1.4.0+build`, written as `1.4.0`.

  The `exact:` and `.exact()` kinds are the most sensitive to this.
- `1.2-beta` → `1.2.0-beta` (two components plus a prerelease) is accepted. Whether SwiftPM accepts this tag form is an open question.
- The prerelease split is at the first `-` in the remainder, so `1.2.3--1` gives the prerelease identifier `-1`. This matters for comparison (section 2).

### Gaps
- Not checked: whether SwiftPM accepts `V` (uppercase), leading-zero cores, two-component prerelease tags, or build-metadata tags, and how it chooses between duplicate tags (`1.0` vs `1.0.0` vs `v1.0.0`) for one version. That is outside this code-reading scope.
- The tool does not record which duplicate tag a version came from, so no tie-break exists to compare against SwiftPM's.

## 2. SemVer precedence: prerelease comparison and build metadata

### Takeaway
Precedence follows SemVer 2.0 in the normal cases: numeric before alphanumeric, ASCII-lexical order for alphanumeric identifiers, and a shorter identifier list sorts first. Build metadata is discarded during parsing, so it plays no part in equality, hashing or ordering. One edge case is wrong: hyphen-led numeric-looking identifiers such as `-1` are compared as negative integers.

### Cited Findings
- **`<` operator** ([SemVer.swift:48-66](Sources/SPMUpdateCore/SemVer.swift#L48-L66)):
  - compares major, minor, then patch;
  - a release is greater than any prerelease of the same core;
  - prerelease identifiers are compared pairwise with `Int(x)`/`Int(y)`. Both numeric: integer compare. Numeric vs alphanumeric: numeric is lower. Both alphanumeric: Swift `String <`;
  - if all shared identifiers match, the shorter list is lower.
- Equality and hashing are synthesized over `major`, `minor`, `patch` and `prerelease` ([SemVer.swift:5-9](Sources/SPMUpdateCore/SemVer.swift#L5-L9)), and there is no build field.
- **Probe, the SemVer spec's example chain:** each step of `1.0.0-alpha` < `-alpha.1` < `-alpha.beta` < `-beta` < `-beta.2` < `-beta.11` < `-rc.1` < `1.0.0` is true.
- **Probe, other edge cases:**
  - `1.0.0+a == 1.0.0+b` → true; `1.0.0 == 1.0.0+b` → true;
  - `1.0.0-Beta < 1.0.0-alpha` → true (ASCII uppercase sorts before lowercase);
  - `1.0.0-a10 < 1.0.0-a9` → true (lexical);
  - `1.0.0-1 < 1.0.0-a` → true;
  - `1.0.0-alpha < 1.0.0-alpha.0` → true;
  - `1.0.0-rc.01` → rejected.
- **Suspicious:** `Int("-1")` is `-1`, so the identifier `-1` is treated as numeric. Probe: `1.0.0--1 < 1.0.0-0` is **true** and `1.0.0-0 < 1.0.0--1` is false. Under SemVer 2.0, `-1` is an alphanumeric identifier (it contains a hyphen), so `0` should sort before `-1`. The same applies to any identifier `Int()` accepts with a leading `-`.
- Existing tests cover `alpha < alpha.1 < alpha.beta`, `beta.2 < beta.11`, `rc.1 < 1.0.0`, and the rejection of `01.0.0` and `1.0.0-01` ([VersionsTests.swift:34-44](Tests/SPMUpdateCoreTests/VersionsTests.swift#L34-L44)).

### Inferences
- Because build metadata is dropped, two tags that differ only in build metadata merge into one version (section 1). An explicit target `2.0.0+other` matches an existing tag `2.0.0+build` (probe: `apply X@2.0.0+other` gives `^2.0.0` with no error).

### Gaps
- Not checked: whether SwiftPM's `Version` compares the same way in the `-1` case and in mixed-case identifiers. Its source was out of scope.

## 3. Requirement model: Package.swift forms, pbxproj kinds and unrecognized forms

### Takeaway
There are five recognized kinds:
- `upToNextMajor` (from `from:` or `.upToNextMajor(from:)`);
- `upToNextMinor`;
- `exact` (from `exact:` or `.exact()`);
- a string-literal range `"a"..<"b"` or `"a"..."b"`;
- `branch` and `revision`.

Each must take a plain string literal. Anything else becomes `.unknown(rawText)`, shown as a "variable or unsupported syntax" error and never edited. `path:` dependencies are `local`, and `id:` dependencies are `registry`, which is unsupported. In pbxproj, the six Xcode `kind` values map one-to-one, and Xcode's `versionRange` is read as half-open.

### Cited Findings
- **Data model.** `Requirement` is `.version(VersionKind, String)`, `.range(lower:upper:closed:)`, `.branch`, `.revision` or `.unknown(String)`, where `VersionKind` is `upToNextMajor`, `upToNextMinor` or `exact` ([Sources/SPMUpdateCore/Model.swift:1-22](Sources/SPMUpdateCore/Model.swift#L1-L22)). Version strings are stored raw (as written), not normalized.
- **`parseRequirementArg`** ([Sources/SPMUpdateCore/PackageSwift.swift:218-239](Sources/SPMUpdateCore/PackageSwift.swift#L218-L239)) tries these fixed shapes in order:
  1. `from: "…"` → upToNextMajor (label style);
  2. `.upToNextMajor(from: "…")` (method style);
  3. `.upToNextMinor(from: "…")`;
  4. `exact: "…"`;
  5. `.exact("…")`;
  6. `branch: "…"` and `.branch("…")`;
  7. `revision: "…"` and `.revision("…")`;
  8. `"lo"..<"hi"` (closed = false) and `"lo"..."hi"` (closed = true).

  Any other text gives `.unknown(t)`. Whitespace is allowed around punctuation. String literals must not contain `"` or `\` ([PackageSwift.swift:186-197](Sources/SPMUpdateCore/PackageSwift.swift#L186-L197)).
- **Unrecognized forms (probe, each becomes `.unknown`):**
  - `Version(1,2,3)..<Version(2,0,0)`;
  - `from: Version(1, 2, 3)`;
  - `.exact(Version(1,0,0))`, `exact: Version(1,0,0)`;
  - mixed ranges `Version("1.0.0")..<"2.0.0"` and `"1.0.0"..<Version(2,0,0)`;
  - partial ranges `"1.0.0"...` and `..<"2.0.0"`;
  - `from: myVersion` (a variable);
  - `from: "\(v)"` (interpolation);
  - raw strings `from: #"1.0.0"#`;
  - `from: "1.0.0".description`;
  - `upToNextMajor(from:)` without a leading dot;
  - the fully qualified `Package.Dependency.Requirement.upToNextMajor(from:)`;
  - `. upToNextMajor(...)` with a space after the dot.
- **Recognized but loosely checked (probe):**
  - `from:"1.0.0"` (no space) and `from : "1.0.0"` are recognized;
  - `from: "v1.0.0"` is recognized: it displays as `^v1.0.0` and its floor parses to 1.0.0.
- **Comments.** Comments inside an argument are removed before matching ([PackageSwift.swift:73-97](Sources/SPMUpdateCore/PackageSwift.swift#L73-L97), [PackageSwift.swift:136](Sources/SPMUpdateCore/PackageSwift.swift#L136)). The test `/* min */ from: "2.0.0"` parses as `^2.0.0` ([Tests/SPMUpdateCoreTests/ManifestTests.swift:359-378](Tests/SPMUpdateCoreTests/ManifestTests.swift#L359-L378)).
- **Dependency extraction.** `depFromArgs` ([PackageSwift.swift:296-321](Sources/SPMUpdateCore/PackageSwift.swift#L296-L321)):
  - `path:` → `source: .local` with `req .unknown("path:…")`, and identity = (explicit `name:` or path basename) lowercased;
  - otherwise it needs `url:` or `id:` as a **string literal**. The requirement is **the argument right after it** (`keyIdx + 1`, line 309);
  - `id:` → `.registry` with identity `key.lowercased()` and display name = the last `.`-component;
  - `url:` → `.remote` with identity `identityFromUrl(url)`;
  - an explicit `name:` changes only the display name, never the identity. Probe: `.package(name: "Bee", url: ".../B", ...)` gives name `Bee`, id `b`.
- **Silently dropped or unknown (probe):**
  - `.package(url: someURL, from: "1.0.0")`, where the URL is a variable, returns nil from `depFromArgs` and is **silently omitted** from the dependency list;
  - `.package(url: "…/E.git")` with no requirement gives `.unknown("")`;
  - `.package(url: "…/H.git", requirement)` gives `.unknown("requirement")`.
- Trailing arguments after the requirement, such as `traits:`, are ignored and kept on edit ([ManifestTests.swift:269](Tests/SPMUpdateCoreTests/ManifestTests.swift#L269), [ManifestTests.swift:326-328](Tests/SPMUpdateCoreTests/ManifestTests.swift#L326-L328)).
- **pbxproj mapping.** `requirementFromPbx` ([Sources/SPMUpdateCore/Xcode.swift:7-20](Sources/SPMUpdateCore/Xcode.swift#L7-L20)):

  | `kind` | Requirement | Keys read |
  |---|---|---|
  | `upToNextMajorVersion` | upToNextMajor | `minimumVersion` |
  | `upToNextMinorVersion` | upToNextMinor | `minimumVersion` |
  | `exactVersion` | exact | `version` |
  | `versionRange` | range, `closed: false` (comment: "Xcode's 'Range of Versions' is half-open: min ..< max") | `minimumVersion`, `maximumVersion` |
  | `branch` | branch | `branch` |
  | `revision` | revision | `revision` |
  | anything else | `.unknown(kind)` | — |

  A missing `requirement` block gives `.unknown("none")`. A missing key gives an empty string. Probe: `{kind: upToNextMajorVersion}` with no `minimumVersion` becomes `^` with floor nil, which turns into the "unsupported syntax" error. Values are read as raw text, so `version = 1.10;` stays `1.10` ([Xcode.swift:3-5](Sources/SPMUpdateCore/Xcode.swift#L3-L5); [ManifestTests.swift:430-436](Tests/SPMUpdateCoreTests/ManifestTests.swift#L430-L436)).
- **Remote vs local references.** `XCRemoteSwiftPackageReference` objects need a `repositoryURL`, and identity = `identityFromUrl(url)`. `XCLocalSwiftPackageReference` objects are local ([Xcode.swift:181-199](Sources/SPMUpdateCore/Xcode.swift#L181-L199)).
- **Writing back.**
  - pbxproj: `requirementToPbx` writes the same keys in sorted order. A range is always written as `versionRange`, so `closed` is lost ([Xcode.swift:23-33](Sources/SPMUpdateCore/Xcode.swift#L23-L33)). Values outside `[A-Za-z0-9_$/:.]` are quoted: probe `1.2.3-beta.1` → `"1.2.3-beta.1"`, `1.2.3` → bare ([Xcode.swift:202-205](Sources/SPMUpdateCore/Xcode.swift#L202-L205)).
  - Package.swift: the literal is swapped in place when the kind is unchanged ([PackageSwift.swift:345-372](Sources/SPMUpdateCore/PackageSwift.swift#L345-L372)). Otherwise `renderRequirementArg` produces `from: "v"` or `.upToNextMajor(from:)` (method style kept only when the kind is unchanged), `.upToNextMinor(from: "v")` always, `exact: "v"` or `.exact("v")`, `"lo"..<"hi"` or `"lo"..."hi"`, and branch/revision ([PackageSwift.swift:249-260](Sources/SPMUpdateCore/PackageSwift.swift#L249-L260)).
- **Unknown requirements are never edited:**
  - `analyze` gives `status error` with "requirement uses a variable or unsupported syntax" when there is no floor ([Versions.swift:373-377](Sources/SPMUpdateCore/Versions.swift#L373-L377));
  - `apply` gives "unsupported requirement '…'" ([Apply.swift:142](Sources/SPMUpdateCore/Apply.swift#L142));
  - `update` skips them ([Apply.swift:229-232](Sources/SPMUpdateCore/Apply.swift#L229-L232));
  - registry dependencies give `status registry` with "registry packages are not supported" ([Versions.swift:343](Sources/SPMUpdateCore/Versions.swift#L343)).

### Inferences
- `Version(...)` literals, a common Package.swift style, are not supported at all. Those dependencies show as errors.
- Dependencies whose `url:` is not a literal disappear from the output without any warning. That may hide outdated packages.
- A closed range can only come from Package.swift, and pbxproj ranges are always half-open, so losing `closed` when writing pbxproj does not happen in practice.

### Gaps
- Not checked: whether Xcode really treats `versionRange` `maximumVersion` as exclusive (the code comment asserts it), and how Xcode quotes `-` in `minimumVersion` values.
- Older SwiftPM forms, such as `.package(url:, .branch("main"))` in tools-version ≤5.4, are parsed (the method style is supported). Whether deprecated SwiftPM spellings exist that the matcher misses was not exhaustively enumerated.

## 4. `satisfies()` semantics: 0.x, prereleases in ranges, upper-bound exclusivity, closed ranges

### Takeaway
`satisfies` is a pure `SemVer` comparison with no special case for 0.x:
- upToNextMajor = `v >= min && same major`;
- upToNextMinor = `v >= min && same major && same minor`;
- exact = equality;
- range = `lo <= v < hi` (or `<= hi` when closed).

Prereleases are not filtered: they satisfy a range whenever they fall between the bounds by SemVer order. Any bound that `parseVersion` can't read (such as `"2"`) makes the requirement never satisfied.

### Cited Findings
- **Code:** [Requirement.swift:38-54](Sources/SPMUpdateCore/Requirement.swift#L38-L54). Branch, revision and unknown requirements always return false.
- **0.x (probe):**
  - `^0.1.0` with 0.2.0 → true; with 1.0.0 → false;
  - `~0.1.0` with 0.1.5 → true; with 0.2.0 → false.

  So `from: "0.1.0"` means `0.1.0..<1.0.0` here.
- **Prereleases (probe):**
  - `^1.0.0` with 1.1.0-beta.1 → **true**; with 2.0.0-beta.1 → false; with 1.0.0-beta.1 → false (below the minimum);
  - `^5.0.0-beta` with 5.0.0 → true; with 5.0.0-alpha → false;
  - `>=1.0.0 <2.0.0` (half-open) with **2.0.0-beta.1 → true** (2.0.0-beta.1 < 2.0.0 by SemVer order); with 2.0.0 → false;
  - closed `>=1.0.0 <=2.0.0` with 2.0.0 → true; with 2.0.1-beta → false.
- **Unparseable bounds and lenient spellings (probe):**
  - `>=1.2 <2` with 1.5.0 → **false**, because `parseVersion("2")` is nil;
  - `=1.2`, `=v1.2.0` and `=1.2.0+b` each match 1.2.0, because the requirement string goes through lenient `parseVersion`.
- Existing tests check that `^1.0.0` includes 1.9.0 and excludes 2.0.0, `~1.2.0` excludes 1.3.0, a half-open range excludes its upper bound, and a closed range includes it ([VersionsTests.swift:142-148](Tests/SPMUpdateCoreTests/VersionsTests.swift#L142-L148)).
- **Where `satisfies` is used:**
  1. deciding whether the Package.resolved version can be the baseline ([Versions.swift:361-362](Sources/SPMUpdateCore/Versions.swift#L361-L362));
  2. the `inRange` flag ([Versions.swift:389](Sources/SPMUpdateCore/Versions.swift#L389));
  3. inside `bumpRequirement` for ranges, where it is inlined ([Requirement.swift:65](Sources/SPMUpdateCore/Requirement.swift#L65)).

### Inferences
- Under this definition, a range like `"1.0.0"..<"2.0.0"` admits `2.0.0-beta.1`. Whether SwiftPM excludes prereleases of the upper bound is an open question.
- A requirement with a one-component bound (`"1.0.0"..<"2"`) always rejects the resolved pin and falls back to the floor as baseline. Probe: resolved 1.2.0 was ignored and the baseline stayed 1.0.0, with `inRange` false. In SwiftPM this would be a manifest error anyway, since `"2"` is not a valid `Version` string literal. That claim is not checked here.

### Gaps
- Not checked: SwiftPM's exact prerelease-inclusion rule for `from:` and ranges (for example, whether 1.1.0-beta.1 satisfies `from: "1.0.0"`).

## 5. `bumpRequirement()`: how each kind is rewritten for a target version

### Takeaway
By default the existing kind is kept and only the lower bound or exact version moves to the target, even across a major bump: `~1.2.0` → `~2.0.0` and `=1.0.0` → `=3.0.0`. Ranges keep their upper bound only if the target still fits under it. Otherwise they become `target..<(target.major+1).0.0`, which is always half-open. Branch, revision and unknown requirements become `^target`. Prerelease targets are written verbatim (`^2.0.0-beta.1`). An explicit `^`/`~`/`=` prefix on the target replaces the kind.

### Cited Findings
- **Code:** [Requirement.swift:58-72](Sources/SPMUpdateCore/Requirement.swift#L58-L72). If a `kind` is given, the result is `.version(kind, v)`. `.version(k, _)` becomes `.version(k, v)`. For `.range`, the upper bound is kept if `version < hi` (or `<= hi` when closed). Otherwise the result is `.range(lower: v, upper: "\(major+1).0.0", closed: false)`. Every other case becomes `.version(.upToNextMajor, v)`.
- **Probe results:**

  | Current | Target | Result |
  |---|---|---|
  | `^1.0.0` | 2.0.0 | `^2.0.0` |
  | `~1.2.0` | 2.0.0 | `~2.0.0` |
  | `~1.2.0` | 1.5.0 | `~1.5.0` |
  | `=1.0.0` | 3.0.0 | `=3.0.0` |
  | `^1.0.0` | 2.0.0-beta.1 | `^2.0.0-beta.1` |
  | `>=1.0.0 <2.0.0` | 1.9.9 | `>=1.9.9 <2.0.0` |
  | `>=1.0.0 <2.0.0` | 2.0.0 | `>=2.0.0 <3.0.0` |
  | `>=1.0.0 <=2.0.0` (closed) | 2.0.0 | `>=2.0.0 <=2.0.0` (a single-version closed range) |
  | `>=1.0.0 <=2.0.0` (closed) | 2.5.0 | `>=2.5.0 <3.0.0` (now half-open) |
  | `>=1.0.0 <1.5.0` | 1.7.0 | `>=1.7.0 <2.0.0` (the narrow upper bound is widened to the next major) |
  | `>=0.1.0 <0.2.0` | 0.3.0 | `>=0.3.0 <1.0.0` (0.x ranges widen to `<1.0.0`) |
  | `>=1.0.0 <2.0.0` | **2.0.0-beta.1** | **`>=2.0.0-beta.1 <2.0.0`** (keeps the upper bound because beta < 2.0.0, so the 2.0.0 release is excluded) |
  | `>=1.0.0 <2` | 1.5.0 | `>=1.5.0 <2.0.0` (unparseable upper, so next major) |
  | `branch:main`, `rev:abc` | 1.4.0 | `^1.4.0` |
  | any range | 1.4.0 with `kind: .exact` | `=1.4.0` |
  | `.unknown` | 1.0.0 | `^1.0.0` (callers guard against unknown first) |

- Existing tests: [VersionsTests.swift:156-164](Tests/SPMUpdateCoreTests/VersionsTests.swift#L156-L164) (`~1.0.0`→`~1.4.0`; a range past the upper bound → `>=2.1.0 <3.0.0`; branch → `^1.4.0`; kind override → `=1.4.0`).
- **Kind override syntax.** Decision targets may start with `^`, `~` or `=` ([Apply.swift:41-67](Sources/SPMUpdateCore/Apply.swift#L41-L67)). Plan JSON also accepts `"requirement": "upToNextMajor|upToNextMinor|exact|^|~|="` ([Apply.swift:42-53](Sources/SPMUpdateCore/Apply.swift#L42-L53), [Apply.swift:86](Sources/SPMUpdateCore/Apply.swift#L86)). Probe: `X@~1.1.0` on `^1.0.0` gives `~1.1.0`. Test: `Alpha@=3.0.0` on `~2.3.0` gives `=3.0.0` ([Tests/SPMUpdateCoreTests/ApplyTests.swift:62-65](Tests/SPMUpdateCoreTests/ApplyTests.swift#L62-L65)).
- **Explicit-version validation** ([Apply.swift:153-166](Sources/SPMUpdateCore/Apply.swift#L153-L166)):
  - the target must parse with `parseVersion` (lenient);
  - without `--force`, it must be in `a.all`, which holds **every** tag **including prereleases**;
  - without `--force`, it must not be `<` the requirement floor. Probe: `X@1.5.0-beta` on `^1.5.0` gives "downgrade"; `X@1.0.0` on `^1.5.0` gives "downgrade".

  Branch and revision pins accept explicit versions. Probe: `X@1.0.0` on `branch:main` gives `^1.0.0`.

### Inferences
- With the default kind preserved, a major bump of `upToNextMinor` stays `upToNextMinor`, and `exact` stays `exact` at the new version. There is no "widen" or "narrow" logic.
- The prerelease-target range case (`>=2.0.0-beta.1 <2.0.0`) produces a requirement that excludes the target's own release. That looks unintended.
- The closed-range edge (target == upper, giving `lo == hi` closed) is legal but degenerate.

### Gaps
- Not checked: whether SwiftPM accepts `"2.0.0"..."2.0.0"` and `"2.0.0-beta.1"..<"2.0.0"` as valid ranges.

## 6. Baseline selection and patch/minor/major classification (including 0.x)

### Takeaway
- **Baseline.** If the Package.resolved version satisfies the requirement, it is the baseline. Otherwise the baseline is the requirement's lower bound. There is one exception: if the floor is a prerelease and **any** non-prerelease tag ≥ the floor's release exists, the floor is used even when the resolved version is newer. Branch and revision pins have no baseline.
- **Classification** is by version components:
  - patch = newest with the same major.minor;
  - minor = newest with the same major and a higher minor;
  - major = newest overall with a higher major.

There is no 0.x special case: from 0.1.0, 0.2.0 is "minor" and 1.0.0 is "major". The `update` and keyword `apply` paths fall back to the baseline when nothing newer exists. That **raises the requirement floor to the resolved version** even when no newer tag exists.

### Cited Findings
- **Analysis code:** [Versions.swift:340-392](Sources/SPMUpdateCore/Versions.swift#L340-L392).
  - `resolved = pin?.version.flatMap(parseVersion)` (line 344). This is lenient: probe pin `v0.2` → 0.2.0, pin `1.2` → 1.2.0.
  - `floor = requirementFloor(req)`: the version for `.version` kinds, the lower bound for ranges, nil otherwise ([Requirement.swift:30-36](Sources/SPMUpdateCore/Requirement.swift#L30-L36)).
  - `floorAwaitsRelease = floor.isPrerelease && all.contains { !$0.isPrerelease && $0 >= f.release }` (line 360).
  - `baseline = pinned ? nil : (!floorAwaitsRelease && satisfies(req, resolved)) ? resolved : floor` (lines 361-362).
- Help text: "the newest patch, minor and major version above the resolved version (from Package.resolved, else the requirement's lower bound)" ([Sources/SPMUpdateCore/CLI.swift:44-46](Sources/SPMUpdateCore/CLI.swift#L44-L46)).
- **Classification** (lines 378-383): `newer = candidates.filter { $0 > b }`; `patch` = first newer with the same major.minor; `sameMajor` = first newer with the same major; `minor` = sameMajor if its minor > b.minor; `major` = `latest` (newest candidate overall) if its major > b.major; `update` = the largest non-nil of these.
- **`inRange`** = `satisfies(req, sameMajor)` (line 389). It appears in JSON only when the status is outdated, and `false` is omitted by `JSON.compact` ([Sources/SPMUpdateCore/Output.swift:50](Sources/SPMUpdateCore/Output.swift#L50), [Output.swift:201](Sources/SPMUpdateCore/Output.swift#L201)).
- **0.x (probe and CLI run, tags 0.1.0, 0.1.1, 0.2.0, 1.0.0):**
  - `^0.1.0`: patch 0.1.1, **minor 0.2.0**, major 1.0.0, `inRange` true;
  - `~0.1.0`: same columns, `inRange` false.

  CLI TSV: `0 Zero ^0.1.0 - 0.1.1 0.2.0 1.0.0 major`.
- **Stale or out-of-range resolved versions:**
  - resolved outside the requirement is ignored (test: `^2.0.0` with resolved 1.0.0 gives baseline 2.0.0 and resolved still 1.0.0, [VersionsTests.swift:65-69](Tests/SPMUpdateCoreTests/VersionsTests.swift#L65-L69));
  - CLI run: a pin of 9.9.9 for `^0.1.0` shows resolved `9.9.9` but computes from 0.1.0.
- **Other edges (probe):**
  - `^9.0.0` with tags 1.0.0 and 2.0.0 → **up-to-date**. No warning is given that the floor tag does not exist;
  - an **empty tag list** for `^1.0.0` → **up-to-date**, with latest nil;
  - `^1.5.0` with tags 1.4.0 and 2.0.0 → major 2.0.0;
  - `=1.0.0` (resolved 1.0.0) with 1.0.1, 1.1.0, 2.0.0 → patch 1.0.1, minor 1.1.0, major 2.0.0, `inRange` false;
  - a range `>=1.0.0 <1.5.0` (resolved 1.4.0) with 1.6.0, 2.0.0 → minor 1.6.0, major 2.0.0, `inRange` false.
- **Pinned dependencies:**
  - branch and revision give `status pinned`, and the TSV major column shows `latest` (newest non-prerelease) ([Versions.swift:373-377](Sources/SPMUpdateCore/Versions.swift#L373-L377), [Output.swift:236](Sources/SPMUpdateCore/Output.swift#L236));
  - a Package.resolved version on a pinned dependency is shown but not used;
  - probe: `branch:main` with only `2.0.0-beta` tags → latest `-`.
- **Level targets.** `targetVersion`: patch → `a.patch`; minor → `a.minor ?? a.patch`; major/latest → `a.major ?? a.minor ?? a.patch` ([Versions.swift:395-401](Sources/SPMUpdateCore/Versions.swift#L395-L401)). `latest` is an alias for `.major` ([Apply.swift:151](Sources/SPMUpdateCore/Apply.swift#L151)).
- **Floor raised to baseline (suspicious or undocumented).** Both `resolveOne` (keyword targets) and `planBulk` use `targetVersion(a, level) ?? a.baseline` ([Apply.swift:152](Sources/SPMUpdateCore/Apply.swift#L152), [Apply.swift:233](Sources/SPMUpdateCore/Apply.swift#L233)). Probe:
  - `update --level patch` on `^1.0.0` with resolved 1.2.3 and no newer tag → change `^1.0.0 -> ^1.2.3`;
  - the same with tag 1.3.0 present at `--level patch` → `^1.0.0 -> ^1.2.3`;
  - `apply X@patch` in the same state → `^1.0.0 -> ^1.2.3`;
  - a range `>=1.0.0 <2.0.0` with resolved 1.5.0, `--level patch` → `>=1.5.0 <2.0.0`.

  In the E2E test, Alpha (resolved 1.0.1) under `--level minor` goes to `^1.1.0` ([EndToEndTests.swift:220-227](Tests/SPMUpdateCoreTests/EndToEndTests.swift#L220-L227)).
- **Bulk-update skips.** When a level target produces no change and a major exists, `update` reports "major X available (use Pkg@major)" ([Apply.swift:237-239](Sources/SPMUpdateCore/Apply.swift#L237-L239); [ApplyTests.swift:108-116](Tests/SPMUpdateCoreTests/ApplyTests.swift#L108-L116)).
- **Matching scope.** A decision applies to **every** matching dependency across manifests. Probe and CLI run: two `Zero` entries (with and without a trailing slash) in one Package.swift were both bumped by a single `Zero@minor`.

### Inferences
- The "minor" column in 0.x is labelled minor even though, for the 0.x convention, a 0.1 → 0.2 change is often breaking. The tool follows SwiftPM's literal upToNextMajor range (0.2.0 is `inRange` for `^0.1.0`). Whether SwiftPM's `from:` gives 0.x versions special treatment is the open question.
- An `update --level patch` can rewrite manifests even when no newer version exists. The change only moves the floor to the already-resolved version, which may surprise users and is not mentioned in the help text.

### Gaps
- Not checked: whether SwiftPM, or users, expect 0.x minor bumps to be classified as "major".

## 7. Package.resolved parsing (v1/v2/v3), search locations and identity matching

### Takeaway
- **Parsing.** One parser handles all versions: `pins` at the top level (v2/v3) or `object.pins` (v1). The key is `identity`, else `identityFromUrl(location or repositoryURL)`, else the lowercased `package`, and it is always lowercased. Only `state.version`, `branch` and `revision` are kept.
- **Search.** For Package.swift, only `<dir>/Package.resolved` is used. For `.xcodeproj`, the tool tries the embedded `project.xcworkspace/xcshareddata/swiftpm/Package.resolved` first, then any sibling `*.xcworkspace`, preferring the one with the same name.
- **Matching** is by identity string only, where identity = last path component, lowercased, with a trailing `/` and a lowercase `.git` stripped. The URL host or owner is never compared.

### Cited Findings
- **`parseResolved`** ([Sources/SPMUpdateCore/Discovery.swift:63-76](Sources/SPMUpdateCore/Discovery.swift#L63-L76)):
  - the pin list is `json["pins"]`, else `json["object"]["pins"]`;
  - the identity is `p["identity"]`, else `identityFromUrl(p["location"] ?? p["repositoryURL"])`, else `p["package"].lowercased()`;
  - the stored key is `identity.lowercased()`, and a duplicate identity overwrites the earlier pin (last wins);
  - the file-level `version` field is not checked, and invalid JSON gives an empty map.
- **Probe and existing tests:**
  - a v2 pin with `"identity":"Swift-Log"` is stored as `swift-log`, then overwritten by a later `swift-log` pin;
  - a v1 pin with URL `https://github.com/a/Foo.GIT` is stored under **`foo.git`**;
  - a v1 pin with an ssh URL `git@github.com:Alamofire/Alamofire.git` is stored under `alamofire`;
  - a pin version string `v1.5.4` is kept raw, and later `parseVersion` reads it leniently;
  - tests: [ManifestTests.swift:445-467](Tests/SPMUpdateCoreTests/ManifestTests.swift#L445-L467).
- **`findResolvedFile`** ([Discovery.swift:81-99](Sources/SPMUpdateCore/Discovery.swift#L81-L99)):
  - Package.swift: `dirname(manifest)/Package.resolved` only. A file in `.swiftpm/` or in a parent directory is not used (CLI run: with only `sub/.swiftpm/Package.resolved` and a parent `Package.resolved`, resolved showed `-`);
  - xcodeproj: first `X.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved`;
  - otherwise each `*.xcworkspace` in the xcodeproj's parent directory, with `X.xcworkspace` sorted first, then the rest in directory-listing order (`sorted` uses only the own/other key, line 93);
  - workspaces higher up the tree are not considered.
- **CLI run (scratch layouts):**
  - embedded and `App.xcworkspace` both present → the embedded file was used;
  - `App.xcworkspace` and `Aaa.xcworkspace` → `App.xcworkspace`;
  - only `Zzz.xcworkspace` → it was used;
  - none → no resolved file.
- **Identity** ([Requirement.swift:90-101](Sources/SPMUpdateCore/Requirement.swift#L90-L101)): `nameFromUrl` strips trailing `/`s, then a case-sensitive `.git` suffix, then takes the last component split on `/` or `:`. `identityFromUrl` lowercases the result.
- **Identity results (probe):**

  | URL | Identity |
  |---|---|
  | `https://github.com/apple/swift-log(.git)(/)` | `swift-log` |
  | `git@github.com:apple/swift-log.git` | `swift-log` |
  | `ssh://git@github.com/apple/swift-log.git` | `swift-log` |
  | `https://user:pw@github.com/apple/swift-log` | `swift-log` |
  | `https://github.com:443/apple/swift-log.git` | `swift-log` |
  | `https://github.com/Apple/Swift-Log.GIT` | **`swift-log.git`** (uppercase `.GIT` not stripped) |
  | `.../swift-log.git#frag` | `swift-log.git#frag` |
  | `.../swift-log.git.git` | `swift-log.git` |
  | `.../M.git?ref=x` | `m.git?ref=x` |
  | local path `/local/path/Foo` | `foo` |

- **Pin lookup.** Pins are looked up by `pins[dep.identity]` per manifest ([CLI.swift:274-277](Sources/SPMUpdateCore/CLI.swift#L274-L277)). CLI run:
  - a v1 pin whose URL was `git@example.com:x/ZERO.git` (a different host and owner) matched the dependency `file://…/Zero.git`, because both identities are `zero`;
  - a v3 pin whose identity matched but whose location was `"x"` also matched.
- **Branch pins in Package.resolved.** A resolved pin with only branch/revision (no version) gives `resolved: nil`, and the baseline is the floor (CLI run).
- **Relative URLs.** `url: "../Foo"` or `"./Foo"` gets `fetchUrl` = the path resolved against the manifest directory. Identity still comes from the raw URL ([Discovery.swift:166-180](Sources/SPMUpdateCore/Discovery.swift#L166-L180); [EndToEndTests.swift:147-153](Tests/SPMUpdateCoreTests/EndToEndTests.swift#L147-L153)).
- **`canonicalUrl` (used only to match `apply` selectors)** ([Requirement.swift:104-119](Sources/SPMUpdateCore/Requirement.swift#L104-L119)): it lowercases, strips the scheme and the `user@` part, changes the first `:` to `/`, and strips a trailing `/` and `.git`. Probe: `https://github.com:443/apple/swift-log.git` becomes `github.com/443/apple/swift-log`, so **the port is turned into a path segment** and no longer equals the port-less URL. Uppercase `.GIT` is handled here, because the string is lowercased first.

### Inferences
- The `.git` handling is inconsistent: `identityFromUrl` is case-sensitive, while `canonicalUrl` is case-insensitive. A URL ending in `.GIT` gets identity `foo.git`. Whether SwiftPM strips `.GIT` case-insensitively is an open question.
- Matching by identity alone means forks, or two packages with the same repo name on different hosts, pick up each other's pins. This mirrors SwiftPM's identity model (last path component), but that equivalence was not checked.
- A query string or fragment in the URL leaks into the identity.

### Gaps
- Not checked: SwiftPM's real identity rules (for example, handling of `.git` in different cases, ports, and query strings), and which Package.resolved Xcode uses when several workspaces reference the same project.
- `Package.resolved` `version` values are taken at face value. The tool does not check them against tags.

## 8. Prerelease policy (`--include-prerelease`, prerelease baselines)

### Takeaway
Prerelease tags are excluded from candidates by default. Two things include them:
- `--include-prerelease`, which includes all of them, so `latest`, `major` and `minor` can become prereleases;
- a prerelease baseline, which includes only prereleases with the **same major.minor.patch** as the baseline.

A prerelease floor whose release (or any later release) exists forces the baseline back to the floor, so the release is flagged even if Package.resolved already has it. Explicit `apply` targets may name any tag, prereleases included, regardless of the flag.

### Cited Findings
- **Candidate filter** ([Versions.swift:363-369](Sources/SPMUpdateCore/Versions.swift#L363-L369)): keep `v` if `includePrerelease || !v.isPrerelease`. Otherwise keep it only if the baseline is a prerelease and `v` has the same major, minor and patch. The comment says "as SwiftPM does".
- **Flag:** `--include-prerelease` sets `args.prerelease` ([CLI.swift:181](Sources/SPMUpdateCore/CLI.swift#L181)), which is passed to `analyze` ([CLI.swift:276-277](Sources/SPMUpdateCore/CLI.swift#L276-L277)). Help: "consider prerelease tags (alpha, beta, rc)" ([CLI.swift:53](Sources/SPMUpdateCore/CLI.swift#L53)).
- **Existing tests** ([VersionsTests.swift:81-121](Tests/SPMUpdateCoreTests/VersionsTests.swift#L81-L121)):
  - 3.0.0-rc.1 is hidden by default and shown as major with the flag;
  - `^5.0.0-beta` sees 5.0.0-beta.3 as a patch but not 5.1.0-alpha.1;
  - with resolved 5.0.0 the baseline stays `5.0.0-beta` and the patch is 5.0.1;
  - the release 5.0.0 is preferred over rc.2;
  - with no release yet, rc.1 comes after beta.2;
  - with the flag, 1.1.0 beats 1.1.0-rc.1.
- **Without the flag, a prerelease resolved pin turns prereleases on (probe).** `^1.0.0` with resolved `1.1.0-beta.1` satisfies the requirement, so the baseline is 1.1.0-beta.1. Result: patch = 1.1.0-beta.2 and latest = 1.1.0-beta.2. 1.2.0-beta.1 is excluded, and there is no minor or major.
- **Suspicious: `floorAwaitsRelease` matches any release ≥ the floor's release, including a later major (probe).** `^5.0.0-beta` with resolved 5.0.0-beta.2 and tags {5.0.0-beta.2, 6.0.0} gives:
  - baseline **5.0.0-beta** (the floor, not the resolved beta.2);
  - patch = 5.0.0-beta.2, which is the already-resolved version;
  - major = 6.0.0.

  The code comment says "whose release is out", but there is no 5.0.0 release here.
- **Other prerelease cases (probe):**
  - `=5.0.0-beta.2` with tags {beta.3, 5.0.0} → patch = 5.0.0 (the release sorts above beta.3), `inRange` false;
  - range `>=1.0.0-beta <2.0.0` with {1.0.0-beta.2, 1.0.0, 1.5.0, 2.0.0-rc.1} → baseline `1.0.0-beta`, patch 1.0.0, minor 1.5.0. 2.0.0-rc.1 is excluded because its major differs from the baseline's;
  - `update --level patch` on `^5.0.0-beta` with resolved beta.2 and an rc.1 tag writes `^5.0.0-rc.1` without `--include-prerelease`;
  - `apply X@2.0.0-beta.1` on `^1.0.0` → `^2.0.0-beta.1`, accepted because `a.all` includes prereleases;
  - `apply X@latest` when only a newer prerelease exists → skipped as "unchanged".
- **`--include-prerelease` with a release baseline (probe):** `^1.0.0` with {1.1.0-beta.1, 2.0.0-rc.1} gives minor = 1.1.0-beta.1 and major = 2.0.0-rc.1. With {1.0.1-beta, 1.0.1}, the patch is 1.0.1, because the release is greater than its own prerelease.
- **Tag-level filtering.** Prerelease tags with invalid identifiers (for example `1.0.0-beta.01`) are dropped entirely at parse time, while `1.0.0-beta.1` is kept (probe).

### Inferences
- The "prerelease baseline sees only same-core prereleases" rule plus `floorAwaitsRelease` together implement "move off beta/rc once the release ships". But the `floorAwaitsRelease` condition (any release ≥ the floor's core) is broader than its comment, and can report the already-resolved prerelease as a "patch" update.
- A prerelease version in Package.resolved turns on prerelease candidates for that core even without the flag. This follows from the baseline rule, not from an explicit decision.

### Gaps
- Not checked: SwiftPM's actual prerelease-resolution rule, which the code comment cites ("as SwiftPM does"). Specifically: whether a `from: "5.0.0-beta"` requirement admits `5.1.0-alpha.1` or `6.0.0-alpha`, and whether a release requirement ever admits prereleases.
