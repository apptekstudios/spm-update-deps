# SwiftPM tag-to-version parsing, de-duplication, ordering and selection

Method: I read the source directly rather than relying on blog posts. I cloned `swiftlang/swift-package-manager` (main at commit `60ee711f9`, 2026-11-26; release tags through `swift-6.4.3-RELEASE`) and `swiftlang/swift-tools-support-core` (main at `838255cf5`, 2026-11-24), then diffed the relevant functions across `swift-5.9-RELEASE`, `5.10`, `6.0`, `6.1`, `6.2` and `6.4.3`. Links below are permalinks to those commits. No Swift toolchain was available in the research container, so edge-case behaviour marked "(from code)" is read from the source, not run.

Short permalink bases used below:
- SPM = `https://github.com/swiftlang/swift-package-manager/blob/60ee711f97839792b7d3d695e32e09af24b23699`
- TSC = `https://github.com/swiftlang/swift-tools-support-core/blob/838255cf5392012305171dc5a8826b00fe708419`

## 1. Which tag strings SwiftPM accepts as versions (git dependencies)

### Takeaway
A git tag counts as a version only if `Version(tag:)` accepts it. That function strips one leading lowercase `v` and then runs TSCUtility's SemVer parser in lenient mode. The parser accepts `MAJOR.MINOR[.PATCH][-pre][+build]`, ASCII only, with exactly 2 or 3 numeric core components. A missing patch becomes 0 (`1.2` → `1.2.0`). It rejects `V1.2.3`, one-component tags (`1`), four-component tags, and any prefix such as `release/1.0.0` or `MyLib-1.0.0`. It accepts leading zeros (`01.2.3` → `1.2.3`), which SemVer forbids.

