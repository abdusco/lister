// Tests for ListerCore.
//
// The project builds with `swiftc` alone, so there is no XCTest here: this is a
// small harness that reports failures and exits non-zero. Run it with
// `scripts/run-tests.sh`.
//
// Cases marked "reference" are taken from the real Directory Opus 13.25
// installation — the sample toolbars in `Buttons/` and the modifier reference
// in the language pack — so they double as a check that the parser agrees with
// the program it is imitating.

import Foundation

let checkLock = NSLock()
var failures = 0
var checks = 0

func check(_ condition: Bool, _ message: String) {
    checkLock.lock()
    checks += 1
    if !condition {
        failures += 1
        print("FAIL: \(message)")
    }
    checkLock.unlock()
}

func checkEqual<T: Equatable>(_ actual: T, _ expected: T, _ message: String) {
    checkLock.lock()
    checks += 1
    if actual != expected {
        failures += 1
        print("FAIL: \(message)\n      expected: \(expected)\n      actual:   \(actual)")
    }
    checkLock.unlock()
}

typealias Opus = OpusCommandLanguage

/// `--only <text>` runs the sections whose name contains the text.
let sectionFilters: [String] = {
    let arguments = CommandLine.arguments
    return arguments.indices.dropLast().filter { arguments[$0] == "--only" }.map { arguments[$0 + 1].lowercased() }
}()

/// `--fast` skips slow subprocess/network integration sections (SFTP, WebDAV, Archives).
let fastMode = CommandLine.arguments.contains("--fast")

func want(_ section: String, slow: Bool = false) -> Bool {
    if fastMode && slow && sectionFilters.isEmpty { return false }
    return sectionFilters.isEmpty || sectionFilters.contains { section.lowercased().contains($0) }
}

let suites: [@Sendable () -> Void] = [
    { runLanguageChecks() },
    { runListingChecks() },
    { runFindingChecks() },
    { runDisplayChecks() },
    { runFileOperationChecks() },
    { runSettingsChecks() },
    { runRemoteChecks() },
    { runMiscChecks() },
]

let suiteGroup = DispatchGroup()
for suite in suites {
    DispatchQueue.global(qos: .userInitiated).async(group: suiteGroup, execute: suite)
}
suiteGroup.wait()

// MARK: - Summary
print("\(checks - failures)/\(checks) checks passed")
if failures > 0 {
    print("\(failures) failure(s)")
    exit(1)
}
