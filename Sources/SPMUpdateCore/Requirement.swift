/// Compact, unambiguous text form: `^1.2.3`, `~1.2.3`, `=1.2.3`, `>=1.0.0 <2.0.0`, `branch:main`, `rev:abc123`.
public func formatRequirement(_ req: Requirement) -> String {
    switch req {
    case let .version(.upToNextMajor, v): return "^\(v)"
    case let .version(.upToNextMinor, v): return "~\(v)"
    case let .version(.exact, v): return "=\(v)"
    case let .range(lower, upper, closed): return ">=\(lower) \(closed ? "<=" : "<")\(upper)"
    case let .branch(ref): return "branch:\(ref)"
    case let .revision(ref): return "rev:\(ref.prefix(12))"
    case let .unknown(raw): return collapseWhitespace(raw)
    }
}

func collapseWhitespace(_ s: String) -> String {
    var out = ""
    var inSpace = false
    for c in s {
        if c.isWhitespace {
            if !inSpace { out.append(" ") }
            inSpace = true
        } else {
            out.append(c)
            inSpace = false
        }
    }
    return out
}

/// The version a requirement starts from, if any.
public func requirementFloor(_ req: Requirement) -> SemVer? {
    switch req {
    case let .version(_, v): return parseVersion(v)
    case let .range(lower, _, _): return parseVersion(lower)
    default: return nil
    }
}

/// Package.swift version literals go through PackageDescription's `Version(string:)`, which (unlike tag
/// parsing and Xcode's pbxproj values) needs exactly three numeric parts and no `v` prefix: `from: "1.0"`
/// fails with "Invalid semantic version string". Returns the error to report, or nil when SwiftPM accepts it.
public func packageSwiftVersionProblem(_ req: Requirement) -> String? {
    let raws: [String]
    switch req {
    case let .version(_, v): raws = [v]
    case let .range(lower, upper, _): raws = [lower, upper]
    default: return nil
    }
    for raw in raws {
        let core = raw.prefix { $0 != "-" && $0 != "+" }
        let parts = core.split(separator: ".", omittingEmptySubsequences: false)
        if parts.count == 3, parts.allSatisfy({ !$0.isEmpty && $0.allSatisfy(\.isASCIIDigit) }) { continue }
        return "invalid version \"\(raw)\"" + (parseVersion(raw).map { " (Package.swift needs \($0))" } ?? "")
    }
    return nil
}

/// Whether SwiftPM would accept `v` for `req`.
public func satisfies(_ req: Requirement, _ v: SemVer) -> Bool {
    if case let .version(.exact, exact) = req { return parseVersion(exact) == v }
    guard let (lo, hi) = versionRange(req) else { return false }
    return rangeContains(lo, hi, v)
}

/// The half-open range SwiftPM turns a version requirement into: `from:` → `v..<(major+1).0.0`,
/// `upToNextMinor` → `v..<major.(minor+1).0`, and a closed range `a...b` → `a..<b.major.b.minor.(b.patch+1)`
/// (keeping `b`'s prerelease identifiers). There is no special case for 0.x.
func versionRange(_ req: Requirement) -> (SemVer, SemVer)? {
    switch req {
    case let .version(.upToNextMajor, min):
        guard let lo = parseVersion(min) else { return nil }
        return (lo, SemVer(lo.major + 1, 0, 0))
    case let .version(.upToNextMinor, min):
        guard let lo = parseVersion(min) else { return nil }
        return (lo, SemVer(lo.major, lo.minor + 1, 0))
    case let .range(lower, upper, closed):
        guard let lo = parseVersion(lower), let hi = parseVersion(upper) else { return nil }
        return (lo, closed ? SemVer(hi.major, hi.minor, hi.patch + 1, prerelease: hi.prerelease) : hi)
    default:
        return nil
    }
}

/// SwiftPM's `Range<Version>.contains(version:)` (swift-tools-support-core): a prerelease is only in range
/// when one of the bounds is itself a prerelease, and never when it is a prerelease of a release upper bound
/// (`2.0.0-beta` is not in `..<2.0.0`). An empty or inverted range admits nothing.
func rangeContains(_ lo: SemVer, _ hi: SemVer, _ v: SemVer) -> Bool {
    guard lo < hi else { return false }
    if v.isPrerelease {
        if !lo.isPrerelease && !hi.isPrerelease { return false }
        if !hi.isPrerelease && hi.release == v.release { return false }
    }
    return lo <= v && v < hi
}

