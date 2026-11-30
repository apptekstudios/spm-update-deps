import Foundation
@testable import SPMUpdateCore
import XCTest

/// Behaviour that has to match SwiftPM / Xcode exactly (see reports/SwiftPM versioning semantics audit.md).
final class SwiftPMParityTests: XCTestCase {
    // PackageIdentityParser
    func testIdentityMatchesSwiftPM() {
        XCTAssertEqual(identityFromUrl("https://foo/bar/baz.git"), "baz")
        XCTAssertEqual(identityFromUrl("git@github.com/foo/bar/baz.git"), "baz")
        XCTAssertEqual(identityFromUrl("/path/to/foo/bar/baz/"), "baz")
        XCTAssertEqual(identityFromUrl("foo"), "foo")
        XCTAssertEqual(identityFromUrl("git@github.com:Alamofire/Alamofire.git"), "alamofire")
        XCTAssertEqual(identityFromUrl("git@host:repo.git"), "git@host:repo")
        XCTAssertEqual(identityFromUrl("https://example.com/Repo.GIT"), "repo.git")
    }

    // CanonicalPackageLocationTests
    func testCanonicalUrlMatchesSwiftPM() {
        let linkedList = "example.com/mona/linkedlist"
        for url in [
            "https://user:sw0rdf1sh!@example.com:443/mona/LinkedList.git/?utm_source=x#readme",
            "git@example.com:mona/LinkedList.git",
            "ssh://git@example.com:22/mona/LinkedList.git",
            "ssh://git@example.com:/mona/LinkedList.git",
            "git+https://example.com/mona/LinkedList.git",
            "https://example.com//mona/LinkedList",
        ] {
            XCTAssertEqual(canonicalUrl(url), linkedList, url)
        }
        XCTAssertEqual(canonicalUrl("ssh://mona@example.com/~/LinkedList.git"), "example.com/~mona/linkedlist")
        XCTAssertEqual(canonicalUrl("https://example.com/mona/LinkedList.swift.git"), "example.com/mona/linkedlist.swift")
        XCTAssertEqual(canonicalUrl("https://example.com/mona/%F0%9F%94%97List"), "example.com/mona/🔗list")
        XCTAssertEqual(canonicalUrl("file:///Users/mona/LinkedList"), "/users/mona/linkedlist")
        XCTAssertEqual(canonicalUrl("/Users/mona/LinkedList"), "/users/mona/linkedlist")
        XCTAssertNotEqual(canonicalUrl("https://www.example.com/mona/LinkedList"), linkedList)
    }

    // XcodeProj CommentedString.validString
    func testPbxQuotingMatchesXcode() {
        XCTAssertEqual(pbxValue("1.2.3"), "1.2.3")
        XCTAssertEqual(pbxValue("main"), "main")
        XCTAssertEqual(pbxValue("2.0.0-beta.1"), "\"2.0.0-beta.1\"")
        XCTAssertEqual(pbxValue("feature:x"), "\"feature:x\"")
        XCTAssertEqual(pbxValue("a//b"), "\"a//b\"")
        XCTAssertEqual(pbxValue("a___b"), "\"a___b\"")
        XCTAssertEqual(pbxValue("say \"hi\"\n"), "\"say \\\"hi\\\"\\n\"")
    }

