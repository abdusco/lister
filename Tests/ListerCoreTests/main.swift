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

var failures = 0
var checks = 0

func check(_ condition: Bool, _ message: String) {
    checks += 1
    if !condition {
        failures += 1
        print("FAIL: \(message)")
    }
}

func checkEqual<T: Equatable>(_ actual: T, _ expected: T, _ message: String) {
    checks += 1
    if actual != expected {
        failures += 1
        print("FAIL: \(message)\n      expected: \(expected)\n      actual:   \(actual)")
    }
}

typealias Opus = OpusCommandLanguage

/// `--only <text>` (any number of times) runs just the sections whose name
/// contains the text, ignoring case. With no `--only`, every section runs.
/// Sections without a guard always run.
let sectionFilters: [String] = {
    let arguments = CommandLine.arguments
    return arguments.indices.dropLast().filter { arguments[$0] == "--only" }.map { arguments[$0 + 1].lowercased() }
}()

func want(_ section: String) -> Bool {
    sectionFilters.isEmpty || sectionFilters.contains { section.lowercased().contains($0) }
}

runLanguageChecks()
runListingChecks()
runFindingChecks()
runDisplayChecks()
runFileOperationChecks()
runSettingsChecks()
runRemoteChecks()
runMiscChecks()

// MARK: - Summary
print("\(checks - failures)/\(checks) checks passed")
if failures > 0 {
    print("\(failures) failure(s)")
    exit(1)
}