### Cited Findings
- **Entry point.** `Version(tag:)` in `Sources/Basics/Version+Extensions.swift` L19-25 ([SPM](https://github.com/swiftlang/swift-package-manager/blob/60ee711f97839792b7d3d695e32e09af24b23699/Sources/Basics/Version%2BExtensions.swift#L19-L25)):
  ```swift
  public init?(tag: String) {
      if tag.first == "v" {
          try? self.init(versionString: String(tag.dropFirst()), usesLenientParsing: true)
      } else {
          try? self.init(versionString: tag, usesLenientParsing: true)
      }
  }
  ```
  The check is `tag.first == "v"`: lowercase only, and only one character is dropped. `V1.0.0` fails, because `Int("V1")` is nil. `vv1.0.0` also fails. This file is byte-identical in `swift-5.9-RELEASE`, `5.10`, `6.0`, `6.1`, `6.2` and `6.4.3` (I compared hashes of the function body).
- **Parser.** `Version(versionString:usesLenientParsing:)` in TSCUtility `Sources/TSCUtility/Version.swift` L105-158 ([TSC](https://github.com/swiftlang/swift-tools-support-core/blob/838255cf5392012305171dc5a8826b00fe708419/Sources/TSCUtility/Version.swift#L105-L158)). SwiftPM main still uses this type (`public import struct TSCUtility.Version` in `Version+Extensions.swift` L13). The steps are:
  1. `guard versionString.allSatisfy(\.isASCII)`. Any non-ASCII character rejects the tag (L108).
  2. The first `+` starts build metadata. The first `-` *before* that `+` starts the prerelease. Everything before both is the version core (L112-116).
  3. The core is split on `.` with `omittingEmptySubsequences: false`. It must have 3 components, or 2 when lenient: `guard versionCoreIdentifiers.count == 3 || (usesLenientParsing && versionCoreIdentifiers.count == 2)` (L117-121). So `1` and `1.2.3.4` are rejected, and so are `1..2` and `.1.2`, because their empty components fail `Int("")`.
  4. Each component goes through `Int(...)`. When lenient and there are only 2 components, `patch` is 0 (L126-128: `let patch = usesLenientParsing && versionCoreIdentifiers.count == 2 ? 0 : Int(versionCoreIdentifiers[2])`).
  5. Prerelease and build identifiers are split on `.` (empty pieces are kept). Every character must be `isLetter || isNumber || "-"` (L139-142, L150-153).
- **Lenient parsing was added in SwiftPM 5.6.** It came from SwiftPM PR #3649 "Enable lenient parsing of Git version tags" (commit `0efa53ef7`, 2021-08-09; first contained in `swift-5.6-RELEASE`). The commit message says: "Git version tags will now be parsed leniently, allowing for tags like 2.0 to be treated equivalently to 2.0.0." The TSC side is "Implement lenient version parsing that doesn't require patch version (#212)" (TSC `3cabb66`, 2021-08-05). The SemVer-correct parser and comparison rewrite landed one day earlier, as "[TSCUtility] Correct semantic version parsing and comparison (#214)" (TSC `df0b2ea`, 2021-08-04). Source: `git log` of both repositories ([SPM commit](https://github.com/swiftlang/swift-package-manager/commit/0efa53ef7128dca7d3a138a892f7cca893ecd321)). Since then the TSC file has only had NFC and `Sendable` changes (`b484fbe`, 2022-11-14), so parsing has been stable for all of 5.9 through 6.x.
- **Leading zeros are accepted (from code).** Core components go through Swift's `Int(String)`, which accepts `"01"` as 1. So `01.2.3`, `1.02.3` and `v1.2.03` all parse as `1.2.3`, which conflicts with SemVer §2. There is no leading-zero check anywhere in the parser ([TSC L126-128](https://github.com/swiftlang/swift-tools-support-core/blob/838255cf5392012305171dc5a8826b00fe708419/Sources/TSCUtility/Version.swift#L126-L128)).
- **Prefixes and paths are rejected (from code).**
  - `release/1.0.0`: the core is `release/1.0.0` → components `["release/1","0","0"]` → `Int("release/1")` is nil → rejected.
  - `MyLib-1.0.0`: the first `-` makes the core `MyLib`, which is one component → rejected.
  - `1.0.0@swift-5`: the first `-` makes the core `1.0.0@swift` → `Int("0@swift")` is nil → rejected as a plain version. It is handled only by the Swift-version-specific path in §2.
  - Same parser lines as above ([TSC L112-131](https://github.com/swiftlang/swift-tools-support-core/blob/838255cf5392012305171dc5a8826b00fe708419/Sources/TSCUtility/Version.swift#L112-L131)).
- **Lenient prerelease forms (from code).** `1.2-beta.1` → `1.2.0-beta.1`, because only the core is checked for 2 vs 3 components ([TSC L116-128](https://github.com/swiftlang/swift-tools-support-core/blob/838255cf5392012305171dc5a8826b00fe708419/Sources/TSCUtility/Version.swift#L116-L128)).
- **Odd strings it accepts (from code).**
  - `1.0.0-` and `1.0.0+` parse, with one empty prerelease or build identifier. `"".split(separator: ".", omittingEmptySubsequences: false)` gives `[""]`, and an empty string passes `allSatisfy`.
  - `1.0.0-a..b` parses with an empty identifier in the middle.
  - Underscores fail (`1.0.0-beta_1`), and so does any non-ASCII character.
- **Whitespace cannot occur in tags.** The tag list comes from `git tag -l` output split on newlines ([GitRepository.swift L753-765](https://github.com/swiftlang/swift-package-manager/blob/60ee711f97839792b7d3d695e32e09af24b23699/Sources/SourceControl/GitRepository.swift#L753-L765)), and git ref names cannot contain spaces. If a space did reach the parser, it would fail `Int` in the core or the letter/number check in identifiers.
- **Manifest version literals are stricter than tags.** `from: "1.0"` in `Package.swift` is an error, while a tag `1.0` is fine. PackageDescription's `Version.init?(_:)` requires `versionCoreIdentifiers.count == 3` with no lenient mode and no `v` stripping ([SPM `Sources/Runtimes/PackageDescription/Version+StringLiteralConvertible.swift` L49-91](https://github.com/swiftlang/swift-package-manager/blob/60ee711f97839792b7d3d695e32e09af24b23699/Sources/Runtimes/PackageDescription/Version%2BStringLiteralConvertible.swift#L49-L91)). An invalid literal records the error `"Invalid semantic version string '\(value)'"` and falls back to `0.0.0` (L17-28).
- **Package.resolved is strict too.** It stores `version.description`, which is always normalized `M.m.p[-pre][+build]` and never the raw tag. It re-parses with strict `Version(versionString:)` ([SPM `Sources/PackageGraph/ResolvedPackagesStore.swift` L394-399, L554](https://github.com/swiftlang/swift-package-manager/blob/60ee711f97839792b7d3d695e32e09af24b23699/Sources/PackageGraph/ResolvedPackagesStore.swift#L394-L399)).
- **Official docs only describe the canonical form.** They tell authors to "create a git tag that matches the major, minor, and patch versions of a semantic version… use the tag `0.1.0`" ([GettingStarted.md L317-318](https://github.com/swiftlang/swift-package-manager/blob/60ee711f97839792b7d3d695e32e09af24b23699/Sources/PackageManagerDocs/Documentation.docc/GettingStarted.md#L317-L318)). They do not document the lenient forms, the `v` prefix or leading zeros. The code is the only reliable reference.

### Inferences
- To match SwiftPM, a third-party tool should apply this algorithm:
  1. Strip exactly one leading lowercase `v`.
  2. Require ASCII.
  3. Split at the first `+`, then at the first `-` before it.
  4. Require 2 or 3 core components. Each must be non-empty and contain only digits; leading zeros are allowed and parse as integers. Pad a missing patch with 0.
  5. Allow `[A-Za-z0-9-]*` in each dot-separated prerelease or build identifier, including empty identifiers.
- Strictly speaking, Swift's `Int("+5")` also accepts a leading sign. In practice `+` and `-` are consumed as delimiters before the core is parsed, so this never applies to core components.
- Numbers that overflow `Int` (64-bit) make the core fail to parse, so the tag is ignored.

### Gaps
- I did not compile the parser to confirm the odd accepted strings (`1.0.0-`, `1.0.0+`, `01.2.3`) empirically, because no Swift toolchain was available. They follow directly from the quoted code.

## 2. Several tags for one version; Swift-version-specific tags

### Takeaway
Tags are grouped by parsed `Version`, which ignores build metadata, and one tag is chosen per version:
1. The tag with the most `.`-separated pieces wins. Pieces are counted over the whole raw string, so `1.0.0` beats `1.0`, and `v1.0.0` beats `1.0`.
2. On a tie, a tag without the `v` prefix beats one with it.

Separately, if any tag ends in `@swift-X.Y.Z`, `@swift-X.Y` or `@swift-X` for the running tools version, SwiftPM uses only those suffixed tags and ignores every plain tag. This rule has been unchanged from 5.6 through 6.4.3/main.

### Cited Findings
- **Duplicate resolution.** `knownVersions()` in `Sources/Workspace/PackageContainer/SourceControlPackageContainer.swift` L124-157 ([SPM](https://github.com/swiftlang/swift-package-manager/blob/60ee711f97839792b7d3d695e32e09af24b23699/Sources/Workspace/PackageContainer/SourceControlPackageContainer.swift#L124-L157)):
  ```swift
  let knownVersionsWithDuplicates = Git.convertTagsToVersionMap(tags: tags, toolsVersion: self.currentToolsVersion)
  return knownVersionsWithDuplicates.mapValues { tags -> String in
      if tags.count > 1 {
          // FIXME: Warn if the two tags point to different git references.
          // If multiple tags are present with the same semantic version (e.g. v1.0.0, 1.0.0, 1.0) reconcile which one we prefer.
          // Prefer the most specific tag, e.g. 1.0.0 is preferred over 1.0.
          let tagsSortedBySpecificity = tags.sorted {
              let componentCounts = ($0.components(separatedBy: ".").count, $1.components(separatedBy: ".").count)
              if componentCounts.0 == componentCounts.1 {
                  // ... favor the one without a v prefix.
                  return $0.hasPrefix("v")
              }
              return componentCounts.0 < componentCounts.1
          }
          return tagsSortedBySpecificity.last!
      }
      ...
  ```
  The same code is present in `swift-5.9-RELEASE` (in `Sources/Workspace/SourceControlPackageContainer.swift`), `5.10`, `6.0`, `6.1`, `6.2` and `6.4.3`. It was introduced in PR #3649 (5.6), which replaced the older 2-tag rule `tags.first(where: { !$0.hasPrefix("v") })!` ([commit 0efa53ef7](https://github.com/swiftlang/swift-package-manager/commit/0efa53ef7128dca7d3a138a892f7cca893ecd321)). The older rule dated from PR #1524, "[SR-6978] Implement support for simultaneous vX.X.X and X.X.X style tags" (commit `9dc36fff4`, 2018, first in `swift-4.2-RELEASE`).
- **SwiftPM's own test fixes the behaviour.** `testSimultaneousVersions` tags `v1.0.0, 1.0.0, v1.1.0, 1.1.0, 1.1, 1.2, 1.3, 1.3.0, 1.0.1, v1.0.2, 1.0.4, v2.0.1` and expects the versions `["2.0.1","1.3.0","1.2.0","1.1.0","1.0.4","1.0.2","1.0.1","1.0.0"]` ([Tests/WorkspaceTests/SourceControlPackageContainerTests.swift L381-434](https://github.com/swiftlang/swift-package-manager/blob/60ee711f97839792b7d3d695e32e09af24b23699/Tests/WorkspaceTests/SourceControlPackageContainerTests.swift#L381-L434)). `testVprefixVersions` checks that v-only tags work (L127-173).
- **Tie-breaking details (from code).**
  - The piece count is `tag.components(separatedBy: ".")` on the *raw* tag, so prerelease and build dots count too. For example, `1.0.0+build.5` (4 pieces) beats `1.0.0` (3), even though build metadata makes them the same version.
  - When both tags have the same count and neither starts with `v` (for example `1.2.3` and `1.2.3+abc`, or `1.02.0` and `1.2.0`), the comparator returns false both ways. The winner then depends on the input order, which comes from `git tag -l` and is sorted by refname by default.
  - The `FIXME` confirms that SwiftPM does not check whether duplicate tags point to the same commit.
- **Equality and hashing ignore build metadata.** `==` is defined as `!(lhs < rhs) && !(lhs > rhs)`, and `<` never looks at build metadata. `hash(into:)` combines major, minor, patch and `prereleaseIdentifiers` only ([TSC Version.swift L161-221](https://github.com/swiftlang/swift-tools-support-core/blob/838255cf5392012305171dc5a8826b00fe708419/Sources/TSCUtility/Version.swift#L161-L221)). So `1.0.0` and `1.0.0+xyz` share one dictionary key and are de-duplicated as one version.
- **Swift-version-specific tags.** `Git.convertTagsToVersionMap` is at L505-533 ([SPM](https://github.com/swiftlang/swift-package-manager/blob/60ee711f97839792b7d3d695e32e09af24b23699/Sources/Workspace/PackageContainer/SourceControlPackageContainer.swift#L505-L533)):
  ```swift
  for tag in tags {
      for versionSpecificKey in toolsVersion.versionSpecificKeys {
          if tag.hasSuffix(versionSpecificKey) {
              let trimmedTag = String(tag.dropLast(versionSpecificKey.count))
              if let version = Version(tag: trimmedTag) {
                  versionSpecificKnownVersions[version, default: []].append(tag)
              }
              break
          }
      }
      if let version = Version(tag: tag) { knownVersions[version, default: []].append(tag) }
  }
  if !versionSpecificKnownVersions.isEmpty { return versionSpecificKnownVersions } else { return knownVersions }
  ```
  The suffixes come from `versionSpecificKeys = ["@swift-\(major).\(minor).\(patch)", "@swift-\(major).\(minor)", "@swift-\(major)"]` of the *current tools version* ([Sources/PackageModel/ToolsVersion.swift L245-251](https://github.com/swiftlang/swift-package-manager/blob/60ee711f97839792b7d3d695e32e09af24b23699/Sources/PackageModel/ToolsVersion.swift#L245-L251)). The trimmed tag goes through the same lenient `Version(tag:)`, so `v1.2@swift-6` → `1.2.0`.
- **Docs on version-specific tags.** "if a version-specific marker is available which matches the current tool version, then it *only* considers the versions which have the version-specific marker. Conversely, version-specific tags are ignored by any non-matching tool version." The worked example: with tags `1.0.0`, `1.2.0@swift-5` and `1.3.0`, Swift 5 sees only `1.2.0`, and Swift 6 sees `1.0.0` and `1.3.0`. The docs also say packages "should not adopt this syntax for tagging versions supporting the _latest released_ Swift version" ([SwiftVersionSpecificPackaging.md L42-66](https://github.com/swiftlang/swift-package-manager/blob/60ee711f97839792b7d3d695e32e09af24b23699/Sources/PackageManagerDocs/Documentation.docc/SwiftVersionSpecificPackaging.md#L42-L66)).
- **Package collections do not support version-specific tags** ([PackageCollections.md L154-156](https://github.com/swiftlang/swift-package-manager/blob/60ee711f97839792b7d3d695e32e09af24b23699/Sources/PackageManagerDocs/Documentation.docc/PackageCollections.md#L154-L156)).
- **Version-specific manifests are a separate mechanism.** `Package@swift-X[.Y[.Z]].swift` files are chosen per checked-out tag in `ManifestLoader.findManifest` ([Sources/PackageLoading/ToolsVersionParser.swift L638-683](https://github.com/swiftlang/swift-package-manager/blob/60ee711f97839792b7d3d695e32e09af24b23699/Sources/PackageLoading/ToolsVersionParser.swift#L638-L683)). It first looks for an exact `versionSpecificKeys` match. Otherwise it takes the newest file matching `^Package@swift-(\d+)(?:\.(\d+))?(?:\.(\d+))?.swift$` that is `<= currentToolsVersion`, and uses it if its tools version is higher than that of the plain `Package.swift`. This affects which manifest a version uses, not which versions exist.

### Inferences
- To match SwiftPM's version *set*, a tool needs to know the user's Swift tools version. A repo that has, for example, `x.y.z@swift-6` tags exposes a different version list to Swift 6 users than to Swift 5 users. Such tags are rare. A reasonable approach is to detect any `@swift-` tags and either warn or use the local `swift --version`.
- A doc/code nuance: the docs list the version-specific suffixes "in order of preference". In code, all matching suffixes are pooled into one map. When several tags map to the same version, the specificity sort decides, and it happens to prefer the longer suffix (`@swift-6.2` has more dots than `@swift-6`).
- When reporting the chosen *tag name* for a version (for example to show `v1.2.0` vs `1.2`), apply the specificity rule above. When reporting the *version*, always print the normalized `M.m.p[-pre]`, which is what Package.resolved stores.

### Gaps
- I found no statement, in code or docs, of what happens when duplicate tags point to different commits. The `FIXME` shows SwiftPM does not check this; it just uses the tag chosen by the specificity rule.

## 3. SemVer 2.0 precedence as implemented

### Takeaway
TSCUtility's `<` (and the identical PackageDescription `<`) follows SemVer §11 closely:
- Compare the core numerically.
- A release ranks above any of its prereleases.
- Prerelease identifiers are compared one by one: numeric (as `Int`) beats nothing, numeric is lower than alphanumeric, and alphanumeric identifiers are compared as ASCII strings. If all compared identifiers are equal, the shorter list ranks lower.
- Build metadata is ignored for both ordering and equality, and for hashing.

There are small deviations: `Int()` treats `"-1"` and `"01"` as numeric, and identifiers too large for `Int` are compared as strings.

### Cited Findings
- `static func <` is at TSC `Version.swift` L173-211 ([TSC](https://github.com/swiftlang/swift-tools-support-core/blob/838255cf5392012305171dc5a8826b00fe708419/Sources/TSCUtility/Version.swift#L173-L211)):
  ```swift
  if lhsComparators != rhsComparators { return lhsComparators.lexicographicallyPrecedes(rhsComparators) }
  guard lhs.prereleaseIdentifiers.count > 0 else { return false } // Non-prerelease lhs >= potentially prerelease rhs
  guard rhs.prereleaseIdentifiers.count > 0 else { return true }  // Prerelease lhs < non-prerelease rhs
  for (l, r) in zip(lhs.prereleaseIdentifiers, rhs.prereleaseIdentifiers) {
      if l == r { continue }
      let ln = Int(l), rn = Int(r)
      if let ln, let rn { return ln < rn }
      else if ln != nil { return true }    // numeric pre-release < non-numeric pre-release
      else if rn != nil { return false }
      else { return l < r }
  }
  return lhs.prereleaseIdentifiers.count < rhs.prereleaseIdentifiers.count
  ```
- `==` is defined as `!(lhs < rhs) && !(lhs > rhs)`. The source comment says this is deliberate, so that versions differing only in build metadata are equal "contradicting [otherwise] SemVer 2.0.0's comparison rules". `hash(into:)` omits `buildMetadataIdentifiers` (TSC L167-171, L215-220).
- `PackageDescription.Version` (used in manifests) has the same `==` and `<` code ([SPM Sources/Runtimes/PackageDescription/Version.swift L109-159](https://github.com/swiftlang/swift-package-manager/blob/60ee711f97839792b7d3d695e32e09af24b23699/Sources/Runtimes/PackageDescription/Version.swift#L109-L159)).
- SwiftPM's test `testPreReleaseVersions` tags `1.0.0-alpha.1, 1.0.0-beta.1, 1.0.0, 1.0.1, 1.0.2-dev, 1.0.2-dev.2, 1.0.4-alpha` and expects the descending order `["1.0.4-alpha","1.0.2-dev.2","1.0.2-dev","1.0.1","1.0.0","1.0.0-beta.1","1.0.0-alpha.1"]` ([SourceControlPackageContainerTests.swift L330-378](https://github.com/swiftlang/swift-package-manager/blob/60ee711f97839792b7d3d695e32e09af24b23699/Tests/WorkspaceTests/SourceControlPackageContainerTests.swift#L330-L378)).
- The version list is simply all known versions sorted: `versionsAscending() = [Version](knownVersions().keys).sorted()` ([SourceControlPackageContainer.swift L159-161](https://github.com/swiftlang/swift-package-manager/blob/60ee711f97839792b7d3d695e32e09af24b23699/Sources/Workspace/PackageContainer/SourceControlPackageContainer.swift#L159-L161)). `versionsDescending()` is that list reversed ([Sources/PackageGraph/PackageContainer.swift L111-117](https://github.com/swiftlang/swift-package-manager/blob/60ee711f97839792b7d3d695e32e09af24b23699/Sources/PackageGraph/PackageContainer.swift#L111-L117)).
- **Which versions a requirement includes.** The resolver uses TSC `Range<Version>.contains(version:)` ([TSC L345-369](https://github.com/swiftlang/swift-tools-support-core/blob/838255cf5392012305171dc5a8826b00fe708419/Sources/TSCUtility/Version.swift#L345-L369)):
  - A prerelease version is excluded when *neither* bound has a prerelease.
  - `2.0.0-alpha` is excluded when the upper bound is `2.0.0`.
  - Otherwise the range is `lowerBound <= v < upperBound`.
  - `.exact(v)` matches with `==`, so build metadata is ignored ([Sources/PackageGraph/VersionSetSpecifier.swift L457-470](https://github.com/swiftlang/swift-package-manager/blob/60ee711f97839792b7d3d695e32e09af24b23699/Sources/PackageGraph/VersionSetSpecifier.swift#L457-L470)).
- **`from:` and `upToNextMinor` bounds.** `upToNextMajor(from: v)` is `v ..< (v.major+1).0.0`, with no special case for `0.x`. `upToNextMinor` is `v ..< v.major.(v.minor+1).0` ([Sources/PackageModel/Manifest/PackageDependencyDescription.swift L485-491](https://github.com/swiftlang/swift-package-manager/blob/60ee711f97839792b7d3d695e32e09af24b23699/Sources/PackageModel/Manifest/PackageDependencyDescription.swift#L485-L491)). So `from: "0.3.0"` allows `0.9.9`, unlike Cargo or npm caret semantics.
- **Prerelease handling in the resolver.** PubGrub prefers deciding packages whose terms don't allow prereleases first ("we'd always prefer release versions") ([PubGrubDependencyResolver.swift L847-857](https://github.com/swiftlang/swift-package-manager/blob/60ee711f97839792b7d3d695e32e09af24b23699/Sources/PackageGraph/Resolution/PubGrub/PubGrubDependencyResolver.swift#L847-L857)). It also has `supportsPrereleases` / `withoutPrereleases` helpers that strip prerelease bounds while intersecting terms (VersionSetSpecifier.swift L474-500, L545-574; Term.swift L115-133).
- **Semantics of `nextPatch()`.** For a prerelease version it appends `"0"` to the prerelease identifiers instead of bumping the patch ([Sources/PackageGraph/Version+Extensions.swift L16-22](https://github.com/swiftlang/swift-package-manager/blob/60ee711f97839792b7d3d695e32e09af24b23699/Sources/PackageGraph/Version%2BExtensions.swift#L16-L22)).

### Inferences
- Deviations from semver.org (from code):
  - (a) A prerelease identifier like `-1` is treated as numeric, because `Int("-1") == -1`. SemVer would treat it as alphanumeric.
  - (b) `01` and `1` compare as equal numerically but hash differently. This is a Hashable violation, but it only affects pathological tags.
  - (c) Numeric identifiers above `Int.max` fall back to string comparison.
  - (d) Empty identifiers are allowed.
  - For ASCII strings, Swift `String <` is equivalent to ASCII order, so `"RC" < "beta"` as in SemVer.
- A "newer versions" tool that hides prereleases matches SwiftPM's range semantics. A plain `from: "1.0.0"` never resolves to `1.1.0-beta`. `from: "1.0.0-beta"` *can* resolve to any prerelease in `[1.0.0-beta, 2.0.0)`, except prereleases of `2.0.0` itself.

### Gaps
- I did not trace every PubGrub code path for prerelease intersections (`Term.swift`). The notes above cover range membership, which is what decides whether SwiftPM *could* pick a version.

## 4. Annotated vs lightweight tags; peeled refs

### Takeaway
SwiftPM never parses `ls-remote` or protocol v2 `ls-refs` output for version discovery. It runs `git clone --mirror`, refreshes with `git remote -v update -p`, lists tags with `git tag -l` (bare names, no `refs/tags/` prefix and no `^{}` lines), and resolves a tag to a commit with `git rev-parse --verify <tag>^{commit}`. Annotated and lightweight tags behave identically. A tool that uses `ls-remote`/`ls-refs` must strip `refs/tags/` and drop or merge the `^{}` peeled entries, using the peeled object id as the commit for annotated tags.

### Cited Findings
- **Mirror clone.** `GitRepositoryProvider.fetch` performs a non-shallow `git clone --mirror` ("We intentionally do not create a shallow clone here") ([Sources/SourceControl/GitRepository.swift L310-330](https://github.com/swiftlang/swift-package-manager/blob/60ee711f97839792b7d3d695e32e09af24b23699/Sources/SourceControl/GitRepository.swift#L310-L330)). The clone options are `-c core.symlinks=true -c core.fsmonitor=false -c core.longpaths=true` (L291-300).
- **Updates.** These run `git remote -v update -p` and clear the cached tag list (L785-800). With a mirror's `+refs/*:refs/*` refspec, `-p` (prune) means deleted upstream tags disappear and moved tags are updated. That last point is standard git behaviour, inferred rather than stated in SwiftPM code.
- **Tag listing.** `getTags()` runs `callGit("tag", "-l")` and splits the output on newlines (L753-765).
- **Tag to commit.** `resolveRevision(tag:)` calls `resolveHash(treeish: tag, type: "commit")`, which runs `git rev-parse --verify "<tag>^{commit}"` (L773-775, L1129-1150). This peels annotated tags to their commit. A tag that points at a tree or blob fails here.
- `SourceControlPackageContainer.knownVersions()` gets the tags from `gitRepo.getTags()` (L126-131 of SourceControlPackageContainer.swift).

### Inferences
- `git tag -l` sorts by refname, and its order is affected by the user's `tag.sort` git config. That only matters for the tie cases in §2.
- When parsing `ls-refs` / `ls-remote` output, use the `peeled:` attribute (protocol v2) or the `^{}` line (v0) as the commit id for annotated tags. Never treat `name^{}` as a separate tag: `Version(tag:)` would reject it anyway, because `^`, `{` and `}` fail the identifier checks.
- SwiftPM sees every tag reachable from the mirror. There is no filtering by branch or ancestry.

### Gaps
- None for this question.

## 5. When a tagged version is actually "available" for resolution (caveats)

### Takeaway
Every parsed tag shows up in `versionsDescending()`. A version is unusable, and is skipped during resolution, if its manifest cannot be found or parsed at that tag, or if its `// swift-tools-version` is below 4.0 or above the running toolchain. When a pin is in Package.resolved and still satisfies the requirement, PubGrub prefers it. Otherwise it takes the highest version in range.

### Cited Findings
- **Tools-version filtering.** `toolsVersionsAppropriateVersionsDescending()` filters the descending versions by `isToolsVersionCompatible(at:)`. That function returns false if `toolsVersion(for:)` throws (no manifest at the tag, unreadable file, unknown tag) or if validation fails, and the result is cached per version ([SourceControlPackageContainer.swift L164-177, L255-270, L420-439](https://github.com/swiftlang/swift-package-manager/blob/60ee711f97839792b7d3d695e32e09af24b23699/Sources/Workspace/PackageContainer/SourceControlPackageContainer.swift#L164-L177)).
- **Tools-version validity.** A tools version is invalid when `< .minimumRequired` (= `.v4`, 4.0.0) → `unsupportedToolsVersion`, or when `currentToolsVersion < self` → `requireNewerTools` ([Sources/PackageModel/ToolsVersion.swift L49, L163-178](https://github.com/swiftlang/swift-package-manager/blob/60ee711f97839792b7d3d695e32e09af24b23699/Sources/PackageModel/ToolsVersion.swift#L163-L178)). The tools version is read from the manifest picked by `findManifest`, so a `Package@swift-X.swift` can make an otherwise too-new package usable (ToolsVersionParser.swift L638-683).
- **SwiftPM's own test.** With tools version 4.2, a tag whose manifest declares an incompatible tools version is cached as `false` and dropped from the result ([SourceControlPackageContainerTests.swift L233-250](https://github.com/swiftlang/swift-package-manager/blob/60ee711f97839792b7d3d695e32e09af24b23699/Tests/WorkspaceTests/SourceControlPackageContainerTests.swift#L233-L250)).
- **Version selection.** `PubGrubPackageContainer.getBestAvailableVersion` returns the pinned version if the requirement contains it (checking it still exists when pins aren't trusted). Otherwise it returns `versionsDescending().first { versionSet.contains($0) }` ([Sources/PackageGraph/Resolution/PubGrub/PubGrubPackageContainer.swift L85-106](https://github.com/swiftlang/swift-package-manager/blob/60ee711f97839792b7d3d695e32e09af24b23699/Sources/PackageGraph/Resolution/PubGrub/PubGrubPackageContainer.swift#L85-L106)). Incompatible tools versions are then turned into incompatibilities (`computeIncompatibleToolsVersionBounds`, L108+).
- **Fingerprints.** For remote source-control packages, SwiftPM records a version → revision fingerprint and warns or errors when a tag later points at a different commit (`checkIntegrity`, L183-242).

### Inferences
- A tool that only looks at tags (without fetching each tag's manifest) can over-report. It might suggest a version that SwiftPM would reject because of `swift-tools-version: 6.2` on a 6.1 toolchain, or because the manifest at that tag is missing. Report this as a caveat rather than trying to replicate it, since replicating it means fetching file contents per tag.

### Gaps
- I did not trace how the package-collections or `swift package show-dependencies` paths list versions. They are out of scope.

## 6. Package registry (`.package(id: "scope.name", …)`, SE-0292)

### Takeaway
For registry dependencies, versions come from the JSON keys of `GET /{scope}/{name}` → `{"releases": {"1.1.1": {...}}}`. SwiftPM parses each key with the *strict* TSC parser: exactly 3 core components, no `v` stripping, no lenient mode. It drops releases that have a `problem` object and sorts the rest itself with the same SemVer ordering. Registries do not support version-specific *tags*. They do support version-specific *manifests*.

### Cited Findings
- **Release listing.** `RegistryClient.getPackageMetadata` does `packageMetadata.releases.filter { $0.value.problem == nil }.compactMap { Version($0.key) }` ([Sources/PackageRegistry/RegistryClient.swift L271-272](https://github.com/swiftlang/swift-package-manager/blob/60ee711f97839792b7d3d695e32e09af24b23699/Sources/PackageRegistry/RegistryClient.swift#L271-L272)). Here `Version(_:)` is TSC's `init?(_ versionString:)` → `try? self.init(versionString: versionString)` with `usesLenientParsing` defaulting to false ([TSC L239-241](https://github.com/swiftlang/swift-tools-support-core/blob/838255cf5392012305171dc5a8826b00fe708419/Sources/TSCUtility/Version.swift#L239-L241)). So `1.2` or `v1.2.3` keys are silently ignored.
- **Ordering.** `RegistryPackageContainer.versionsDescending()` returns `metadata.versions.sorted(by: >)` ([Sources/Workspace/PackageContainer/RegistryPackageContainer.swift L90-98](https://github.com/swiftlang/swift-package-manager/blob/60ee711f97839792b7d3d695e32e09af24b23699/Sources/Workspace/PackageContainer/RegistryPackageContainer.swift#L90-L98)). Versions from paginated responses are merged and then sorted (`mergedMetadata.versions.sorted(by: >)`, RegistryClient.swift L209). Tools-version filtering works the same way as for git (L104-112).
- **Spec: version numbers.** A "Version Number" is "An identifier for a package release in accordance with the Semantic Versioning Specification (SemVer)", and "Precedence" is "as defined by" SemVer ([Documentation/PackageRegistry/Registry.md L65-73](https://github.com/swiftlang/swift-package-manager/blob/60ee711f97839792b7d3d695e32e09af24b23699/Documentation/PackageRegistry/Registry.md#L65-L73)).
- **Spec: the releases object.** The response "MUST contain a JSON object nested at a top-level `releases` key, whose keys are version numbers". A client "SHOULD consider any releases with an associated `problem` to be unavailable for the purposes of package resolution". Servers "SHOULD list releases in order of precedence… However, a client SHOULD NOT assume any specific ordering". A `Link: <…>; rel="latest-version"` header points to the highest-precedence release ([Registry.md L346-393](https://github.com/swiftlang/swift-package-manager/blob/60ee711f97839792b7d3d695e32e09af24b23699/Documentation/PackageRegistry/Registry.md#L346-L393)).
- **SE-0292 mapping and limits.** SE-0292 maps "List the available tags for a package | `git tag` | `GET /{scope}/{name}`". It states: "Package registries support version-specific _manifest_ selection… (for example, `Package@swift-5.3.swift`)… However, package registries don't support version-specific _tag_ selection." ([SE-0292](https://github.com/swiftlang/swift-evolution/blob/main/proposals/0292-package-registry-service.md)). Version-specific manifests are advertised via `Link … rel="alternate"; filename="Package@swift-4.2.swift"; swift-tools-version="4.2"` headers on `GET /{scope}/{name}/{version}/Package.swift` (Registry.md L562-607).

### Inferences
- For registry dependencies a tool should: GET `/{scope}/{name}` with `Accept: application/vnd.swift.registry.v1+json`; follow pagination `Link` headers; drop keys with a `problem`; parse keys with strict 3-component SemVer; and sort locally. Registry versions never have the `v`/2-component/duplicate-tag complications of git.

### Gaps
- I did not verify how SwiftPM handles a registry release key that differs from canonical form only by build metadata (for example `1.0.0` and `1.0.0+x` both listed). From the code they would collapse to one `Version` in sort and equality. The spec does not address it.