    // `exact:` needs PackageDescription 5.6.
    func testExactSpelledForTheManifestToolsVersion() {
        XCTAssertEqual(manifestToolsVersion("// swift-tools-version:5.5\nimport PackageDescription").map { [$0.0, $0.1] }, [5, 5])
        XCTAssertEqual(manifestToolsVersion("// swift-tools-version: 6.0.1\n").map { [$0.0, $0.1] }, [6, 0])
        XCTAssertNil(manifestToolsVersion("import PackageDescription\n"))
        let from = Requirement.version(.upToNextMajor, "1.0.0"), exact = Requirement.version(.exact, "1.2.0")
        XCTAssertEqual(renderRequirementArg(exact, style: .label, previous: from, toolsVersion: (5, 5)), ".exact(\"1.2.0\")")
        XCTAssertEqual(renderRequirementArg(exact, style: .label, previous: from, toolsVersion: (5, 6)), "exact: \"1.2.0\"")
        XCTAssertEqual(renderRequirementArg(exact, style: .label, previous: from), "exact: \"1.2.0\"")

        let text = "// swift-tools-version:5.4\nlet p = Package(dependencies: [.package(url: \"https://e.com/a/Foo.git\", from: \"1.0.0\")])\n"
        let dep = parsePackageSwift(text)[0]
        guard case let .packageSwift(start, end, style) = dep.handle else { return XCTFail("no handle") }
        let out = editPackageSwift(text, [PackageSwiftEdit(start: start, end: end, style: style, prev: dep.req, next: exact)])
        XCTAssertTrue(out.contains(".package(url: \"https://e.com/a/Foo.git\", .exact(\"1.2.0\"))"), out)
    }

    func testNonLiteralUrlIsReportedNotDropped() {
        let deps = parsePackageSwift("let p = Package(dependencies: [.package(url: base + \"/Foo.git\", from: \"1.0.0\")])")
        XCTAssertEqual(deps.count, 1)
        XCTAssertNil(deps[0].url)
        let a = analyze(deps[0], pin: nil, tags: nil)
        XCTAssertEqual(a.status, .error)
        XCTAssertEqual(a.err, "url is not a string literal")
    }

    func testRequirementNoTagSatisfiesIsAnError() {
        let a = analyze(dep(.version(.upToNextMajor, "10.0.0")), pin: nil, tags: versions(["5.2.0", "5.0.0"]))
        XCTAssertEqual(a.status, .error)
        XCTAssertEqual(a.err, "no version matches ^10.0.0")
        XCTAssertEqual(analyze(dep(.version(.exact, "1.0.0")), pin: nil, tags: versions([])).err, "no version tags")
        // An explicit target can still fix it.
        let c = CheckedDep(m: 0, dep: dep(.version(.exact, "1.0.1")), a: analyze(dep(.version(.exact, "1.0.1")), pin: nil, tags: versions(["1.1.0", "1.0.0"])))
        let m = [Manifest(path: "/x/Package.swift", label: "Package.swift", type: .package, resolvedPath: nil, deps: [])]
        let plan = planDecisions([c], m, [Decision(selector: "Pkg", target: "1.1.0")], force: false)
        XCTAssertEqual(plan.errors, [])
        XCTAssertEqual(plan.changes.map { formatRequirement($0.to) }, ["=1.1.0"])
    }

    func testBulkUpdateDoesNotJustRaiseTheFloor() {
        let d = dep(.version(.upToNextMajor, "1.0.0"))
        let a = analyze(d, pin: Pin(version: "1.2.3"), tags: versions(["1.2.3", "1.0.0"]))
        let c = [CheckedDep(m: 0, dep: d, a: a)]
        XCTAssertTrue(planBulk(c, level: .patch, only: [], skip: []).changes.isEmpty)
        XCTAssertTrue(planBulk(c, level: .major, only: [], skip: []).changes.isEmpty)
        let m = [Manifest(path: "/x/Package.swift", label: "Package.swift", type: .package, resolvedPath: nil, deps: [])]
        let plan = planDecisions(c, m, [Decision(selector: "Pkg", target: "minor")], force: false)
        XCTAssertTrue(plan.changes.isEmpty)
        XCTAssertEqual(plan.skipped.map(\.reason), ["unchanged"])
    }

