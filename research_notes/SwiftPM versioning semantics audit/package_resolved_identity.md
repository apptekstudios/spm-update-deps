# Package.resolved formats and SwiftPM package identity

Primary source: swiftlang/swift-package-manager `main`, shallow clone at commit `60ee711f97839792b7d3d695e32e09af24b23699` (committed 2026-11-26). Paths below are relative to that repo; links point at that commit. Cross-check source: dependabot/dependabot-core `swift/` ecosystem (`main`, 2026-11-27).

- RPS = [Sources/PackageGraph/ResolvedPackagesStore.swift](https://github.com/swiftlang/swift-package-manager/blob/60ee711f97839792b7d3d695e32e09af24b23699/Sources/PackageGraph/ResolvedPackagesStore.swift). It was renamed from `PinsStore.swift`; `public typealias PinsStore = ResolvedPackagesStore` is kept as a deprecated alias.
- PI = [Sources/PackageModel/PackageIdentity.swift](https://github.com/swiftlang/swift-package-manager/blob/60ee711f97839792b7d3d695e32e09af24b23699/Sources/PackageModel/PackageIdentity.swift)

## Q1. Package.resolved schema versions 1, 2, 3: exact structure, who writes which, and whether a v4 exists

### Takeaway
There are exactly three schemas, and SwiftPM `main` as of 2026-11-26 rejects anything else with `unknown 'Package.resolved' version`. v1 nests pins under `object.pins`, with `package`/`repositoryURL`. v2 has top-level `pins`, with `identity`/`kind`/`location`. v3 is v2 plus a top-level `originHash`. SwiftPM picks the schema from the root manifests' minimum **tools version**, not the compiler version: v1 below 5.6, v2 for 5.6 to 5.9, v3 above 5.9 (5.10+). I found no v4.

### Cited Findings
- **Loader dispatch.** The loader first decodes `{ "version": Int }`, then switches on it: `case V1.version` (1), `case V2.version` (2) and `case V3.version` (3). `default: throw StringError("unknown 'Package.resolved' version '\(version.version)' at '\(self.path)'.")`. Only v3 returns an `originHash`; v1 and v2 return `originHash: .none`. — [RPS `load(mirrors:)`](https://github.com/swiftlang/swift-package-manager/blob/60ee711f97839792b7d3d695e32e09af24b23699/Sources/PackageGraph/ResolvedPackagesStore.swift)
- **Duplicate entries.** Every schema rejects duplicate identities: `throw StringError("duplicated entry for package \"\(iterator.packageRef.identity)\"")`. Identity equality is case-insensitive (see Q4), so two pins that differ only by case are a load error. — RPS
- **Writer selection (exact code).**
  ```swift
  if toolsVersion > .v5_9  { V3(pins:, mirrors:, originHash:) }
  else if toolsVersion >= .v5_6 { V2(pins:, mirrors:) }
  else { V1(...).toLegacyJSON() }   // pretty-printed legacy JSON
  ```
  The `toolsVersion` passed in is `rootManifestsMinimumToolsVersion`. Other save-time rules: a trailing newline is appended on non-Windows (`rdar://83646952`), and the file is **deleted** if there are zero pins (`removeIfEmpty`). — RPS `save(...)`; [Sources/Workspace/Workspace+ResolvedPackages.swift](https://github.com/swiftlang/swift-package-manager/blob/60ee711f97839792b7d3d695e32e09af24b23699/Sources/Workspace/Workspace+ResolvedPackages.swift) (`saveState(toolsVersion: rootManifestsMinimumToolsVersion, originHash:)`)
- **When the file is rewritten.** `saveResolvedFile` compares the new pins with the persisted ones, matching identity plus canonical location, and skips the write if nothing changed. The code comments: "subtle changes between versions of SwiftPM could treat URLs differently in which case we don't want to cause unnecessary churn". — Workspace+ResolvedPackages.swift
- **v1 structure.** `{ "version": 1, "object": { "pins": [ { "package": String?, "repositoryURL": String, "state": { "branch": String?, "revision": String, "version": String? } } ] } }`. In v1, `revision` is non-optional, and only remote or local source control can be written; registry pins throw `invalid package type`. On load there is no `identity` field, so SwiftPM computes it: `let identity = PackageIdentity(urlString: location) // FIXME: pin store should also encode identity`, with `location = mirrors.effective(for: pin.repositoryURL)`. A location that parses as an absolute path becomes `.localSourceControl`. `package` is the legacy package *name*, not the identity. Test fixture: `"package": "Clang_C", "repositoryURL": "https://github.com/something/Clang_C.git"` loads as identity `clang_c`. — RPS `V1`; [Tests/WorkspaceTests/ResolvedPackagesStoreTests.swift `testLoadingSchema1`](https://github.com/swiftlang/swift-package-manager/blob/60ee711f97839792b7d3d695e32e09af24b23699/Tests/WorkspaceTests/ResolvedPackagesStoreTests.swift)
- **v2 structure.** `{ "version": 2, "pins": [ { "identity": String, "kind": "localSourceControl"|"remoteSourceControl"|"registry", "location": String, "originalLocation": String?, "state": { "version": String?, "branch": String?, "revision": String? } } ] }`. The `Kind` enum has exactly those three raw values.
  - For `.registry`, the writer sets `location = "" // FIXME: this is likely not correct`.
  - `originalLocation` is the SCM URL of a registry package that SwiftPM transformed from a source-control dependency (`originalScmUrl`). Older files that lack it load fine.
  - Pins are sorted by identity, compared case-insensitively.
  - Null optional fields are omitted by `JSONEncoder` rather than written as `null`. Test fixtures show `"state": { "revision": "...", "version": "1.0.2" }` with no `branch` key.
  - — RPS `V2`; ResolvedPackagesStoreTests `testLoadingSchema2`
- **v3 structure.** `struct V3 { let version: Int; let originHash: String?; let pins: [V2.Pin] }`. The pin objects are identical to v2. Fixture: `{"version": 3, "originHash": "abc123", "pins": [{"identity": "apple.swift-argument-parser", "kind": "registry", "location": "", "originalLocation": "...", "state": {"version": "1.7.0"}}]}`. — RPS `V3`; ResolvedPackagesStoreTests `testLoadingSchema3RegistryPinWithOriginalLocation`
- **What `originHash` is.** `originHash` is the SHA-256 of the concatenated contents of every root package's manifest file, plus the `locationString` of each root-level dependency. The latter is how Xcode project-level package references feed in.
  ```swift
  var content = try root.packages.reduce(into: "") { ... partial.append(self.fileSystem.readFileContents(path)) }
  content += root.dependencies.reduce(into: "") { partial, element in partial += element.locationString }
  return content.sha256Checksum
  ```
  When the stored hash matches, SwiftPM resolves from Package.resolved without re-resolving ("origin hash matches manifest dependencies, attempting resolution based on this file"). — [Sources/Workspace/Workspace+Dependencies.swift `computeResolvedFileOriginHash`](https://github.com/swiftlang/swift-package-manager/blob/60ee711f97839792b7d3d695e32e09af24b23699/Sources/Workspace/Workspace+Dependencies.swift)
- **v2 history.** SwiftPM's CHANGELOG under "Swift 5.6", PR #3717, says: "Introduce a second version of `Package.resolved` file format which more accurately captures package identity." — [CHANGELOG.md](https://github.com/swiftlang/swift-package-manager/blob/60ee711f97839792b7d3d695e32e09af24b23699/CHANGELOG.md)
- **v3 history.** v3 was added in swift-package-manager PR #6698, "prefer versions in package.resolved file when one exists and matches the original manifest" by tomerd, merged on Aug 8, 2023. Its description: "compute a hash of the source for the package.resolved file and use it to decide if dependency resolution is required". The SwiftPM CHANGELOG does not mention v3. — [Swift Forums "Package.resolved versions" (2026-05-12, replies by ole and Kyle-Ye)](https://forums.swift.org/t/package-resolved-versions/86664)
- **Xcode in practice.** Developers report Xcode 15.3 rewriting files to `"version" : 3`. Xcode Cloud on Xcode 15.2 failed on v3 files with "unknown 'PinsStorage' version '3'". Xcode 13.2.1 failed on v2 files with "unsupported schema version 2". — [Apple Dev Forums 755995 (originHash)](https://developer.apple.com/forums/thread/755995); [smittytone blog, Xcode 15.3](https://blog.smittytone.net/2024/04/25/xcode-15-3-zaps-swift-packages-heres-how-you-fix-it/); [Apple Dev Forums 704717](https://developer.apple.com/forums/thread/704717). These are search-result summaries of forum posts, not official statements.
- **Format documentation.** There is no formal published spec for the format. — [Swift Forums "Is the Package.resolved format specified anywhere?"](https://forums.swift.org/t/is-the-package-resolved-format-specified-anywhere/59015) (search-result summary)
- **Dependabot cross-check.** Dependabot's parser supports exactly versions 1, 2 and 3: `1 => { url: "repositoryURL", identity: "package", state: "state" }, 2 => { url: "location", identity: "identity" ...}, 3 => same as 2`. It reads `object.pins` for v1 and top-level `pins` otherwise ("v2 and v3 use the same top-level "pins" key"), and raises on other versions. — [dependabot-core swift/lib/dependabot/swift/file_parser/package_resolved_parser.rb](https://github.com/dependabot/dependabot-core/blob/main/swift/lib/dependabot/swift/file_parser/package_resolved_parser.rb)

### Inferences
- For an Xcode project (no root Package.swift), the "root manifests minimum tools version" is whatever Xcode's libSwiftPM integration supplies. In practice this is why Xcode 13.3+ writes v2 and Xcode 15.3+ writes v3. The Xcode-side tools-version mapping is not in open source.
- Mapping by toolchain: the Swift 5.6 toolchain (Xcode 13.3) first wrote v2, and Swift 5.10 (Xcode 15.3) first wrote v3, but only for root manifests at tools version 5.10+. A package that declares `// swift-tools-version:5.9` still gets v2, even from a Swift 6.x toolchain.
- A robust reader should:
  - accept versions 1, 2 and 3;
  - treat every `state` key as optional, absent or `null`;
  - tolerate unknown extra pin keys (`originalLocation`);
  - fail or warn loudly on version ≥4 rather than silently returning no pins. SwiftPM itself hard-errors.
- `location` may be `""` for registry pins, so deriving identity from `location` when `identity` is present would be wrong. Always use `identity` in v2/v3.

### Gaps
- I found no official Apple release note naming the exact Xcode version that first wrote v2 or v3. The evidence is the SwiftPM code (tools-version gates) plus developer reports. The Swift Forums thread pages return 403 to WebFetch; their content was read through the Discourse JSON API.
- No v4 schema exists in SwiftPM `main` as of 2026-11-26. I cannot rule out an unreleased Xcode-private change.

## Q2. Where Package.resolved lives, and which file wins for a project inside a workspace

### Takeaway
For a SwiftPM package root it is `<root>/Package.resolved`. When Xcode drives SwiftPM, it passes the open container as the hidden `--multiroot-data-file`, and the file is `<container>/xcshareddata/swiftpm/Package.resolved`:
- for a standalone project, the container is `X.xcodeproj/project.xcworkspace`;
- for a workspace, it is `X.xcworkspace`.

So the file in use is the one belonging to whatever the user opens or builds (`-workspace` vs `-project`). A project's embedded file is not consulted when the project is built through a workspace.

### Cited Findings
- **SwiftPM package root.** `public static var resolvedFileName = "Package.resolved"` and `resolvedVersionsFile(forRootPackage:) -> rootPath.appending(self.resolvedFileName)`. — [Sources/Workspace/Workspace+Configuration.swift](https://github.com/swiftlang/swift-package-manager/blob/60ee711f97839792b7d3d695e32e09af24b23699/Sources/Workspace/Workspace+Configuration.swift)
- **Multiroot override.** When the multiroot data file is set, it overrides the package root:
  ```swift
  if let multiRootPackageDataFile = options.locations.multirootPackageDataFile {
      return multiRootPackageDataFile.appending(components: "xcshareddata", "swiftpm", Workspace.DefaultLocations.resolvedFileName)
  }
  ```
  The option is `@Option(name: .customLong("multiroot-data-file"), help: .hidden)`, documented as "The path to the file containing multiroot package data. This is currently Xcode's workspace file." Mirrors move with it, to `<multiroot>/xcshareddata/swiftpm/configuration/mirrors.json`, migrated from the legacy `.../swiftpm/config`. — [Sources/CoreCommands/SwiftCommandState.swift `getResolvedVersionsFile`](https://github.com/swiftlang/swift-package-manager/blob/60ee711f97839792b7d3d695e32e09af24b23699/Sources/CoreCommands/SwiftCommandState.swift); [Sources/CoreCommands/Options.swift](https://github.com/swiftlang/swift-package-manager/blob/60ee711f97839792b7d3d695e32e09af24b23699/Sources/CoreCommands/Options.swift)
- **Xcode paths.** "If you are working with an Xcode project, `Package.resolved` is located at: `MyApp.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved`"; "If you are working with an Xcode workspace, the file is located at: `MyApp.xcworkspace/xcshareddata/swiftpm/Package.resolved`". The article does not address precedence. — [Jesse Squires, 2024-05-29](https://www.jessesquires.com/blog/2024/05/29/swiftpm-package-resolved-xcode/); also [Apple Dev Forums 699342](https://developer.apple.com/forums/thread/699342)
- **Xcode 16 beta and packages opened in Xcode.** With Xcode 16 beta, opening a `Package.swift` in Xcode and adding dependencies wrote the file to `<package>/.swiftpm/configuration/Package.resolved`, leaving the root file in place, which gave two diverging files. Running `swift package resolve` put it back at the package root. The reporter concluded "this is, somehow, an Xcode issue" and filed FB14517860. — [Swift Forums "Has `Package.resolved` moved intentionally?" (2024-07-26/27)](https://forums.swift.org/t/has-package-resolved-moved-intentionally/73489)
- **Building a project directly vs through its workspace.** A project with local packages failed under `xcodebuild -project` but built under `-workspace`. — [Apple Dev Forums 668331](https://developer.apple.com/forums/thread/668331) (search summary)
- **Missing file with automatic resolution disabled.** The error names the expected path: "a resolved file is required when automatic dependency resolution is disabled and should be placed at \(self.location.resolvedVersionsFile.pathString)". — Workspace+Dependencies.swift
- **Dependabot cross-check.**
  - It fetches `<X>.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved` for every `.xcodeproj`, and `<Y>.xcworkspace/xcshareddata/swiftpm/Package.resolved` for every `.xcworkspace` not nested in an `.xcodeproj`.
  - It reads `contents.xcworkspacedata` but attributes requirements to a workspace's resolved file by **directory containment**: pbxproj scopes under the workspace's directory are merged. It does not pick one winner.
  - The GitHub changelog for 2026-03-31 says Dependabot discovers resolved files in "`.xcodeproj` and `.xcworkspace` bundle layouts".
  - — [dependabot-core file_fetcher.rb](https://github.com/dependabot/dependabot-core/blob/main/swift/lib/dependabot/swift/file_fetcher.rb), [xcode_spm_resolver.rb](https://github.com/dependabot/dependabot-core/blob/main/swift/lib/dependabot/swift/file_parser/xcode_spm_resolver.rb); [GitHub changelog 2026-03-31](https://github.blog/changelog/2026-03-31-dependabot-now-supports-xcode-projects-using-swiftpm-with-xcodeproj-manifests)

### Inferences
- **No global "winner".** The file in use depends on which container is opened or built. If a repo has `App.xcworkspace` referencing `App.xcodeproj`, the team normally opens the workspace. The workspace's file is then authoritative and regularly updated, and an embedded `project.xcworkspace/.../Package.resolved` may be stale or absent. The reverse also happens: a sibling workspace nobody uses, for example a leftover CocoaPods one.
- **This repo's `findResolvedFile`.** (`Sources/SPMUpdateCore/Discovery.swift`) prefers the embedded project file whenever it exists, and only falls back to a sibling `.xcworkspace`. That is the opposite of what Xcode does when the workspace is the opened container. Safer heuristics:
  - prefer a workspace whose `contents.xcworkspacedata` contains a `FileRef` to this `.xcodeproj` and which has a resolved file;
  - or, when both exist, pick the one whose pins cover more of the project's package references, or the more recently modified one;
  - report which file was used.
- **Packages opened in Xcode 16.** For SwiftPM packages, a `.swiftpm/configuration/Package.resolved` may exist alongside the root file. CLI `swift build`/`swift package` use the root file, so a CLI tool should too, but may want to warn when both exist.
- **Workspaces span projects.** A workspace's single Package.resolved covers the packages of **all** projects in it, so pins can't be attributed to one project without checking requirements.

### Gaps
- Xcode's own resolution logic is closed-source. I found no Apple documentation that states the precedence rule explicitly. The above is inferred from the `--multiroot-data-file` mechanism and practitioner reports.
- I did not confirm whether release Xcode 16+ still writes `.swiftpm/configuration/Package.resolved` for packages opened in Xcode.

## Q3. Pin state semantics: tags like "v1.2.3", null version, branch and revision pins

### Takeaway
`state.version` holds SwiftPM's **normalized semantic version**, never the raw tag. A tag `v1.2.3` is written as `"1.2.3"`, and `1.2` or `v1.2` is written as `"1.2.0"`. Prerelease and build metadata are kept.
- **Branch pins:** `{branch, revision}` with no version.
- **Revision pins:** `{revision}` only, so version is absent or null.
- **Registry pins:** `{version}` only, with no revision.
- `edited` and `fileSystem` (path) dependencies are never written.

### Cited Findings
- **Tag parsing.** `public init?(tag: String) { if tag.first == "v" { try? self.init(versionString: String(tag.dropFirst()), usesLenientParsing: true) } else { try? self.init(versionString: tag, usesLenientParsing: true) } }`. — [Sources/Basics/Version+Extensions.swift](https://github.com/swiftlang/swift-package-manager/blob/60ee711f97839792b7d3d695e32e09af24b23699/Sources/Basics/Version+Extensions.swift)
- **Two-component tags.** Swift 5.6 CHANGELOG, PR #3649: "Semantic version dependencies can now be resolved against Git tag names that contain only major and minor version identifiers. A tag with the form `X.Y` will be treated as `X.Y.0`." The same release says parsing and comparison "strictly follow the Semantic Versioning 2.0.0 specification" (#3486). — [CHANGELOG.md](https://github.com/swiftlang/swift-package-manager/blob/60ee711f97839792b7d3d695e32e09af24b23699/CHANGELOG.md)
- **Duplicate tags for one version.** When several tags map to the same version (e.g. `v1.0.0`, `1.0.0`, `1.0`), the most specific is preferred ("1.0.0 is preferred over 1.0"), and at equal specificity the one without the `v` prefix is preferred. Tags with a tools-version-specific suffix (`@swift-5.9.0`, `@swift-5.9`, `@swift-5`) take precedence over plain tags when any exist. — [Sources/Workspace/PackageContainer/SourceControlPackageContainer.swift `knownVersions` / `convertTagsToVersionMap`](https://github.com/swiftlang/swift-package-manager/blob/60ee711f97839792b7d3d695e32e09af24b23699/Sources/Workspace/PackageContainer/SourceControlPackageContainer.swift); [Sources/PackageModel/ToolsVersion.swift `versionSpecificKeys`](https://github.com/swiftlang/swift-package-manager/blob/60ee711f97839792b7d3d695e32e09af24b23699/Sources/PackageModel/ToolsVersion.swift)
- **Writer.** `case .version(let version, let revision): self.version = version.description; self.branch = nil; self.revision = revision`; `case .branch(let branch, let revision): version = nil, branch = branch, revision = revision`; `case .revision(let revision): version = nil, branch = nil, revision = revision`. — RPS `V2.State.init`
- **Reader precedence.** The reader checks `version` first; `if let version = state.version { .version(Version(versionString: version), revision: state.revision) } else if let branch, let revision { .branch } else if let revision { .revision } else { throw "invalid pin state" }`. A pin with a version **and** a branch is therefore read as a version pin. An unparseable `version` string is a hard error ("file is corrupted or malformed"). — RPS
- **Registry pins have no revision.** `case .registryDownload(let version, let scm): state: .version(version, revision: .none), originalScmUrl: scm`, and `case .edited, .fileSystem, .custom: // NOOP return nil`. These dependencies are never pinned. — [Workspace+ResolvedPackages.swift](https://github.com/swiftlang/swift-package-manager/blob/60ee711f97839792b7d3d695e32e09af24b23699/Sources/Workspace/Workspace+ResolvedPackages.swift)
- **v1 always needs a revision.** v1 `State.revision` is non-optional, and writing a version state without a revision throws `invalid pin state`. Registry pins therefore cannot be represented in v1. — RPS `V1.State`
- **Example pin state.** The v2 fixture's remote pin state is `{"revision": "90a95742...", "version": "1.0.2"}`. — ResolvedPackagesStoreTests

### Inferences
- **Comparing against remote tags.** A tool that compares `state.version` with tags must normalize tags the same way: strip a leading lowercase `v` only, accept `X.Y`, and use lenient parsing. Otherwise `v1.2.3` tags look "newer" than or different from pin `1.2.3`. A capital `V` prefix is **not** stripped by SwiftPM, so such tags are not versions.
- **Treat missing and null the same.** For a version pin, `branch` is absent in v2/v3 but `null` in v1. A tool should not distinguish missing from null.
- **Branch and revision pins.** These have no version. A "current version" for them can only come from the requirement, or by mapping the revision to a tag.

### Gaps
- I did not re-verify TSCUtility's lenient-parsing details, for example whether `1` alone becomes `1.0.0` or is rejected. The CHANGELOG only documents `X.Y`.

## Q4. Package identity: computation from URLs and paths, registry identities, mirrors

### Takeaway
SwiftPM has two distinct normalizations, and a tool must not conflate them.
1. **Identity** (`PackageIdentityParser`): the **last path component** of the location after dropping one trailing `/`, with a case-sensitive `.git` suffix stripped, then lowercased. It ignores host, scheme, owner, port and `www.`.
2. **Canonical location** (`CanonicalPackageLocation`): used to tell whether two references with the same identity point at the same place. It applies Unicode NFC, lowercases, drops scheme, userinfo, port, query and fragment, converts scp-style `:` to `/`, splits on `/` while dropping empty components, percent-decodes, strips `.git`, and expands `~` with the user. It does **not** strip `www.`.

Equality and hashing of `PackageIdentity` are case-insensitive. Registry identities are `scope.name`. Mirrors change the identity, because it is computed from the mirror URL, but Package.resolved stores the original URL in `location`.

### Cited Findings
- **Identity computation (exact code).**
  ```swift
  public init(_ string: String) { self.description = Self.computeDefaultName(fromLocation: string).lowercased() }
  // computeDefaultName: drop ONE trailing separator; take substring after last "/" (also "\" on Windows);
  if lastComponent.hasSuffix(".git") { lastComponent = lastComponent.dropLast(4) }
  ```
  — [PI `PackageIdentityParser`](https://github.com/swiftlang/swift-package-manager/blob/60ee711f97839792b7d3d695e32e09af24b23699/Sources/PackageModel/PackageIdentity.swift)
- **Identity test cases.** `"https://foo/bar/baz.git"→"baz"`, `"git@github.com/foo/bar/baz.git"→"baz"`, `"/path/to/foo/bar/baz/"→"baz"`, `"foo"→"foo"`. — [Tests/PackageModelTests/PackageIdentityParser.swift](https://github.com/swiftlang/swift-package-manager/blob/60ee711f97839792b7d3d695e32e09af24b23699/Tests/PackageModelTests/PackageIdentityParser.swift)
- **Equality.** `==` uses `self.description.caseInsensitiveCompare(other.description)`, and `hash(into:)` combines `description.lowercased()`. Decoding from JSON uses the stored string verbatim: `PackageIdentity(description)`, with no recomputation. — PI
- **Local and URL identities.** `PackageIdentity(path:)` uses the same parser on `path.pathString`, so a local package's identity is its directory name, lowercased. `DefaultIdentityResolver.resolveIdentity(for url:)` first applies `mappedLocation` (mirrors). If the result validates as an absolute path it uses the path identity, otherwise the URL identity. Registry kinds return the identity as given: `case .registry(let identity): return identity`. — [Sources/PackageModel/IdentityResolver.swift](https://github.com/swiftlang/swift-package-manager/blob/60ee711f97839792b7d3d695e32e09af24b23699/Sources/PackageModel/IdentityResolver.swift)
- **Registry identities.** `registry` splits the description on the first `.` into `Scope` and `Name`.
  - Scope: 1–39 ASCII alphanumerics or hyphens, with no leading, trailing or consecutive hyphens.
  - Name: 1–100 ASCII alphanumerics, `-` or `_`, with the same punctuation rules.
  - Both compare case-insensitively ("`mona` ≍ `MONA`", "`LinkedList` ≍ `LINKEDLIST`").
  - Consequence: an identity is "registry-shaped" whenever it is `x.y` with valid parts. `PackageIdentity.plain(location).isRegistry` is used to decide whether a mirror target is a registry ID.
  - — PI; [Sources/PackageGraph/DependencyMirrors.swift `parseLocation`](https://github.com/swiftlang/swift-package-manager/blob/60ee711f97839792b7d3d695e32e09af24b23699/Sources/PackageGraph/DependencyMirrors.swift)
- **Canonical location (exact steps).** `computeCanonicalLocation`:
  1. `string.precomposedStringWithCanonicalMapping.lowercased()`.
  2. Drop the scheme: `[letter][letters/digits/+/-/.]*://`.
  3. Drop userinfo when `@` precedes the first `/`. If a user is present, replace `/~/` with `/~<user>/`. A user of `git` with no scheme implies `ssh`.
  4. Remove the port, meaning `:digits` before the first `/`.
  5. Remove `#fragment`, then `?query`.
  6. If the scheme is nil or `ssh`, replace the first `:` before the first `/` with `/` (scp style).
  7. Split on `/`, omitting empty components, and percent-decode each one (keeping it as-is if the decoding is invalid).
  8. Remove the `.git` suffix from the last component.
  9. Prepend `/` for `file` scheme or absolute paths.

  — PI
- **Canonical location test cases.**
  - `https://user:sw0rdf1sh!@example.com:443/mona/LinkedList.git/?utm_source=...#x` canonicalizes to `example.com/mona/linkedlist`.
  - `git@example.com:mona/LinkedList.git`, `ssh://git@example.com:22/mona/LinkedList.git`, `ssh://git@example.com:/mona/LinkedList.git` and `git+https://example.com/mona/LinkedList.git` all give `example.com/mona/linkedlist`.
  - `ssh://mona@example.com/~/LinkedList.git` gives `example.com/~mona/linkedlist`.
  - `https://example.com/mona/LinkedList.swift.git` gives `example.com/mona/linkedlist.swift`.
  - `https://example.com/mona/%F0%9F%94%97List` gives `example.com/mona/🔗list`.
  - `file:///Users/mona/LinkedList` and `/Users/mona/LinkedList` give `/users/mona/linkedlist`.
  - The punycode/IDN test is skipped ("internationalized domain names aren't yet supported").
  - No test or code strips `www.`.

  — [Tests/PackageModelTests/CanonicalPackageLocationTests.swift](https://github.com/swiftlang/swift-package-manager/blob/60ee711f97839792b7d3d695e32e09af24b23699/Tests/PackageModelTests/CanonicalPackageLocationTests.swift)
- **Reference equality.** `PackageReference ==` compares **identity only**. `equalsIncludingLocation` additionally requires equal `canonicalLocation`, and for two remotes equal `canonicalURL`. Package.resolved lookups during save use `resolvedPackages[comparingLocation:]`, which is identity plus `equalsIncludingLocation`. — [Sources/PackageModel/PackageReference.swift](https://github.com/swiftlang/swift-package-manager/blob/60ee711f97839792b7d3d695e32e09af24b23699/Sources/PackageModel/PackageReference.swift); Workspace+ResolvedPackages.swift
- **Mirrors and Package.resolved.**
  - On write, `self.location = mirrors.original(for: location) ?? location`, with the comment "rdar://52529014, rdar://52529011: pin file should store the original location but remap when loading".
  - On load, `let location = mirrors.effective(for: pin.location)`.
  - The Workspace builds `DefaultIdentityResolver(locationMapper: mirrors.effective(for:), identityMapper: mirrors.effectiveIdentity(for:))`, and `DefaultDependencyMapper` computes identity from the **mapped** (mirror) location. A mirror whose target is a `scope.name` string turns the dependency into a registry dependency.
  - So with `mirrors.json` active, a pin's `identity` can be the mirror's last path component, or a registry ID, while `location` is the original URL.
  - — RPS; [Sources/Workspace/Workspace.swift](https://github.com/swiftlang/swift-package-manager/blob/60ee711f97839792b7d3d695e32e09af24b23699/Sources/Workspace/Workspace.swift); [Sources/PackageModel/DependencyMapper.swift](https://github.com/swiftlang/swift-package-manager/blob/60ee711f97839792b7d3d695e32e09af24b23699/Sources/PackageModel/DependencyMapper.swift)
- **Mirrors file location.** For packages it is `<root>/.swiftpm/configuration/mirrors.json`, moved in Swift 5.6 from `<project>/.swiftpm/config` with automatic copying and a warning. For Xcode it is `<container>/xcshareddata/swiftpm/configuration/mirrors.json`. — CHANGELOG.md (Swift 5.6); Workspace+Configuration.swift; SwiftCommandState.swift
- **SCM-to-registry transformation.** `originalLocation` / `originalScmUrl` records the SCM URL when SwiftPM transforms an SCM dependency into a registry one. The transformation is off by default (`--disable-scm-to-registry-transformation`, with a "full swizzle" mode available), and such pins have `kind: registry` and a `scope.name` identity. — [Documentation/PackageRegistry/PackageRegistryUsage.md](https://github.com/swiftlang/swift-package-manager/blob/60ee711f97839792b7d3d695e32e09af24b23699/Documentation/PackageRegistry/PackageRegistryUsage.md); [Sources/Workspace/Workspace+Registry.swift](https://github.com/swiftlang/swift-package-manager/blob/60ee711f97839792b7d3d695e32e09af24b23699/Sources/Workspace/Workspace+Registry.swift)
- **Dependabot contrast.** Dependabot's own name normalization differs from SwiftPM: `"#{uri.host}#{uri.path}".delete_prefix("www.").delete_suffix("/").delete_suffix(".git")`. It strips `www.` and keeps the host. — [dependabot-core url_helpers.rb](https://github.com/dependabot/dependabot-core/blob/main/swift/lib/dependabot/swift/url_helpers.rb)

### Inferences
- **Matching requirements to pins.** Match manifest/pbxproj requirements to v2/v3 pins by `identity`, computed exactly like `PackageIdentityParser`, compared case-insensitively. Optionally confirm with canonical location to catch forks that share a name.
- **Differences from this repo's `nameFromUrl`/`identityFromUrl`** (`Sources/SPMUpdateCore/Requirement.swift`):
  - (a) It drops **all** trailing slashes; SwiftPM drops only one. This only matters for pathological `repo//` URLs.
  - (b) It also splits on `:`, so `git@host:repo.git` gives `repo`. SwiftPM gives identity `git@host:repo`, because there is no `/`. With `git@github.com:owner/repo.git` both give `repo`.
  - (c) The case-sensitive `.git` check matches SwiftPM, so `Repo.GIT` gives `repo.git` in both.
- **Differences in this repo's `canonicalUrl`:**
  - (a) It replaces the first `:` for every scheme, so `https://host:443/x` becomes `host/443/x`. SwiftPM removes the port first and does the scp replacement only for no-scheme or ssh.
  - (b) It does not strip query, fragment or port, and does not percent-decode or NFC-normalize.
  - (c) It accepts only letters and `+` in the scheme; SwiftPM also allows digits, `-` and `.`.
  - (d) It does not strip `www.`, which matches SwiftPM.
  - (e) It strips all trailing slashes before `.git`, but not empty middle components like `host//owner/repo`, which SwiftPM collapses.
- **v1 files.** For v1, identity must be computed from `repositoryURL`; SwiftPM does the same. The `package` field is a display name that can differ from the URL's last component, for example a package named `Alamofire` at `.../alamofire-fork.git`. It should only be a last-resort fallback.
- **Mirrors.** With mirrors, recomputing identity from the pin's `location` (the original URL) can disagree with the stored `identity`, which comes from the mirror URL. Prefer the stored `identity`.

### Gaps
- I did not verify whether the registry identity from `.package(id:)` is lowercased when stored. Comparisons are case-insensitive either way, and Package.resolved may preserve the declared case (the fixture `apple.swift-argument-parser` is lowercase).

## Q5. Edge cases: case or `.git` differences, ssh vs https, identity collisions

### Takeaway
URLs that differ only by case, a `.git` suffix, a trailing slash, scheme, userinfo, port, query or fragment, or ssh-vs-https form all get the **same identity and the same canonical location**, so SwiftPM treats them as one package. Two **different** repos with the same last path component (e.g. `github.com/a/Utils` and `github.com/b/utils`) collide on identity `utils`. SwiftPM then errors, unless a root package overrides the dependency.

### Cited Findings
- **Same package despite URL differences.** Identity is only the lowercased last component, and canonical location lowercases and strips scheme, userinfo, port, `.git`, trailing slash, query and fragment, and normalizes scp to `/`. So `https://github.com/Owner/Repo.git`, `https://github.com/owner/repo`, `git@github.com:owner/repo.git` and `ssh://git@github.com:22/owner/repo` are the same identity (`repo`) and the same canonical location (`github.com/owner/repo`). — PI and CanonicalPackageLocationTests (cited above)
- **Collisions.** When two packages share an identity but have different canonical locations, the graph loader emits debug "Conflicting identity for \(dependency.identity): chains of dependencies for ...". It then raises `PackageGraphError.dependencyAlreadySatisfiedByIdentifier(package:identity:dependencyLocation:otherDependencyLocation:)`, unless the earlier package is `allowedToOverride` (a root package). — [Sources/PackageGraph/ModulesGraph+Loading.swift](https://github.com/swiftlang/swift-package-manager/blob/60ee711f97839792b7d3d695e32e09af24b23699/Sources/PackageGraph/ModulesGraph+Loading.swift)
- **Registry and SCM duplicates.** The same file also detects possible duplicates between a registry identity and an SCM identity: it compares `package1.identity.registry` with `package2.identity.registry` and emits diagnostics with `scmPackage:` and `package:/otherPackage:` labels. — ModulesGraph+Loading.swift
- **Duplicates in the file.** Package.resolved cannot hold two pins whose identities differ only by case; that is a load error ("duplicated entry for package"). — RPS
- **Avoiding rewrites.** SwiftPM deliberately avoids rewriting Package.resolved when only URL spelling differs ("subtle changes between versions of SwiftPM could treat URLs differently"). So the `location` in the file can be spelled differently from the manifest URL, for example with or without `.git`, or with different case. — Workspace+ResolvedPackages.swift

### Inferences
- **Don't require exact location matches.** A tool that requires the pin `location` to equal the manifest URL exactly will produce false "not resolved" results. Match on identity, and if checking location at all, use SwiftPM-equivalent canonicalization.
- **`www.` is a real mismatch in SwiftPM.** `https://www.github.com/o/r` and `https://github.com/o/r` have the same identity, but SwiftPM's canonical locations differ (`www.github.com/o/r` vs `github.com/o/r`). A tool that strips `www.`, as Dependabot does, would be more lenient than SwiftPM.
- **One identity, one pin.** In a single graph, two Xcode package references or Package.swift dependencies that collide on identity cannot both be pinned; there is at most one pin per identity. A tool should flag a collision rather than apply that one pin to both requirements.

### Gaps
- I did not reproduce Xcode's exact behaviour or error text for identity collisions between project-level package references in a `.pbxproj`. Xcode uses libSwiftPM, so it should behave the same, but this was not verified.
