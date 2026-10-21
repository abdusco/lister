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

// MARK: - Commands from the reference toolbars

// Buttons/Drives.dop
do {
    let function = Opus.parse("Go DRIVEBUTTONS=fixed")
    checkEqual(function.commands.count, 1, "Drives.dop: one command")
    let command = function.commands[0]
    checkEqual(command.name, "Go", "Drives.dop: command name")
    check(command.isNamed("go"), "command names compare case-insensitively")
    checkEqual(command.value(of: "DRIVEBUTTONS"), "fixed", "Drives.dop: switch value")
    check(command.has("DRIVEBUTTONS"), "Drives.dop: switch present")
    check(!command.has("NEWTAB"), "absent switch is not reported present")
    checkEqual(command.positional, [], "Drives.dop: no positional values")

    let other = Opus.parse("Go DRIVEBUTTONS=cdrom,network,removable,hideempty")
    checkEqual(other.commands[0].value(of: "DRIVEBUTTONS"),
               "cdrom,network,removable,hideempty",
               "Drives.dop: comma-separated switch value survives intact")
}

// Buttons/Applications.dop
do {
    let function = Opus.parse("""
    // A button with several instructions.
    Go /mydocuments
    cd C:\\WINDOWS\\system32
    @async:C:\\Windows\\System32\\notepad.exe %1
    Set LABEL
    """)

    checkEqual(function.commands.count, 3, "Applications.dop: three commands")
    checkEqual(function.modifiers.count, 1, "Applications.dop: one modifier")

    checkEqual(function.commands[0].positional, ["/mydocuments"],
               "a path beginning with / is positional")
    checkEqual(function.commands[0].name, "Go", "first command name")
    checkEqual(function.commands[1].positional, ["C:\\WINDOWS\\system32"],
               "cd takes a positional path")

    let modifier = function.modifiers[0]
    checkEqual(modifier.name, "async", "modifier names are lower-cased")
    checkEqual(modifier.argument, "C:\\Windows\\System32\\notepad.exe %1",
               "modifier argument keeps the rest of the line verbatim")
    check(modifier.isKnown, "@async is a documented modifier")

    check(function.commands[2].has("LABEL"), "Set LABEL: bare keyword argument")
    check(function.commands[2].arguments[0].isFlag, "bare keyword has no value")
    checkEqual(function.commands[2].value(of: "LABEL"), "", "bare keyword value is empty")
}

// MARK: - Argument syntax

do {
    let command = Opus.parse("Copy TO=\"My Folder\" HERE").commands[0]
    checkEqual(command.name, "Copy", "Copy command name")
    checkEqual(command.value(of: "TO"), "My Folder", "quoted switch value keeps its space")
    check(command.has("HERE"), "HERE is a flag argument")
    checkEqual(command.positional, [], "quoted and flag tokens are not positional")
    checkEqual(command.rawArguments, "TO=\"My Folder\" HERE", "raw arguments are preserved")
}

do {
    // Quoting is how a caller forces an upper-case token to be a path.
    let unquoted = Opus.parse("Go USERS").commands[0]
    check(unquoted.has("USERS"), "an upper-case token reads as an argument")

    let quoted = Opus.parse("Go \"USERS\"").commands[0]
    checkEqual(quoted.positional, ["USERS"], "a quoted upper-case token is positional")
    check(!quoted.has("USERS"), "a quoted token is never an argument keyword")
}

do {
    let command = Opus.parse("Go PATH=C:\\Windows UP").commands[0]
    checkEqual(command.value(of: "PATH"), "C:\\Windows",
               "backslashes are not escapes")
    check(command.has("UP"), "UP is a flag")
    checkEqual(command.positional, [], "no positional values")
}

