# SwiftPM dependency requirement semantics (Package.swift and .pbxproj)

Primary sources were read from source checkouts pinned to these commits (late Nov 2026):
- SwiftPM `main` @ `60ee711f9` (2026-11-26). Note: `PackageDescription` now lives at `Sources/Runtimes/PackageDescription/`, not `Sources/PackageDescription/`.
- swift-tools-support-core (TSC) @ `838255cf5` (2026-11-24). It holds `Range<Version>.contains(version:)`, the function the resolver uses.
- tuist/XcodeProj @ `df6041d0d` (2026-11-10); yonaskolb/XcodeGen @ `fbde8662` (2026-11-26).

Abbreviations used in links: SPM = `github.com/swiftlang/swift-package-manager/blob/60ee711f97839792b7d3d695e32e09af24b23699`, TSC = `github.com/swiftlang/swift-tools-support-core/blob/838255cf5392012305171dc5a8826b00fe708419`, XP = `github.com/tuist/XcodeProj/blob/df6041d0dc3b493d38525bbc5b1fcd36bb99ff22`.

No Swift toolchain was available in the research container, so nothing here was compile-tested. Everything comes from reading source.

## Q1. Package.swift: every `.package(...)` form across PackageDescription 4 through 6.x, and its deprecation status

### Takeaway
Current source-control forms are `url:from:`, `url:_ Range`, `url:_ ClosedRange`, `url:exact:` (5.6+), `url:branch:` and `url:revision:` (5.5+), each with a `traits:` twin (6.1+). `.upToNextMajor/.upToNextMinor(from:)` are still non-deprecated because they resolve to `Range<Version>` statics. Three groups have been deprecated since tools 5.6: every `name:url:` form, the `Requirement` enum overload `.package(url:, .exact/.branch/.revision(...))`, and the `Requirement` enum itself. None of them is `obsoleted` (removed), so old manifests still compile. Local forms are `path:` (4.2+) and `name:path:` (5.2+, not deprecated). Registry forms are `id:from:`, `id:exact:`, `id:_ Range` and `id:_ ClosedRange` (5.7+, SE-0292). PackageDescription 3's `.Package(url:majorVersion:minor:)` is gone: the minimum supported tools version is 4.0.