    // SourceControlPackageContainer / Git.convertTagsToVersionMap
    func testSwiftVersionSpecificTags() {
        let refs = ["a refs/tags/1.0.0", "b refs/tags/1.2.0@swift-5", "c refs/tags/1.3.0", "d refs/tags/v1.1@swift-5.10"]
        XCTAssertEqual(versionsFromRefs(refs, swiftVersion: SemVer(5, 10, 1)).map(\.description), ["1.2.0", "1.1.0"])
        XCTAssertEqual(versionsFromRefs(refs, swiftVersion: SemVer(5, 9, 0)).map(\.description), ["1.2.0"])
        XCTAssertEqual(versionsFromRefs(refs, swiftVersion: SemVer(6, 0, 3)).map(\.description), ["1.3.0", "1.0.0"])
        XCTAssertEqual(versionsFromRefs(refs).map(\.description), ["1.3.0", "1.0.0"])
        XCTAssertEqual(parseSwiftVersion("Apple Swift version 6.0.3 (swiftlang-6.0.3.1.10 clang-1600.0.30.1)"), SemVer(6, 0, 3))
        XCTAssertEqual(parseSwiftVersion("Swift version 6.1 (swift-6.1-RELEASE)\nTarget: x86_64-unknown-linux-gnu"), SemVer(6, 1, 0))
        XCTAssertEqual(parseSwiftVersion("5.10"), SemVer(5, 10, 0))
    }

    // Xcode keeps Package.resolved in the opened container; a workspace that references the project wins.
    func testWorkspaceThatReferencesTheProjectOwnsPackageResolved() throws {
        let root = makeTempDir("spm-resolved")
        let fm = FileManager.default
        func write(_ rel: String, _ text: String) throws {
            let p = Path.join(root, rel)
            try fm.createDirectory(atPath: Path.dirname(p), withIntermediateDirectories: true)
            try text.write(toFile: p, atomically: true, encoding: .utf8)
        }
        let pbx = Path.join(root, "App.xcodeproj/project.pbxproj")
        try write("App.xcodeproj/project.pbxproj", "// !$*UTF8*$!\n")
        try write("App.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved", "{}")
        try write("Other.xcworkspace/contents.xcworkspacedata", "<Workspace><FileRef location = \"group:Lib.xcodeproj\"></FileRef></Workspace>")
        try write("Other.xcworkspace/xcshareddata/swiftpm/Package.resolved", "{}")
        XCTAssertEqual(findResolvedFile(pbx, .xcodeproj), Path.join(root, "App.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved"))

        try write("App.xcworkspace/contents.xcworkspacedata", "<Workspace><FileRef location = \"group:App.xcodeproj\"></FileRef></Workspace>")
        try write("App.xcworkspace/xcshareddata/swiftpm/Package.resolved", "{}")
        XCTAssertEqual(findResolvedFile(pbx, .xcodeproj), Path.join(root, "App.xcworkspace/xcshareddata/swiftpm/Package.resolved"))
    }

    func testWorkspaceInParentFolderReferencingTheProject() throws {
        let root = makeTempDir("spm-resolved-parent")
        let fm = FileManager.default
        let pbx = Path.join(root, "App/App.xcodeproj/project.pbxproj")
        try fm.createDirectory(atPath: Path.dirname(pbx), withIntermediateDirectories: true)
        try "".write(toFile: pbx, atomically: true, encoding: .utf8)
        let ws = Path.join(root, "Main.xcworkspace")
        try fm.createDirectory(atPath: Path.join(ws, "xcshareddata/swiftpm"), withIntermediateDirectories: true)
        try "<FileRef location = \"group:App/App.xcodeproj\">".write(toFile: Path.join(ws, "contents.xcworkspacedata"), atomically: true, encoding: .utf8)
        try "{}".write(toFile: Path.join(ws, "xcshareddata/swiftpm/Package.resolved"), atomically: true, encoding: .utf8)
        XCTAssertEqual(findResolvedFile(pbx, .xcodeproj), Path.join(ws, "xcshareddata/swiftpm/Package.resolved"))
    }
}