do {
    // Keyword matching is case-insensitive on lookup, but a keyword must be
    // written in upper case to be recognised at all.
    let command = Opus.parse("Copy TO=\"x\" HERE").commands[0]
    checkEqual(command.value(of: "to"), "x", "lookup is case-insensitive")
    checkEqual(command.value(of: "TO"), "x", "upper-case lookup works too")

    let lower = Opus.parse("Copy to=\"x\"").commands[0]
    checkEqual(lower.positional, ["to=x"],
               "a lower-case key is a positional value, not an argument")
}

// MARK: - Tokenizer

do {
    checkEqual(Opus.tokenize("a b c"), ["a", "b", "c"], "plain whitespace split")
    checkEqual(Opus.tokenize("  a   b  "), ["a", "b"], "runs of whitespace collapse")
    checkEqual(Opus.tokenize("\"a b\""), ["a b"], "quotes group")
    checkEqual(Opus.tokenize("\"a b\"c"), ["a bc"], "quotes only group")
    checkEqual(Opus.tokenize(""), [], "empty text yields no tokens")
    checkEqual(Opus.tokenize("\"\""), [""], "a bare pair of quotes yields one empty token")
    checkEqual(Opus.tokenize("a\tb"), ["a", "b"], "tabs separate tokens")
    checkEqual(Opus.tokenize("\"unterminated"), ["unterminated"],
               "an unterminated quote still yields the token")
}

// MARK: - Function structure

do {
    let function = Opus.parse("""
    // comment

    @disablenosel:files
    @confirm:Really copy these files?
    Copy HERE
    """)

    checkEqual(function.lines.count, 5, "lines are preserved, including blanks")
    checkEqual(function.commands.count, 1, "only real commands are commands")
    checkEqual(function.modifiers.count, 2, "both modifiers are found")

    check(function.hasModifier("disablenosel"), "hasModifier finds a modifier")
    check(function.hasModifier("DISABLENOSEL"), "modifier lookup is case-insensitive")
    checkEqual(function.modifierArgument("confirm"), "Really copy these files?",
               "modifier argument is retrievable")
    checkEqual(function.modifierArgument("disablenosel"), "files",
               "modifier with an argument")
    check(function.modifierArgument("noprogress") == nil, "absent modifier has no argument")

    if case .comment(let text) = function.lines[0] {
        checkEqual(text, "// comment", "comments are kept")
    } else {
        check(false, "first line should be a comment")
    }
    if case .blank = function.lines[1] {
        check(true, "second line is blank")
    } else {
        check(false, "second line should be blank")
    }
}

do {
    // Modifiers with no argument, and an unknown one from a newer Opus.
    let function = Opus.parse("@noprogress\n@somethingnew:1\nGo UP")
    checkEqual(function.modifiers[0].argument, nil, "argument-less modifier has nil argument")
    check(function.modifiers[0].isKnown, "@noprogress is documented")
    check(!function.modifiers[1].isKnown, "an undocumented modifier is flagged unknown")
    checkEqual(function.modifiers[1].argument, "1", "unknown modifiers still parse")
}

do {
    // A command name with no arguments at all.
    let command = Opus.parse("Refresh").commands[0]
    checkEqual(command.name, "Refresh", "bare command name")
    checkEqual(command.arguments, [], "bare command has no arguments")
    checkEqual(command.rawArguments, "", "bare command has no raw arguments")
}

// MARK: - Modifier reference

do {
    // Tripwire: the table is copied from the reference language pack. If Opus
    // adds modifiers, this count changes and the table should be regenerated.
    checkEqual(Opus.modifierReference.count, 63, "modifier reference size")
    checkEqual(Opus.modifierReference["set"], 23830, "@set reference id")
    checkEqual(Opus.modifierReference["disablenosel"], 23843, "@disablenosel reference id")
    checkEqual(Opus.modifierReference["skipallerrors"], 30759, "@skipallerrors reference id")
}

// MARK: - Summary

print("\(checks - failures)/\(checks) checks passed")
if failures > 0 {
    print("\(failures) failure(s)")
    exit(1)
}