### Cited Findings
**Source-control forms in current `PackageDependency.swift`, with availability:**
- `package(url:from:)` has no availability annotation, so it exists in all PD4+ versions. It is implemented as `return .package(url: url, .upToNextMajor(from: version))`. The doc comment says it allows "`1.2.3`, `1.2.4`, or `1.3.0`, but not `2.0.0`" for `from: "1.2.3"`. — [SPM PackageDependency.swift L313-318, L288-312](https://github.com/swiftlang/swift-package-manager/blob/60ee711f97839792b7d3d695e32e09af24b23699/Sources/Runtimes/PackageDescription/PackageDependency.swift#L288-L318)
- `package(name:url:from:)` is `introduced: 5.2, deprecated: 5.6, message: "use package(url:from:) instead"`. — [SPM PackageDependency.swift L378-385](https://github.com/swiftlang/swift-package-manager/blob/60ee711f97839792b7d3d695e32e09af24b23699/Sources/Runtimes/PackageDescription/PackageDependency.swift#L378-L385)
- `package(url:branch:)` and `package(url:revision:)` are `introduced: 5.5`. Their `name:` variants are `introduced: 5.5, deprecated: 5.6`. — [SPM PackageDependency.swift L400-511](https://github.com/swiftlang/swift-package-manager/blob/60ee711f97839792b7d3d695e32e09af24b23699/Sources/Runtimes/PackageDescription/PackageDependency.swift#L400-L511)
- `package(url:_ range: Range<Version>)` has no annotation (PD4+). Its doc says `"1.2.3"..<"1.2.6"` picks "`1.2.3`, `1.2.4`, `1.2.5`, but not `1.2.6`". `name:url:_ Range` is `introduced: 5.2, deprecated: 5.6`. — [SPM PackageDependency.swift L512-587](https://github.com/swiftlang/swift-package-manager/blob/60ee711f97839792b7d3d695e32e09af24b23699/Sources/Runtimes/PackageDescription/PackageDependency.swift#L512-L587)
- `package(url:_ range: ClosedRange<Version>)` has no annotation (PD4+). Its doc says `"1.2.3"..."1.2.6"` picks "1.2.3, 1.2.4, 1.2.5, as well as 1.2.6". `name:url:_ ClosedRange` is `introduced: 5.2, deprecated: 5.6`. — [SPM PackageDependency.swift L589-677](https://github.com/swiftlang/swift-package-manager/blob/60ee711f97839792b7d3d695e32e09af24b23699/Sources/Runtimes/PackageDescription/PackageDependency.swift#L589-L677)
- `package(url:exact:)` is `introduced: 5.6`. — [SPM PackageDependency.swift L770-776](https://github.com/swiftlang/swift-package-manager/blob/60ee711f97839792b7d3d695e32e09af24b23699/Sources/Runtimes/PackageDescription/PackageDependency.swift#L770-L776)
- `package(url:_ requirement: Package.Dependency.Requirement)` is `deprecated: 5.6, message: "use specific requirement APIs instead (e.g. use 'branch:' instead of '.branch')"`. The `name:url:_ requirement:` variant is `introduced: 5.2, deprecated: 5.6` and contains `precondition(!requirement.isLocalPackage, "Use `.package(path:)` API to declare a local package dependency")`. — [SPM PackageDependency.swift L813-838](https://github.com/swiftlang/swift-package-manager/blob/60ee711f97839792b7d3d695e32e09af24b23699/Sources/Runtimes/PackageDescription/PackageDependency.swift#L813-L838)
- Every `traits:` overload (`url:from:traits:`, `url:_:traits:`, `url:exact:traits:`, `url:branch:traits:`, `url:revision:traits:`, `path:traits:`, `name:path:traits:`, `id:...traits:`) is `introduced: 6.1`. — [SPM PackageDependency.swift](https://github.com/swiftlang/swift-package-manager/blob/60ee711f97839792b7d3d695e32e09af24b23699/Sources/Runtimes/PackageDescription/PackageDependency.swift)
- `grep -c obsoleted PackageDependency.swift` returns 0, so no dependency API has been removed (obsoleted) at any tools version. Deprecated forms only warn. — [SPM PackageDependency.swift](https://github.com/swiftlang/swift-package-manager/blob/60ee711f97839792b7d3d695e32e09af24b23699/Sources/Runtimes/PackageDescription/PackageDependency.swift)

**The requirement enums in `PackageRequirement.swift`:**
- The legacy `public enum Requirement { case exactItem(Version), rangeItem(Range<Version>), revisionItem(String), branchItem(String), localPackageItem }` is `@available(_PackageDescription, deprecated: 5.6)`. So are its factories `.exact(_)`, `.revision(_)` and `.branch(_)`. — [SPM PackageRequirement.swift L56-129](https://github.com/swiftlang/swift-package-manager/blob/60ee711f97839792b7d3d695e32e09af24b23699/Sources/Runtimes/PackageDescription/PackageRequirement.swift#L56-L129)
- The newer `SourceControlRequirement { case exact(Version), range(Range<Version>), revision(String), branch(String) }` is `introduced: 5.6`, but the factories that take it are `private` ("intentionally private to hide enum detail"). `RegistryRequirement { exact, range }` is `introduced: 999`, so it cannot be named in manifests. — [SPM PackageRequirement.swift L180-212](https://github.com/swiftlang/swift-package-manager/blob/60ee711f97839792b7d3d695e32e09af24b23699/Sources/Runtimes/PackageDescription/PackageRequirement.swift#L180-L212); [SPM PackageDependency.swift L840-857](https://github.com/swiftlang/swift-package-manager/blob/60ee711f97839792b7d3d695e32e09af24b23699/Sources/Runtimes/PackageDescription/PackageDependency.swift#L840-L857)
- `Range.upToNextMajor(from:)` and `Range.upToNextMinor(from:)` are statics on `Range where Bound == Version` with no deprecation. The deprecated `Requirement.upToNextMajor/Minor` duplicates are marked `@_disfavoredOverload`. So `.package(url: u, .upToNextMinor(from: "1.2.3"))` picks the non-deprecated `Range` overload. — [SPM PackageRequirement.swift L220-260](https://github.com/swiftlang/swift-package-manager/blob/60ee711f97839792b7d3d695e32e09af24b23699/Sources/Runtimes/PackageDescription/PackageRequirement.swift#L220-L260)

**Local and registry forms:**
- `package(path:)` has no annotation. `package(name:path:)` is `introduced: 5.2` and is not deprecated. — [SPM PackageDependency.swift L216-261](https://github.com/swiftlang/swift-package-manager/blob/60ee711f97839792b7d3d695e32e09af24b23699/Sources/Runtimes/PackageDescription/PackageDependency.swift#L216-L261)
- SE-0201 (local dependencies, `.package(path:)`) has status "Implemented (Swift 4.2)". — [SE-0201](https://github.com/swiftlang/swift-evolution/blob/main/proposals/0201-package-manager-local-dependencies.md)
- Registry: `package(id:from:)`, `package(id:exact:)`, `package(id:_ Range)` and `package(id:_ ClosedRange)` are all `introduced: 5.7`. `id:from:` calls `.upToNextMajor(from:)`. — [SPM PackageDependency.swift L887-1090](https://github.com/swiftlang/swift-package-manager/blob/60ee711f97839792b7d3d695e32e09af24b23699/Sources/Runtimes/PackageDescription/PackageDependency.swift#L887-L1090)
- SE-0292 is "Implemented (Swift 5.7)". Its text shows `.package(id: "mona.RegEx", .exact("2.0.0"))`. The shipped API has no `id:` + `Requirement` overload, so that example form does not match the shipped API. Use `id:exact:` instead. — [SE-0292](https://github.com/swiftlang/swift-evolution/blob/main/proposals/0292-package-registry-service.md); [SPM PackageDependency.swift](https://github.com/swiftlang/swift-package-manager/blob/60ee711f97839792b7d3d695e32e09af24b23699/Sources/Runtimes/PackageDescription/PackageDependency.swift#L887-L1090)

**History:**
- SE-0158 (Implemented, Swift 4.0) introduced the PD4 forms: `from:`, `.upToNextMajor(from:)`, `.upToNextMinor(from:)`, `.exact(...)`, `"1.2.3"..<"1.2.6"`, `"1.2.3"..."1.2.8"`, `.branch(...)` and `.revision(...)`. They replaced PD3's `.Package(url:majorVersion:)`, `.Package(url:majorVersion:minor:)` and `.Package(url:versions:)`. — [SE-0158](https://github.com/swiftlang/swift-evolution/blob/main/proposals/0158-package-manager-manifest-api-redesign.md)
- `ToolsVersion.minimumRequired = .v4`, so PD3 manifests are rejected. — [SPM ToolsVersion.swift L49](https://github.com/swiftlang/swift-package-manager/blob/60ee711f97839792b7d3d695e32e09af24b23699/Sources/PackageModel/ToolsVersion.swift#L49)
- SwiftPM 5.6 release notes: "`.package(name:, url:)` dependency syntax is deprecated in favor of `.package(url:)`". — [SPM ReleaseNotes/5.6.md](https://github.com/swiftlang/swift-package-manager/blob/60ee711f97839792b7d3d695e32e09af24b23699/Sources/PackageManagerDocs/Documentation.docc/ReleaseNotes/5.6.md)

**Writing `Version` values:**
- `Version` has `init(_ major: Int, _ minor: Int, _ patch: Int, prereleaseIdentifiers: [String] = [], buildMetadataIdentifiers: [String] = [])`. It traps (precondition) on negative numbers or identifiers that are not ASCII alphanumerics or "-". — [SPM Version.swift L67-92](https://github.com/swiftlang/swift-package-manager/blob/60ee711f97839792b7d3d695e32e09af24b23699/Sources/Runtimes/PackageDescription/Version.swift#L67-L92)
- `Version` conforms to `ExpressibleByStringLiteral` and `LosslessStringConvertible` (`init?(_ versionString:)`). It does not conform to `ExpressibleByStringInterpolation` (a grep of PackageDescription finds no such conformance). — [SPM Version+StringLiteralConvertible.swift](https://github.com/swiftlang/swift-package-manager/blob/60ee711f97839792b7d3d695e32e09af24b23699/Sources/Runtimes/PackageDescription/Version+StringLiteralConvertible.swift)
- Pitch, July 2026, not merged: "[Pitch] Disjoint Package Dependency Version Ranges" (author Jairon Terrero, SwiftPM PR #10339) proposes `.package(url:, versions: "1.1.0"..<"2.0.0", "2.1.0"..<"3.0.0", "3.3.0")`. It uses `introduced: 999.0` and the resolver's existing `VersionSetSpecifier.ranges`. No `versions:` API exists on `main` as of 2026-11-26. — [Swift Forums pitch](https://forums.swift.org/t/pitch-union-of-version-ranges-for-package-dependencies/88483); [SPM PackageDependency.swift](https://github.com/swiftlang/swift-package-manager/blob/60ee711f97839792b7d3d695e32e09af24b23699/Sources/Runtimes/PackageDescription/PackageDependency.swift)

### Inferences
- `@available(_PackageDescription, introduced: X)` is checked against the manifest's `swift-tools-version`. Using `exact:` in a 5.5 manifest, or `branch:` in a 5.4 manifest, is a compile error. Deprecated forms only warn once tools-version is 5.6 or later. A rewriter that switches forms, for example from `.exact("1.0.0")` to `exact: "1.0.0"`, must check the tools-version line first.
- A rewriter should recognise these forms: `from:`; `"a"..<"b"` and `"a"..."b"` (also with spaces, and with `Version(...)` operands); `.upToNextMajor(from:)` and `.upToNextMinor(from:)` as the range argument; `exact:`; `.exact("...")`; `branch:` and `.branch("...")`; `revision:` and `.revision("...")`; an optional leading `name:`; an optional trailing `traits:`; and the `id:` registry variants of all the version forms.
- Because `Version` lacks `ExpressibleByStringInterpolation`, `from: "\(v)"` should fail to type-check. Manifests that keep the version in a variable must therefore use `let v: Version = "1.2.3"`, `Version(1,2,3)` or `Version("1.2.3")!`. A literal-span editor will not see any of these. This is inferred from Swift's literal rules and was not compile-tested.

### Gaps
- I could not confirm from source exactly which PD version introduced `upToNextMinor` on `Range`. The file has no annotation, and SE-0158 shows it in the PD4 API, so it is PD4+.
- The exact PD4.0 vs 4.2 surface (for example, whether the `ClosedRange` overload existed at 4.0) is taken from SE-0158 examples, not from tagged 4.0 source.

## Q2. Exactly which versions each requirement admits (ranges, 0.x, prerelease, upper bounds)

### Takeaway
`from:`/`upToNextMajor(v)` admits `v ..< (v.major+1).0.0`, and `upToNextMinor(v)` admits `v ..< v.major.(v.minor+1).0`. Neither has a 0.x special case: `from: "0.1.0"` admits everything up to 1.0.0. A closed range `a...b` becomes `a ..< b.major.b.minor.(b.patch+1)`, and any prerelease or build identifiers on `b` are kept. Prerelease membership follows `Range.contains(version:)` in TSC:
- If neither bound has a prerelease, no prerelease version is admitted (`1.0.0..<2.0.0` rejects `1.5.0-beta`).
- If either bound has a prerelease, any prerelease inside the range is admitted (`from: "2.0.0-beta.1"` admits `2.0.0-beta.2`, `2.0.0`, `2.4.0-rc.1` …).
- A prerelease of a release upper bound is always rejected (`..<3.0.0` rejects `3.0.0-alpha`).

`exact:` uses SemVer equality, which ignores build metadata. Branch and revision pins match no version.

### Cited Findings
- `upToNextMajor(from:)` returns `version ..< Version(version.major + 1, 0, 0)`, and `upToNextMinor(from:)` returns `version ..< Version(version.major, version.minor + 1, 0)`. Neither function has a `major == 0` branch. — [SPM PackageRequirement.swift L220-231](https://github.com/swiftlang/swift-package-manager/blob/60ee711f97839792b7d3d695e32e09af24b23699/Sources/Runtimes/PackageDescription/PackageRequirement.swift#L220-L231)
- SE-0158 examples: `from: "1.5.8"` gives "1.5.8 ..< 2.0.0", and `.upToNextMinor(from: "1.5.8")` gives "1.5.8 ..< 1.6.0". — [SE-0158](https://github.com/swiftlang/swift-evolution/blob/main/proposals/0158-package-manager-manifest-api-redesign.md)
- Closed range conversion: "// Increase upperbound's patch version by one." `let upperBound = Version(upper.major, upper.minor, upper.patch + 1, prereleaseIdentifiers: upper.prereleaseIdentifiers, buildMetadataIdentifiers: upper.buildMetadataIdentifiers)` followed by `.range(closedRange.lowerBound ..< upperBound)`. The code is identical for `url:` (L697-709) and `id:` (L1081-1090). — [SPM PackageDependency.swift L697-709](https://github.com/swiftlang/swift-package-manager/blob/60ee711f97839792b7d3d695e32e09af24b23699/Sources/Runtimes/PackageDescription/PackageDependency.swift#L697-L709)
- The manifest JSON is converted to the model as `case .range(lowerBound, upperBound): self = .range(lower..<upper)` and `case .exact(v): self = .exact(...)`. — [SPM ManifestJSONParser.swift L307-335](https://github.com/swiftlang/swift-package-manager/blob/60ee711f97839792b7d3d695e32e09af24b23699/Sources/PackageLoading/ManifestJSONParser.swift#L307-L335)
- Constraint mapping: `.range(range)` maps to `.versionSet(.range(range))` and `.exact(v)` maps to `.versionSet(.exact(v))`. Both `.revision(id)` and `.branch(name)` map to `.revision(...)`, so they are not version sets. — [SPM PackageGraphRoot.swift L201-227](https://github.com/swiftlang/swift-package-manager/blob/60ee711f97839792b7d3d695e32e09af24b23699/Sources/PackageGraph/PackageGraphRoot.swift#L201-L227)
- `VersionSetSpecifier.contains`: `.range(let range)` returns `range.contains(version: version)`, and `.exact(let v)` returns `v == version`. — [SPM VersionSetSpecifier.swift L455-470](https://github.com/swiftlang/swift-package-manager/blob/60ee711f97839792b7d3d695e32e09af24b23699/Sources/PackageGraph/VersionSetSpecifier.swift#L455-L470)
- The core prerelease rule in TSC is:
  ```swift
  extension Range where Bound == Version {
      public func contains(version: Version) -> Bool {
          if !version.prereleaseIdentifiers.isEmpty {
              // If the range does not contain prerelease identifiers, return false.
              if lowerBound.prereleaseIdentifiers.isEmpty && upperBound.prereleaseIdentifiers.isEmpty { return false }
              // Reject 2.0.0-alpha when upper bound is 2.0.0.
              if upperBound.prereleaseIdentifiers.isEmpty && upperBound.isEqualWithoutPrerelease(version) { return false }
          }
          if lowerBound == version { return true }
          return version >= lowerBound && version < upperBound
      }
  }
  ```
  `isEqualWithoutPrerelease` compares major, minor and patch only. Plain `Range.contains(_:)` is overridden to `fatalError("contains(_:) is unavailable, use contains(version:)")`. — [TSC Version.swift L345-370, L163-165](https://github.com/swiftlang/swift-tools-support-core/blob/838255cf5392012305171dc5a8826b00fe708419/Sources/TSCUtility/Version.swift#L345-L370)
- Ordering follows SemVer 2.0: the version core is compared first, then a prerelease sorts below its release, numeric identifiers compare numerically and sort below alphanumeric ones, and a shorter identifier list sorts lower. `==` is `!(lhs < rhs) && !(lhs > rhs)`, so build metadata is ignored. — [SPM PackageDescription Version.swift L95-160](https://github.com/swiftlang/swift-package-manager/blob/60ee711f97839792b7d3d695e32e09af24b23699/Sources/Runtimes/PackageDescription/Version.swift#L95-L160); [SPM ReleaseNotes/5.6.md](https://github.com/swiftlang/swift-package-manager/blob/60ee711f97839792b7d3d695e32e09af24b23699/Sources/PackageManagerDocs/Documentation.docc/ReleaseNotes/5.6.md) ("comparison logic now ignores build metadata identifiers")
- The resolver can still pick a prerelease through intersection. Term.swift says: "The intersection between release and pre-release ranges is allowed to produce a pre-release range. This means that the solver is allowed to make a pre-release version decision even when some of the versions didn't allow pre-releases." Its example: `"0.0.1"..<"1.0.0"` plus another dependent's `"0.0.4-latest"..<"0.0.6"` can resolve to `0.0.4-alpha5`. `isValidDecision` compares against `requirement.withoutPrereleases` in this case. — [SPM Term.swift L105-140](https://github.com/swiftlang/swift-package-manager/blob/60ee711f97839792b7d3d695e32e09af24b23699/Sources/PackageGraph/Resolution/PubGrub/Term.swift#L105-L140)
- The resolver decides packages whose terms do not allow prereleases first: "Prefer packages that don't allow pre-release versions … we'd always prefer release versions." `supportsPrereleases` is true when either bound of a range (or the exact version) has prerelease identifiers. — [SPM PubGrubDependencyResolver.swift L840-856](https://github.com/swiftlang/swift-package-manager/blob/60ee711f97839792b7d3d695e32e09af24b23699/Sources/PackageGraph/Resolution/PubGrub/PubGrubDependencyResolver.swift#L840-L856); [SPM VersionSetSpecifier.swift L473-560](https://github.com/swiftlang/swift-package-manager/blob/60ee711f97839792b7d3d695e32e09af24b23699/Sources/PackageGraph/VersionSetSpecifier.swift#L473-L560)
- Internal `nextPatch()` returns `x.y.(z+1)` for a release and `x.y.z-<pre>.0` for a prerelease. A one-patch range collapses to `.exact` inside `union(from:)`. — [SPM PackageGraph/Version+Extensions.swift L16-22](https://github.com/swiftlang/swift-package-manager/blob/60ee711f97839792b7d3d695e32e09af24b23699/Sources/PackageGraph/Version+Extensions.swift#L16-L22); [SPM VersionSetSpecifier.swift L100-148](https://github.com/swiftlang/swift-package-manager/blob/60ee711f97839792b7d3d695e32e09af24b23699/Sources/PackageGraph/VersionSetSpecifier.swift#L100-L148)
- Available versions come from git tags. A leading lowercase `v` is stripped, and tags are parsed with `usesLenientParsing: true`, which accepts two-component tags such as `1.2` (read as 1.2.0). When tags with a tools-version suffix exist (`versionSpecificKeys`, such as `1.2.3@swift-5`), only those tags are used. — [SPM Basics/Version+Extensions.swift L19-25](https://github.com/swiftlang/swift-package-manager/blob/60ee711f97839792b7d3d695e32e09af24b23699/Sources/Basics/Version+Extensions.swift#L19-L25); [SPM SourceControlPackageContainer.swift L505-534](https://github.com/swiftlang/swift-package-manager/blob/60ee711f97839792b7d3d695e32e09af24b23699/Sources/Workspace/PackageContainer/SourceControlPackageContainer.swift#L505-L534); [TSC Version.swift L105-121](https://github.com/swiftlang/swift-tools-support-core/blob/838255cf5392012305171dc5a8826b00fe708419/Sources/TSCUtility/Version.swift#L105-L121); SwiftPM 5.6 notes: "A tag with the form `X.Y` will be treated as `X.Y.0`" — [ReleaseNotes/5.6.md](https://github.com/swiftlang/swift-package-manager/blob/60ee711f97839792b7d3d695e32e09af24b23699/Sources/PackageManagerDocs/Documentation.docc/ReleaseNotes/5.6.md)

### Inferences
The table below applies the cited code rules. It was not run.

| Requirement | Internal range | Admits | Rejects |
|---|---|---|---|
| `from: "1.2.3"` | `1.2.3..<2.0.0` | 1.2.3, 1.9.9 | 1.5.0-beta, 2.0.0-alpha, 2.0.0 |
| `from: "0.1.0"` | `0.1.0..<1.0.0` | 0.2.0, 0.99.0 (no 0.x special case) | 1.0.0 |
| `.upToNextMinor(from: "0.1.2")` | `0.1.2..<0.2.0` | 0.1.9 | 0.2.0 |
| `from: "2.0.0-beta.1"` | `2.0.0-beta.1..<3.0.0` | 2.0.0-beta.2, 2.0.0-rc.1, 2.0.0, 2.5.0, **2.5.0-beta** (lower bound has a prerelease) | 2.0.0-alpha (below the lower bound), 3.0.0-alpha (release-upper rule) |
| `"1.0.0"..<"2.0.0"` | same | 1.x releases | 1.5.0-beta, 2.0.0-alpha |
| `"1.0.0"..<"2.0.0-beta"` | same | 1.5.0-beta and 2.0.0-alpha (a prerelease upper bound enables prereleases) | 2.0.0-beta, 2.0.0 |
| `"1.2.3"..."1.2.6"` | `1.2.3..<1.2.7` | 1.2.6, 1.2.6+meta | 1.2.7-beta (no prerelease bound), 1.2.7 |
| `"1.0.0"..."2.0.0-beta.1"` | `1.0.0..<2.0.1-beta.1` | 2.0.0-beta.1, **2.0.0 and 2.0.1-alpha** (a quirk: the closed range admits versions above its stated maximum) | 2.0.1 |
| `exact: "1.2.3"` | `.exact(1.2.3)` | 1.2.3, and 1.2.3+build (`==` ignores build metadata) | everything else |
| `branch:` / `revision:` | `.revision(...)` | no tagged version | not applicable |

Implications for a checker:
- Because of the "reject `X.Y.Z-pre` when the upper bound is the release `X.Y.Z`" rule, the next major's prereleases never satisfy `from:`/`upToNextMajor`, and the next minor's never satisfy `upToNextMinor`.
- A tool that keeps the "baseline is a prerelease" behaviour (see CLAUDE.md) matches SwiftPM only partly. Once the lower bound has a prerelease, SwiftPM admits every prerelease in the range, not only later prereleases of the same version.
- An empty or inverted range such as `"2.0.0"..<"1.0.0"` should trap in Swift's `..<` precondition while the manifest is evaluated. This is stdlib behaviour and was not tested here.
- A simple `v >= lo && v < hi` check, or a `v.major == min.major` check, without the TSC prerelease rules will over-admit prereleases in release ranges. For example, it would accept 1.5.0-beta for `1.0.0..<2.0.0`. The project's `satisfies()` in `Sources/SPMUpdateCore/Requirement.swift` (L38-54) uses exactly this kind of check: it has no prerelease rule, and it treats closed ranges as `v <= hi` rather than `..< patch+1`, keeping the prerelease. This matters only when `v` or `hi` has a prerelease.

### Gaps
- I did not find an official SwiftPM document (as opposed to code comments) that states the prerelease-in-range policy. The source above is authoritative, but it could change without a doc update.
- I did not verify whether the `Hashable` conformance of TSC `Version` ignores build metadata, which matters when tags `1.2.3` and `1.2.3+x` coexist.

## Q3. Xcode `.pbxproj` requirement blocks: kinds, keys, maximumVersion semantics, local references, quoting

### Takeaway
`XCRemoteSwiftPackageReference.requirement` is a flat dictionary with these kinds and keys:

| `kind` | Keys |
|---|---|
| `upToNextMajorVersion` | `minimumVersion` only |
| `upToNextMinorVersion` | `minimumVersion` only |
| `exactVersion` | `version` |
| `versionRange` | `minimumVersion`, `maximumVersion` |
| `branch` | `branch` |
| `revision` | `revision` |

The upToNext kinds carry no `maximumVersion`. Keys are written alphabetically after `isa`, so a `versionRange` block reads `kind; maximumVersion; minimumVersion`. `maximumVersion` is treated as exclusive (`min..<max`) by third-party tools (Dependabot) and by Xcode's UI notation. I found no Apple primary source that states this.

Xcode 15+ local packages are `XCLocalSwiftPackageReference { isa; relativePath; }`, with an optional `traits` array.

Values are left unquoted only if every character is in `[A-Za-z0-9_$./]` and the value contains neither `//` nor `___`. Anything else is double-quoted, with `\\`, `\"`, `\t` and `\n` escaped. So `1.2.3` is unquoted, but `"2.0.0-beta.1"`, `"1.0.0+build"`, `"release-1.0"` and URLs are quoted.

### Cited Findings
- XcodeProj models the enum as `upToNextMajorVersion(String)`, `upToNextMinorVersion(String)`, `range(from:to:)`, `exact(String)`, `branch(String)` and `revision(String)`. Decoding: `kind == "versionRange"` reads `minimumVersion` and `maximumVersion`. `"upToNextMinorVersion"` and `"upToNextMajorVersion"` read only `minimumVersion`. `"exactVersion"` reads `version`, and `"branch"` and `"revision"` read keys of the same name. Any other kind hits `fatalError("XCRemoteSwiftPackageReference kind '\(kind)' not supported")`. Encoding writes the same key sets, with no `maximumVersion` for the upToNext kinds. — [XP XCRemoteSwiftPackageReference.swift L13-91](https://github.com/tuist/XcodeProj/blob/df6041d0dc3b493d38525bbc5b1fcd36bb99ff22/Sources/XcodeProj/Objects/SwiftPackage/XCRemoteSwiftPackageReference.swift#L13-L91)
- The reference object has the keys `isa`, `repositoryURL`, `requirement` (optional) and `traits` (optional `[String]`). — [XP XCRemoteSwiftPackageReference.swift L95-153](https://github.com/tuist/XcodeProj/blob/df6041d0dc3b493d38525bbc5b1fcd36bb99ff22/Sources/XcodeProj/Objects/SwiftPackage/XCRemoteSwiftPackageReference.swift#L95-L153)
- Example Xcode-format output from the XcodeProj fixture:
  ```
  42AA19FF22AAF0D600428760 /* XCRemoteSwiftPackageReference "RxSwift" */ = {
      isa = XCRemoteSwiftPackageReference;
      repositoryURL = "https://github.com/ReactiveX/RxSwift";
      requirement = {
          kind = upToNextMajorVersion;
          minimumVersion = 5.0.1;
      };
  };
  ```
  — [XP Fixtures/iOS/ProjectWithXCLocalSwiftPackageReference.xcodeproj/project.pbxproj L555-564](https://github.com/tuist/XcodeProj/blob/df6041d0dc3b493d38525bbc5b1fcd36bb99ff22/Fixtures/iOS/ProjectWithXCLocalSwiftPackageReference.xcodeproj/project.pbxproj#L555-L564)
- `XCLocalSwiftPackageReference` appears in its own section: `C9FDF5C52AD604310096A37A /* XCLocalSwiftPackageReference "MyLocalPackage" */ = { isa = XCLocalSwiftPackageReference; relativePath = MyLocalPackage; };`. The model has `relativePath: String` (required) and `traits`. For local packages, `XCSwiftPackageProductDependency` may have no `package` key. — [XP fixture L548-576](https://github.com/tuist/XcodeProj/blob/df6041d0dc3b493d38525bbc5b1fcd36bb99ff22/Fixtures/iOS/ProjectWithXCLocalSwiftPackageReference.xcodeproj/project.pbxproj#L548-L576); [XP XCLocalSwiftPackageReference.swift](https://github.com/tuist/XcodeProj/blob/df6041d0dc3b493d38525bbc5b1fcd36bb99ff22/Sources/XcodeProj/Objects/SwiftPackage/XCLocalSwiftPackageReference.swift)
- Key order: XcodeProj's encoder sorts dictionary keys with `isa` first and the rest by `left.key.string < right.key.string`, mirroring Xcode. So `versionRange` is written as `kind`, `maximumVersion`, `minimumVersion`. — [XP PBXProjEncoder.swift L385-406](https://github.com/tuist/XcodeProj/blob/df6041d0dc3b493d38525bbc5b1fcd36bb99ff22/Sources/XcodeProj/Objects/Project/PBXProjEncoder.swift#L385-L406)
- Quoting rules (XcodeProj `CommentedString.validString`):
  - `""` is written as `""`.
  - `"true"`/`"false"` become `YES`/`NO`.
  - A value is left bare if every byte is `_`, `$`, `.`…`9` (which includes `.`, `/` and digits), `A`…`Z` or `a`…`z`, unless it contains `_` or `/` and also contains `//` or `___`.
  - Otherwise the value is quoted, escaping `\` as `\\`, `"` as `\"`, tab as `\t` and newline as `\n`.

  — [XP CommentedString.swift L48-93, L123-200](https://github.com/tuist/XcodeProj/blob/df6041d0dc3b493d38525bbc5b1fcd36bb99ff22/Sources/XcodeProj/Utils/CommentedString.swift#L48-L200)
- Evidence that `maximumVersion` is exclusive:
  - Dependabot's pbxproj parser converts `versionRange` with `requirement_string = "\"#{min_version}\"..<\"#{max_version}\""` (half-open). Its `VERSION_NUMBER_PATTERN = /[0-9A-Za-z.+-]+/` only matches unquoted values. — [dependabot-core pbxproj_parser.rb](https://github.com/dependabot/dependabot-core/blob/main/swift/lib/dependabot/swift/file_parser/pbxproj_parser.rb)
  - Dependabot's fixture uses `kind = versionRange; minimumVersion = 5.1.0; maximumVersion = 7.0.1;`. — [dependabot fixture](https://github.com/dependabot/dependabot-core/blob/main/swift/spec/fixtures/projects/xcode_project_version_range/MyApp.xcodeproj/project.pbxproj)
  - A Dependabot issue describes Xcode's "Dependency Rule → Range of Versions" with the example `1.0.0 ..< 2.0.0`. — [dependabot-core #16381](https://github.com/dependabot/dependabot-core/issues/16381) (via search snippet only; the issue could not be fetched)
- Apple's "Adding package dependencies to your app" page describes the rules (up to next major or minor, "a specific version range or an exact version", branch, commit) without stating whether the range is inclusive. — [Apple docs](https://developer.apple.com/documentation/xcode/adding-package-dependencies-to-your-app)
- XcodeGen spec forms are `majorVersion`/`from`, `minorVersion`, `exactVersion`/`version`, `minVersion` + `maxVersion`, `branch` and `revision`. The documented example `minVersion: 1.0.0, maxVersion: 1.2.9` is ambiguous about inclusivity. — [XcodeGen ProjectSpec.md](https://github.com/yonaskolb/XcodeGen/blob/fbde86621dd2e230a9e3f8d0380ef00841d524d4/Docs/ProjectSpec.md#swift-package)
- An XcodeGen test fixture contains `kind = exactVersion; version = 6.0;`, a two-component version written into the pbxproj. — [XcodeGen Tests/Fixtures/SPM/SPM.xcodeproj/project.pbxproj L681-684](https://github.com/yonaskolb/XcodeGen/blob/fbde86621dd2e230a9e3f8d0380ef00841d524d4/Tests/Fixtures/SPM/SPM.xcodeproj/project.pbxproj#L681-L684)

### Inferences
- A pbxproj editor should rewrite only `minimumVersion` for the upToNext kinds. It should not add `maximumVersion`, because neither XcodeProj nor Xcode fixtures include one.
- An editor must quote any new value that contains `-` or `+`, for example `minimumVersion = "2.0.0-beta.1";`. Its parser must accept both quoted and bare values. Dependabot's regex shows that naive parsers miss quoted prerelease values.
- Because keys are sorted, the parser must not assume `minimumVersion` comes before `maximumVersion`. Hand-written fixtures (Dependabot's) use the opposite order to Xcode's.
- For `versionRange`, keep the existing `maximumVersion` when it still lies above the new minimum. Otherwise the rewrite must also move `maximumVersion` (exclusive) to avoid an empty range.

### Gaps
- No Apple primary source (Xcode release notes or docs) states that `maximumVersion` is exclusive, nor how Xcode handles a prerelease `minimumVersion` for upToNext kinds. I assume it maps to the same SwiftPM `Range`/TSC `contains` logic, but that is unverified, because Xcode's SwiftPM integration is closed-source.
- Whether Xcode accepts two-component (`6.0`) or `v`-prefixed values in pbxproj requirement keys was not verified.
- The Xcode version that introduced `XCLocalSwiftPackageReference` (commonly said to be Xcode 15) is not confirmed by a primary Apple source here. XcodeProj's fixture IDs date from 2023, which is consistent with that but is not proof.

## Q4. Surprising edge cases: "v" prefixes, two-component strings, build metadata, invalid strings

### Takeaway
Version strings in Package.swift are strict. They must have exactly 3 numeric components and be ASCII, with optional `-pre` and `+build`, and no `v` prefix. `from: "1.2"` and `from: "v1.2.3"` compile, but manifest loading fails with "Invalid semantic version string '…'", because the error is collected at runtime and reported by the loader. Git tags are lenient: a `v` prefix is allowed and `X.Y` is read as `X.Y.0`. Build metadata is kept in requirements but ignored for comparison and equality.

### Cited Findings
- `Version.init(stringLiteral:)`: on a parse failure it runs `errors.append("Invalid semantic version string '\(value)'")` followed by `self.init(0, 0, 0)` "to report error to the invoking tool (like swift build) gracefully rather than just crashing". — [SPM Version+StringLiteralConvertible.swift L17-28](https://github.com/swiftlang/swift-package-manager/blob/60ee711f97839792b7d3d695e32e09af24b23699/Sources/Runtimes/PackageDescription/Version+StringLiteralConvertible.swift#L17-L28)
- `Version.init?(_ versionString:)` has three rules:
  - it requires `versionString.allSatisfy(\.isASCII)`;
  - the core must have `versionCoreIdentifiers.count == 3`, all parsed by `Int(...)` (so `v1` fails);
  - prerelease and build identifiers may contain only letters, digits and `-`, and the first `-` counts as the prerelease delimiter only if it comes before any `+`.

  — [SPM Version+StringLiteralConvertible.swift L49-91](https://github.com/swiftlang/swift-package-manager/blob/60ee711f97839792b7d3d695e32e09af24b23699/Sources/Runtimes/PackageDescription/Version+StringLiteralConvertible.swift#L49-L91)
- A non-empty `errors` array makes the loader throw `ManifestParseError.runtimeManifestErrors(input.errors)`. — [SPM ManifestJSONParser.swift L82-84](https://github.com/swiftlang/swift-package-manager/blob/60ee711f97839792b7d3d695e32e09af24b23699/Sources/PackageLoading/ManifestJSONParser.swift#L82-L84); [SPM PackageDescription.swift L643-653](https://github.com/swiftlang/swift-package-manager/blob/60ee711f97839792b7d3d695e32e09af24b23699/Sources/Runtimes/PackageDescription/PackageDescription.swift#L643-L653)
- Tags use `Version(tag:)`, which drops a leading `"v"` (lowercase only) and calls `init(versionString:usesLenientParsing: true)`. Lenient parsing allows a 2-component core, with patch assumed to be `0`. — [SPM Basics/Version+Extensions.swift L19-25](https://github.com/swiftlang/swift-package-manager/blob/60ee711f97839792b7d3d695e32e09af24b23699/Sources/Basics/Version+Extensions.swift#L19-L25); [TSC Version.swift L100-121](https://github.com/swiftlang/swift-tools-support-core/blob/838255cf5392012305171dc5a8826b00fe708419/Sources/TSCUtility/Version.swift#L100-L121)
- Build metadata is kept through closed-range conversion (`buildMetadataIdentifiers: upper.buildMetadataIdentifiers`) but ignored by `<` and `==`. — [SPM PackageDependency.swift L702-708](https://github.com/swiftlang/swift-package-manager/blob/60ee711f97839792b7d3d695e32e09af24b23699/Sources/Runtimes/PackageDescription/PackageDependency.swift#L702-L708); [SPM Version.swift L95-160](https://github.com/swiftlang/swift-package-manager/blob/60ee711f97839792b7d3d695e32e09af24b23699/Sources/Runtimes/PackageDescription/Version.swift#L95-L160)
- SwiftPM 5.6 made parsing strict SemVer 2.0 ("treats the first '-' … as the delimiter … only if there is no preceding '+'"). Before 5.6, parsing and comparison were looser. — [SPM ReleaseNotes/5.6.md](https://github.com/swiftlang/swift-package-manager/blob/60ee711f97839792b7d3d695e32e09af24b23699/Sources/PackageManagerDocs/Documentation.docc/ReleaseNotes/5.6.md)

### Inferences
- When a rewriter takes a version from a tag such as `v1.4` or `1.4`, it must normalise it to `1.4.0` before writing it into Package.swift. Writing the raw tag text produces a manifest that fails to load.
- `from: "1.2.3+build"` is legal. It behaves exactly like `from: "1.2.3"` because build metadata is ignored, so a bump should drop or keep the metadata deliberately.
- `Version(1, 2, 3)` and `Version(1,2,3, prereleaseIdentifiers: ["beta", "1"])` are valid operands everywhere a string literal is (for example `Version(1,0,0)..<Version(2,0,0)`). A span editor that only handles string literals will skip these silently, or must flag them as unsupported.
- Because invalid strings become `0.0.0` plus an error rather than a compile failure, a manifest with a typo still compiles and "type-checks". Only `swift package describe`/`resolve` exposes the problem, so a rewriter should check its own output.

### Gaps
- I did not compile-test `from: "1.2"`, `from: "\(x)"` or `"2.0.0"..<"1.0.0"` (no toolchain in the research environment). The behaviour above is inferred from source and Swift language rules.
- Pre-5.6 parsing details (for example, how `1.0.0+build-1` was split) were not checked against older tagged sources.