/// Builds the requirement that moves `current` to `version`.
/// Keeps the existing kind unless `kind` is given; branch/revision pins become `^version`.
/// A range keeps its upper bound only while the new range still admits `version`; otherwise it
/// becomes `version..<nextMajor`, so the result never locks out its own target.
public func bumpRequirement(_ current: Requirement, _ version: SemVer, kind: VersionKind? = nil) -> Requirement {
    let v = version.description
    if let kind { return .version(kind, v) }
    switch current {
    case let .version(k, _):
        return .version(k, v)
    case let .range(_, upper, closed):
        let kept = Requirement.range(lower: v, upper: upper, closed: closed)
        if satisfies(kept, version) { return kept }
        return .range(lower: v, upper: "\(version.major + 1).0.0", closed: false)
    default:
        return .version(.upToNextMajor, v)
    }
}

/// Compares requirements by meaning, so `=1.2` and `=1.2.0` (or `26.09.25` and `26.9.25`) are equal.
public func sameRequirement(_ a: Requirement, _ b: Requirement) -> Bool {
    func norm(_ v: String) -> String { normalizeVersion(v) ?? v }
    func canon(_ r: Requirement) -> Requirement {
        switch r {
        case let .version(k, v): return .version(k, norm(v))
        case let .range(lo, hi, closed): return .range(lower: norm(lo), upper: norm(hi), closed: closed)
        default: return r
        }
    }
    return formatRequirement(canon(a)) == formatRequirement(canon(b))
}

// MARK: - Identity

/// Last path component of a URL or path, without a trailing `.git` or slash.
public func nameFromUrl(_ url: String) -> String {
    var s = Substring(url)
    while s.last == "/" { s = s.dropLast() }
    if s.hasSuffix(".git") { s = s.dropLast(4) }
    let last = s.split(omittingEmptySubsequences: false, whereSeparator: { $0 == "/" || $0 == ":" }).last ?? ""
    return last.isEmpty ? url : String(last)
}

/// SwiftPM's package identity (`PackageIdentityParser`): the last `/`-separated component after dropping
/// one trailing `/`, without a (case-sensitive) `.git` suffix, lowercased. Host, owner and scheme don't count.
public func identityFromUrl(_ url: String) -> String {
    var s = Substring(url)
    if s.last == "/" { s = s.dropLast() }
    if let slash = s.lastIndex(of: "/") { s = s[s.index(after: slash)...] }
    if s.hasSuffix(".git") { s = s.dropLast(4) }
    return s.lowercased()
}

/// SwiftPM's canonical package location (`CanonicalPackageLocation`), used to compare URLs: lowercased, without
/// scheme, user, port, query, fragment or `.git`, scp-style `host:path` as `host/path`, empty components dropped,
/// components percent-decoded. `https://github.com/Apple/swift-log.git` and `git@github.com:apple/swift-log` match.
public func canonicalUrl(_ url: String) -> String {
    var s = Substring(url.trimmingCharacters(in: .whitespaces).precomposedStringWithCanonicalMapping.lowercased())
    var scheme: Substring?
    if let r = s.range(of: "://"), let first = s.first, first.isASCIILetter,
       s[..<r.lowerBound].allSatisfy({ $0.isASCIILetter || $0.isASCIIDigit || $0 == "+" || $0 == "-" || $0 == "." }) {
        scheme = s[..<r.lowerBound]
        s = s[r.upperBound...]
    }
    func hostEnd(_ s: Substring) -> Substring.Index { s.firstIndex(of: "/") ?? s.endIndex }
    var out: String
    if let at = s[..<hostEnd(s)].firstIndex(of: "@") {
        let user = s[..<at]
        out = String(s[s.index(after: at)...]).replacingOccurrences(of: "/~/", with: "/~\(user)/")
        if scheme == nil, user == "git" { scheme = "ssh" }
    } else {
        out = String(s)
    }
    // Port: `:digits` before the first `/`.
    if let colon = out[..<hostEnd(Substring(out))].firstIndex(of: ":") {
        let rest = out[out.index(after: colon)...]
        let digits = rest.prefix { $0.isASCIIDigit }
        if !digits.isEmpty, rest.dropFirst(digits.count).first.map({ $0 == "/" }) ?? true {
            out.removeSubrange(colon..<digits.endIndex)
        }
    }
    if let hash = out.firstIndex(of: "#") { out = String(out[..<hash]) }
    if let q = out.firstIndex(of: "?") { out = String(out[..<q]) }
    if scheme == nil || scheme == "ssh", let colon = out[..<hostEnd(Substring(out))].firstIndex(of: ":") {
        out.replaceSubrange(colon...colon, with: "/")
    }
    var parts = out.split(separator: "/").map { $0.removingPercentEncoding ?? String($0) }
    if let last = parts.last, last.hasSuffix(".git") { parts[parts.count - 1] = String(last.dropLast(4)) }
    let joined = parts.joined(separator: "/")
    return scheme == "file" || url.hasPrefix("/") ? "/" + joined : joined
}
