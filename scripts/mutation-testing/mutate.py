#!/usr/bin/env python3
"""Mutation testing for the CapybaraTraining package.

Plants a few hundred small deliberate bugs ("mutants") in the package sources and counts which
ones the test suite does not notice. Everything happens in a throw-away, detached git worktree
(the "sandbox"); the real checkout is never touched and nothing here is ever committed.

How it stays cheap: all mutants are compiled into ONE build ("mutant schemata"). Each planted
bug sits behind a runtime switch (`CAPY_MUTANT=<id>`), so the package is built once and then the
tests run once per mutant, stopping at the first failing test.

    python3 scripts/mutation-testing/mutate.py run --repo ~/Developer/Capybara-Workspace/Capybara-iOS --ref <sha> \
        --out ~/Developer/capybara-mutation-results
    python3 scripts/mutation-testing/mutate.py cleanup --repo ~/Developer/Capybara-Workspace/Capybara-iOS

See README.md next to this file.
"""

from __future__ import annotations

import argparse
import json
import os
import random
import re
import shutil
import signal
import subprocess
import sys
import time
from collections import defaultdict
from pathlib import Path

PACKAGE = Path("Packages/CapybaraTraining")
SOURCES = PACKAGE / "Sources/CapybaraTraining"
HELPER = SOURCES / "Support/MutationSwitch.swift"
DEFAULT_SANDBOX = "/tmp/capybara-mutation-sandbox"

# Every folder of the package is in scope but these: Models and Persistence are SwiftData
# declarations. Listing the ones left out means a new folder (as GarminEdge and Focus were) is
# mutated without anyone remembering to add it (code review A15).
EXCLUDED_DIRS = {"Models", "Persistence"}


def scope_dirs(root: Path) -> list[str]:
    return sorted(p.name for p in (root / SOURCES).iterdir() if p.is_dir() and p.name not in EXCLUDED_DIRS)

# Pure data tables: a changed number there is a changed table entry, not a logic bug.
EXCLUDED_FILES = re.compile(r"ExerciseCatalog\+.*Entries\.swift$|FitExerciseCategory\.swift$|MutationSwitch\.swift$")

# Share of each mutant kind in the sample.
KIND_SHARES = {
    "relational": 0.20,   # <  ->  <=, == -> != ...
    "arithmetic": 0.20,   # +  ->  -,  * -> / ...
    "literal": 0.16,      # 0.85 -> 0.935, 3 -> 4
    "condition": 0.14,    # guard skipped, if negated
    "logical": 0.08,      # && -> ||
    "minmax": 0.06,       # min -> max
    "compound": 0.06,     # += -> -=
    "delete": 0.10,       # statement removed
}

# --------------------------------------------------------------------------------------------
# Source scanning
# --------------------------------------------------------------------------------------------


def code_mask(text: str) -> str:
    """`text` with comments, string literals and regex literals blanked out (same length)."""
    n = len(text)
    keep = bytearray(b"\x01") * n

    def string_start(i: int) -> bool:
        j = i
        while j < n and text[j] == "#":
            j += 1
        return j < n and text[j] == '"'

    def skip_string(i: int) -> int:
        j = i
        hashes = 0
        while text[j] == "#":
            hashes += 1
            j += 1
        triple = text.startswith('"""', j)
        quote = '"""' if triple else '"'
        j += len(quote)
        closer = quote + "#" * hashes
        escape = "\\" + "#" * hashes
        while j < n:
            if text.startswith(closer, j):
                return j + len(closer)
            if text.startswith(escape, j):
                k = j + len(escape)
                if k < n and text[k] == "(":
                    j = skip_parens(k)
                else:
                    j = k + 1
                continue
            if not triple and text[j] == "\n":
                return j
            j += 1
        return n

    def skip_parens(i: int) -> int:
        depth = 0
        j = i
        while j < n:
            c = text[j]
            if c == "(":
                depth += 1
            elif c == ")":
                depth -= 1
                if depth == 0:
                    return j + 1
            elif c == '"' or (c == "#" and string_start(j)):
                j = skip_string(j)
                continue
            j += 1
        return n

    i = 0
    while i < n:
        c = text[i]
        if text.startswith("//", i):
            j = text.find("\n", i)
            j = n if j < 0 else j
        elif text.startswith("/*", i):
            depth = 1
            j = i + 2
            while j < n and depth:
                if text.startswith("/*", j):
                    depth += 1
                    j += 2
                elif text.startswith("*/", j):
                    depth -= 1
                    j += 2
                else:
                    j += 1
        elif c == '"' or (c == "#" and string_start(i)):
            j = skip_string(i)
        elif text.startswith("#/", i):
            j = text.find("/#", i + 2)
            eol = text.find("\n", i)
            j = (eol if eol >= 0 else n) if j < 0 or (0 <= eol < j) else j + 2
        else:
            i += 1
            continue
        for k in range(i, j):
            if text[k] != "\n":
                keep[k] = 0
        i = j
    return "".join(ch if keep[k] else " " for k, ch in enumerate(text))


def balanced(code: str) -> bool:
    return all(code.count(a) == code.count(b) for a, b in ("()", "[]", "{}"))


def split_top_level(code: str, offset: int) -> list[tuple[int, int]]:
    """Spans (absolute columns) of the comma-separated clauses of `code` at bracket depth 0."""
    spans, depth, start = [], 0, 0
    for i, c in enumerate(code):
        if c in "([{":
            depth += 1
        elif c in ")]}":
            depth -= 1
        elif c == "," and depth == 0:
            spans.append((start, i))
            start = i + 1
    spans.append((start, len(code)))
    out = []
    for a, b in spans:
        raw = code[a:b]
        lead = len(raw) - len(raw.lstrip())
        trail = len(raw) - len(raw.rstrip())
        out.append((offset + a + lead, offset + b - trail))
    return out


REL = re.compile(r"(?<=[\w\)\]\}!?]) (<=|>=|==|!=|<|>) (?=[\w\(\[\.\-!$])")
REL_SWAP = {"<": "<=", "<=": "<", ">": ">=", ">=": ">", "==": "!=", "!=": "=="}
ARITH = re.compile(r"(?<=[\w\)\]\}!?]) ([+\-*/]) (?=[\w\(\[\.\-$])")
ARITH_LEAD = re.compile(r"^\s+([+\-*/]) (?=[\w\(\[\.\-$])")
ARITH_SWAP = {"+": "-", "-": "+", "*": "/", "/": "*"}
ARITH_NAME = {"+": "+", "-": "-", "*": "*", "/": "%"}  # operator spelling inside the sandbox
LOGIC = re.compile(r"(?<=\S) (&&|\|\|) (?=\S)")
LOGIC_LEAD = re.compile(r"^\s+(&&|\|\|) (?=\S)")
LITERAL = re.compile(r"(?<![\w.$#])(\d[\d_]*)(\.\d[\d_]*)?([eE][+-]?\d+)?(?![\w.])")
MINMAX = re.compile(r"(?<![\w.])(min|max)\((?!\))")
COND = re.compile(r"^(\s*)(guard|if|\} else if) (.+?) (else \{.*|\{)\s*$")
COMPOUND = re.compile(r"^(\s*)([\w.$]+(?:\[[^\]]*\])?(?:\.[\w]+)*) (\+=|-=) (.+?)\s*$")
CALL_STMT = re.compile(r"^[a-zA-Z_][\w.$]*(?:\[[^\]]*\])?(?:\.\w+)*\(.*\)$")
ASSIGN_STMT = re.compile(r"^([\w.$]+(?:\[[^\]]*\])?(?:\.\w+)*) = (.+)$")
GENERIC_WHERE = re.compile(r"\bwhere\s+[A-Z_]\w*(\.\w+)*\s*(==|:)")
SKIP_LINE = re.compile(r"^\s*(@|#|import\b|case\b|default\b|precedencegroup\b|infix\b|typealias\b)")
STATEMENT_KEYWORDS = re.compile(
    r"^(return|throw|let|var|if|guard|for|while|switch|case|default|defer|do|try|await|break|"
    r"continue|func|init|super|self\.init|precondition|assert|fatalError|_)\b"
)
INIT_OPENER = re.compile(r"(^|\s)init[?!]?(<[^>]*>)?\(")
FUNC_OPENER = re.compile(r"(^|\s)(func|var|subscript|deinit)\b|\{\s*(\[[^\]]*\]\s*)?[\w, ()]*\bin$")
CONTROL_OPENER = re.compile(r"^(if|for|while|\} else|else|guard|do|defer|case|default)\b")
CONTINUES_BEFORE = re.compile(r"(?:[+\-*/%=<>&|^?:,(\[]|\breturn|\bin)$")
CONTINUES_AFTER = re.compile(r"^(?:[.?:+\-*/%<>&|^=]|\?\?|else\b)")


def find_sites(rel_path: str, text: str) -> list[dict]:
    """Every place in one file where a mutant could be planted."""
    masked = code_mask(text)
    lines = text.split("\n")
    mlines = masked.split("\n")
    sites: list[dict] = []

    # Bracket depth at each line start: > 0 means the line continues a call or a literal.
    depths, depth = [], 0
    for m in mlines:
        depths.append(depth)
        depth += m.count("(") + m.count("[") - m.count(")") - m.count("]")

    def neighbour(index: int, step: int) -> str:
        j = index + step
        while 0 <= j < len(mlines):
            if mlines[j].strip():
                return mlines[j].strip()
            j += step
        return ""

    def add(line_index: int, kind: str, start: int, end: int, repl: str, desc: str) -> None:
        sites.append({
            "file": rel_path, "line": line_index + 1, "kind": kind, "start": start, "end": end,
            "repl": repl, "desc": desc, "src": lines[line_index].strip(),
        })

    def in_initializer(index: int) -> bool:
        """Whether line `index` sits in the body of an `init`, judged by the nearest less indented opener."""
        own = len(mlines[index]) - len(mlines[index].lstrip())
        for j in range(index - 1, -1, -1):
            line = mlines[j]
            if not line.strip():
                continue
            indent = len(line) - len(line.lstrip())
            if indent < own:
                if INIT_OPENER.search(line):
                    return True
                if FUNC_OPENER.search(line) or indent == 0:
                    return False
                own = indent
        return False

    for i, m in enumerate(mlines):
        stripped = m.strip()
        if not stripped or SKIP_LINE.match(m) or "#available" in m or "#Predicate" in m:
            continue
        code_end = len(m.rstrip())
        indent = len(m) - len(m.lstrip())
        original = lines[i]

        if not GENERIC_WHERE.search(m):
            for match in REL.finditer(m):
                op = match.group(1)
                if op in ("==", "!=") and m[match.end():].startswith("nil"):
                    continue
                add(i, "relational", match.start(), match.end(), f" {op}~~ {{id}} ~~~ ", f"{op} -> {REL_SWAP[op]}")

        for regex in (ARITH, ARITH_LEAD):
            for match in regex.finditer(m):
                op = match.group(1)
                name = ARITH_NAME[op]
                start = match.start(1) - 1
                add(i, "arithmetic", start, match.end(), f" {name}~~ {{id}} ~~{name} ", f"{op} -> {ARITH_SWAP[op]}")

        for regex in (LOGIC, LOGIC_LEAD):
            for match in regex.finditer(m):
                op = match.group(1)
                other = "||" if op == "&&" else "&&"
                start = match.start(1) - 1
                add(i, "logical", start, match.end(), f" {op}~~ {{id}} ~~{op} ", f"{op} -> {other}")

        for match in LITERAL.finditer(m):
            token = match.group(0)
            is_float = bool(match.group(2) or match.group(3))
            helper = "__mf" if is_float else "__mi"
            change = "x1.1 (0 -> 1)" if is_float else "+1"
            add(i, "literal", match.start(), match.end(), f"{helper}({{id}}, {token})", f"{token} -> {change}")

        for match in MINMAX.finditer(m):
            name = match.group(1)
            helper = "__mMin" if name == "min" else "__mMax"
            other = "max" if name == "min" else "min"
            add(i, "minmax", match.start(), match.end(), f"{helper}({{id}}, ", f"{name} -> {other}")

        cond = COND.match(m)
        if cond and "{" not in cond.group(3) and "}" not in cond.group(3):
            keyword = cond.group(2)
            for start, end in split_top_level(cond.group(3), cond.start(3)):
                clause = m[start:end]
                if not clause or re.match(r"(let|var|case|try|await)\b|#", clause):
                    continue
                if re.search(r"\b(try|await)\b", clause) or not balanced(clause):
                    continue
                if original[start:end] != clause:
                    continue  # a string literal inside; leave it alone
                if keyword == "guard":
                    add(i, "condition", start, end, f"__mTrue({{id}}, {clause})", "guard skipped (always passes)")
                else:
                    add(i, "condition", start, end, f"__mNot({{id}}, {clause})", "if negated")

        # Whole-statement mutants: only where the line is one complete statement.
        whole = (
            depths[i] == 0 and balanced(stripped)
            and not CONTINUES_BEFORE.search(stripped)
            and not CONTINUES_AFTER.match(neighbour(i, 1))
        )
        prev = neighbour(i, -1)
        if whole and prev and CONTINUES_BEFORE.search(prev) and not prev.endswith(" in"):
            if not (prev.endswith(":") and CONTROL_OPENER.match(prev)):
                whole = False
        if whole and original[indent:code_end] == stripped:
            compound = COMPOUND.match(m)
            if compound and "?" not in compound.group(2):
                op = compound.group(3)
                other = "-=" if op == "+=" else "+="
                rhs = compound.group(4)
                add(i, "compound", compound.start(3) - 1, code_end, f" {op}~~ {{id}} ~~~ ({rhs})", f"{op} -> {other}")
            elif not STATEMENT_KEYWORDS.match(stripped):
                only_statement = prev.endswith("{") and neighbour(i, 1).startswith("}")
                if only_statement and not CONTROL_OPENER.match(prev):
                    continue  # most likely the implicit return value of a function or closure
                assign = ASSIGN_STMT.match(stripped)
                is_call = CALL_STMT.match(stripped)
                if assign and re.fullmatch(r"self\.(\w+)", assign.group(1)):
                    continue  # initializer boilerplate; removing it never compiles
                if assign and in_initializer(i):
                    continue  # leaves a stored property uninitialised, which never compiles
                if assign or is_call:
                    add(i, "delete", indent, code_end, f"if !__mDel({{id}}) {{ {stripped} }}", "statement removed")
    return sites


# A run narrowed to the paths where a bug can lose logged training (`--focus data-loss`): the
# backup and restore, the session and stopwatch, the importers that write into the store and
# the block a plan replaces. Paths relative to the package's sources.
FOCUS_SETS = {
    "data-loss": re.compile(
        r"^(Backup/|Session/(SessionLogStore|SessionCoordinator|WorkoutStopwatchSlot"
        r"|RideRecordingFlow|RidePickUp|CrashedSessionNormalizer|IdleSessionNormalizer|StaleWorkoutSession"
        r"|TrainingDayRemoval|SessionDraftStore|StopwatchClockJump)"
        r"|Interchange/Interchange\w*Importer|Interchange/InterchangeBlockReplacement)"
    ),
}


def in_scope_files(root: Path, focus: str | None = None) -> list[Path]:
    files = []
    pattern = FOCUS_SETS[focus] if focus else None
    for folder in scope_dirs(root):
        for path in sorted((root / SOURCES / folder).rglob("*.swift")):
            if EXCLUDED_FILES.search(path.name):
                continue
            if pattern and not pattern.search(str(path.relative_to(root / SOURCES))):
                continue
            files.append(path)
    return files


def choose_sites(candidates: list[dict], total: int, seed: int) -> list[dict]:
    """A random, reproducible sample: fixed share per kind, sites at least 4 lines apart."""
    rng = random.Random(seed)
    by_kind: dict[str, list[dict]] = defaultdict(list)
    for site in candidates:
        by_kind[site["kind"]].append(site)
    taken: dict[str, list[int]] = defaultdict(list)
    chosen: list[dict] = []

    def free(site: dict) -> bool:
        return all(abs(site["line"] - line) >= 4 for line in taken[site["file"]])

    leftovers: list[dict] = []
    for kind, share in KIND_SHARES.items():
        pool = by_kind.get(kind, [])
        rng.shuffle(pool)
        want = round(total * share)
        for site in pool:
            if want == 0:
                leftovers.append(site)
            elif free(site):
                taken[site["file"]].append(site["line"])
                chosen.append(site)
                want -= 1
    rng.shuffle(leftovers)
    for site in leftovers:
        if len(chosen) >= total:
            break
        if free(site):
            taken[site["file"]].append(site["line"])
            chosen.append(site)
    chosen.sort(key=lambda s: (s["file"], s["line"]))
    for index, site in enumerate(chosen, start=1):
        site["id"] = index
    return chosen


# --------------------------------------------------------------------------------------------
# Sandbox
# --------------------------------------------------------------------------------------------

HELPER_SOURCE = r'''// GENERATED by scripts/mutation-testing/mutate.py. Lives only in the mutation sandbox.
// NEVER COMMIT THIS FILE.
import Foundation

/// Runtime switch of the planted bugs: `CAPY_MUTANT=<id>` turns exactly one of them on.
nonisolated public enum MutationSwitch {
    public static let active: Int = Int(ProcessInfo.processInfo.environment["CAPY_MUTANT"] ?? "") ?? -1

    /// Touches the file named by `CAPY_MUTANT_HIT` the first time the active mutant's code runs,
    /// so a surviving mutant can be told apart from one no test ever reaches.
    private static let hit: Bool = {
        if let path = ProcessInfo.processInfo.environment["CAPY_MUTANT_HIT"] {
            FileManager.default.createFile(atPath: path, contents: nil)
        }
        return true
    }()

    public static func on(_ id: Int) -> Bool {
        guard id == active else { return false }
        return hit
    }
}

nonisolated public struct MutID: ExpressibleByIntegerLiteral, Sendable {
    public let raw: Int
    public init(integerLiteral value: Int) { raw = value }
}

nonisolated public struct MutL<T> {
    public let value: T
    public let id: Int
}

nonisolated public struct MutR<T> {
    public let value: T
    public let id: Int
}

nonisolated public struct MutB {
    public let value: Bool
    public let id: Int
}

precedencegroup MutationBindPrecedence {
    higherThan: ComparisonPrecedence
    lowerThan: NilCoalescingPrecedence
}

infix operator ~~~ : MutationBindPrecedence
infix operator <~~ : ComparisonPrecedence
infix operator <=~~ : ComparisonPrecedence
infix operator >~~ : ComparisonPrecedence
infix operator >=~~ : ComparisonPrecedence
infix operator ==~~ : ComparisonPrecedence
infix operator !=~~ : ComparisonPrecedence
infix operator +~~ : AdditionPrecedence
infix operator ~~+ : AdditionPrecedence
infix operator -~~ : AdditionPrecedence
infix operator ~~- : AdditionPrecedence
infix operator *~~ : MultiplicationPrecedence
infix operator ~~* : MultiplicationPrecedence
infix operator %~~ : MultiplicationPrecedence
infix operator ~~% : MultiplicationPrecedence
infix operator &&~~ : LogicalConjunctionPrecedence
infix operator ~~&& : LogicalConjunctionPrecedence
infix operator ||~~ : LogicalDisjunctionPrecedence
infix operator ~~|| : LogicalDisjunctionPrecedence
infix operator +=~~ : AssignmentPrecedence
infix operator -=~~ : AssignmentPrecedence

nonisolated public func ~~~ <T>(id: MutID, value: T) -> MutR<T> { MutR(value: value, id: id.raw) }

// Comparisons: the boundary moves (< becomes <=), equality flips.
nonisolated public func <~~ <T: Comparable>(lhs: T, rhs: MutR<T>) -> Bool {
    MutationSwitch.on(rhs.id) ? lhs <= rhs.value : lhs < rhs.value
}
nonisolated public func <=~~ <T: Comparable>(lhs: T, rhs: MutR<T>) -> Bool {
    MutationSwitch.on(rhs.id) ? lhs < rhs.value : lhs <= rhs.value
}
nonisolated public func >~~ <T: Comparable>(lhs: T, rhs: MutR<T>) -> Bool {
    MutationSwitch.on(rhs.id) ? lhs >= rhs.value : lhs > rhs.value
}
nonisolated public func >=~~ <T: Comparable>(lhs: T, rhs: MutR<T>) -> Bool {
    MutationSwitch.on(rhs.id) ? lhs > rhs.value : lhs >= rhs.value
}
nonisolated public func ==~~ <T: Equatable>(lhs: T, rhs: MutR<T>) -> Bool {
    MutationSwitch.on(rhs.id) ? lhs != rhs.value : lhs == rhs.value
}
nonisolated public func !=~~ <T: Equatable>(lhs: T, rhs: MutR<T>) -> Bool {
    MutationSwitch.on(rhs.id) ? lhs == rhs.value : lhs != rhs.value
}

// Arithmetic: `a + b` is written `a +~~ id ~~+ b` in the sandbox.
nonisolated public func +~~ <T>(lhs: T, id: MutID) -> MutL<T> { MutL(value: lhs, id: id.raw) }
nonisolated public func -~~ <T>(lhs: T, id: MutID) -> MutL<T> { MutL(value: lhs, id: id.raw) }
nonisolated public func *~~ <T>(lhs: T, id: MutID) -> MutL<T> { MutL(value: lhs, id: id.raw) }
nonisolated public func %~~ <T>(lhs: T, id: MutID) -> MutL<T> { MutL(value: lhs, id: id.raw) }

nonisolated public func ~~+ <T: AdditiveArithmetic>(lhs: MutL<T>, rhs: T) -> T {
    MutationSwitch.on(lhs.id) ? lhs.value - rhs : lhs.value + rhs
}
nonisolated public func ~~- <T: AdditiveArithmetic>(lhs: MutL<T>, rhs: T) -> T {
    MutationSwitch.on(lhs.id) ? lhs.value + rhs : lhs.value - rhs
}
nonisolated public func ~~* <T: FloatingPoint>(lhs: MutL<T>, rhs: T) -> T {
    MutationSwitch.on(lhs.id) ? lhs.value / rhs : lhs.value * rhs
}
nonisolated public func ~~* <T: BinaryInteger>(lhs: MutL<T>, rhs: T) -> T {
    MutationSwitch.on(lhs.id) ? lhs.value / rhs : lhs.value * rhs
}
nonisolated public func ~~% <T: FloatingPoint>(lhs: MutL<T>, rhs: T) -> T {
    MutationSwitch.on(lhs.id) ? lhs.value * rhs : lhs.value / rhs
}
nonisolated public func ~~% <T: BinaryInteger>(lhs: MutL<T>, rhs: T) -> T {
    MutationSwitch.on(lhs.id) ? lhs.value * rhs : lhs.value / rhs
}

// Logic: `a && b` is written `a &&~~ id ~~&& b`; the right side stays lazy.
nonisolated public func &&~~ (lhs: Bool, id: MutID) -> MutB { MutB(value: lhs, id: id.raw) }
nonisolated public func ||~~ (lhs: Bool, id: MutID) -> MutB { MutB(value: lhs, id: id.raw) }
nonisolated public func ~~&& (lhs: MutB, rhs: @autoclosure () throws -> Bool) rethrows -> Bool {
    if MutationSwitch.on(lhs.id) { return try lhs.value || rhs() }
    return try lhs.value && rhs()
}
nonisolated public func ~~|| (lhs: MutB, rhs: @autoclosure () throws -> Bool) rethrows -> Bool {
    if MutationSwitch.on(lhs.id) { return try lhs.value && rhs() }
    return try lhs.value || rhs()
}

nonisolated public func +=~~ <T: AdditiveArithmetic>(lhs: inout T, rhs: MutR<T>) {
    if MutationSwitch.on(rhs.id) { lhs -= rhs.value } else { lhs += rhs.value }
}
nonisolated public func -=~~ <T: AdditiveArithmetic>(lhs: inout T, rhs: MutR<T>) {
    if MutationSwitch.on(rhs.id) { lhs += rhs.value } else { lhs -= rhs.value }
}

// Collections and strings: the mutated `a + b` / `a += b` drops `b`.
nonisolated public func ~~+ <C: RangeReplaceableCollection, S: Sequence>(lhs: MutL<C>, rhs: S) -> C
where S.Element == C.Element {
    MutationSwitch.on(lhs.id) ? lhs.value : lhs.value + rhs
}
nonisolated public func +=~~ <C: RangeReplaceableCollection, S: Sequence>(lhs: inout C, rhs: MutR<S>)
where S.Element == C.Element {
    if !MutationSwitch.on(rhs.id) { lhs.append(contentsOf: rhs.value) }
}

// Dates: the offset changes sign.
nonisolated public func ~~+ (lhs: MutL<Date>, rhs: TimeInterval) -> Date {
    MutationSwitch.on(lhs.id) ? lhs.value - rhs : lhs.value + rhs
}
nonisolated public func ~~- (lhs: MutL<Date>, rhs: TimeInterval) -> Date {
    MutationSwitch.on(lhs.id) ? lhs.value + rhs : lhs.value - rhs
}
nonisolated public func ~~- (lhs: MutL<Date>, rhs: Date) -> TimeInterval {
    MutationSwitch.on(lhs.id) ? rhs.timeIntervalSince(lhs.value) : lhs.value.timeIntervalSince(rhs)
}
nonisolated public func +=~~ (lhs: inout Date, rhs: MutR<TimeInterval>) {
    if MutationSwitch.on(rhs.id) { lhs -= rhs.value } else { lhs += rhs.value }
}
nonisolated public func -=~~ (lhs: inout Date, rhs: MutR<TimeInterval>) {
    if MutationSwitch.on(rhs.id) { lhs += rhs.value } else { lhs -= rhs.value }
}

// Pairs compare lexicographically, like the standard library's tuple operators.
nonisolated public func <~~ <A: Comparable, B: Comparable>(lhs: (A, B), rhs: MutR<(A, B)>) -> Bool {
    MutationSwitch.on(rhs.id) ? lhs <= rhs.value : lhs < rhs.value
}
nonisolated public func <=~~ <A: Comparable, B: Comparable>(lhs: (A, B), rhs: MutR<(A, B)>) -> Bool {
    MutationSwitch.on(rhs.id) ? lhs < rhs.value : lhs <= rhs.value
}
nonisolated public func >~~ <A: Comparable, B: Comparable>(lhs: (A, B), rhs: MutR<(A, B)>) -> Bool {
    MutationSwitch.on(rhs.id) ? lhs >= rhs.value : lhs > rhs.value
}
nonisolated public func >=~~ <A: Comparable, B: Comparable>(lhs: (A, B), rhs: MutR<(A, B)>) -> Bool {
    MutationSwitch.on(rhs.id) ? lhs > rhs.value : lhs >= rhs.value
}
nonisolated public func ==~~ <A: Equatable, B: Equatable>(lhs: (A, B), rhs: MutR<(A, B)>) -> Bool {
    MutationSwitch.on(rhs.id) ? lhs != rhs.value : lhs == rhs.value
}
nonisolated public func !=~~ <A: Equatable, B: Equatable>(lhs: (A, B), rhs: MutR<(A, B)>) -> Bool {
    MutationSwitch.on(rhs.id) ? lhs == rhs.value : lhs != rhs.value
}

nonisolated public func __mi<T: Numeric>(_ id: Int, _ value: T) -> T {
    MutationSwitch.on(id) ? value + 1 : value
}
nonisolated public func __mf<T: BinaryFloatingPoint>(_ id: Int, _ value: T) -> T {
    guard MutationSwitch.on(id) else { return value }
    return value == 0 ? 1 : value + value / 10
}
nonisolated public func __mMin<T: Comparable>(_ id: Int, _ first: T, _ second: T, _ rest: T...) -> T {
    let flipped = MutationSwitch.on(id)
    return ([second] + rest).reduce(first) { flipped ? Swift.max($0, $1) : Swift.min($0, $1) }
}
nonisolated public func __mMax<T: Comparable>(_ id: Int, _ first: T, _ second: T, _ rest: T...) -> T {
    let flipped = MutationSwitch.on(id)
    return ([second] + rest).reduce(first) { flipped ? Swift.min($0, $1) : Swift.max($0, $1) }
}
nonisolated public func __mTrue(_ id: Int, _ value: Bool) -> Bool { MutationSwitch.on(id) ? true : value }
nonisolated public func __mNot(_ id: Int, _ value: Bool) -> Bool { MutationSwitch.on(id) ? !value : value }
nonisolated public func __mDel(_ id: Int) -> Bool { MutationSwitch.on(id) }
'''


def run(cmd: list[str], cwd: Path | None = None, check: bool = True) -> subprocess.CompletedProcess:
    result = subprocess.run(cmd, cwd=cwd, text=True, errors="replace", stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
    if check and result.returncode != 0:
        sys.exit(f"command failed: {' '.join(cmd)}\n{result.stdout[-4000:]}")
    return result


def prepare_sandbox(repo: Path, sandbox: Path, ref: str) -> None:
    if "mutation-sandbox" not in sandbox.name:
        sys.exit("refusing: the sandbox folder name must contain 'mutation-sandbox'")
    if sandbox.resolve() == repo.resolve():
        sys.exit("refusing: the sandbox must not be the real checkout")
    if sandbox.exists():
        if not (sandbox / ".git").is_file():
            sys.exit(f"refusing: {sandbox} exists but is not a linked git worktree")
        wanted = run(["git", "rev-parse", f"{ref}^{{commit}}"], cwd=sandbox).stdout.strip()
        if run(["git", "rev-parse", "HEAD"], cwd=sandbox).stdout.strip() == wanted:
            # Same commit: keep the planted files, so the build after a restart stays incremental.
            # `instrument` rewrites every in-scope file that differs from what this run plants.
            return
        run(["git", "checkout", "--force", "--detach", ref], cwd=sandbox)
        helper = sandbox / HELPER
        if helper.exists():
            helper.unlink()
    else:
        run(["git", "worktree", "add", "--detach", str(sandbox), ref], cwd=repo)
    run(["git", "checkout", "--", str(SOURCES)], cwd=sandbox)


def instrument(sandbox: Path, originals: dict[str, str], sites: list[dict]) -> None:
    """Write every in-scope file with the given sites planted (and all others pristine)."""
    by_file: dict[str, list[dict]] = defaultdict(list)
    for site in sites:
        by_file[site["file"]].append(site)
    for rel_path, text in originals.items():
        lines = text.split("\n")
        for site in sorted(by_file.get(rel_path, []), key=lambda s: -s["start"]):
            line = lines[site["line"] - 1]
            repl = site["repl"].replace("{id}", str(site["id"]))
            lines[site["line"] - 1] = line[:site["start"]] + repl + line[site["end"]:]
        write_if_changed(sandbox / rel_path, "\n".join(lines))
    write_if_changed(sandbox / HELPER, HELPER_SOURCE)


def write_if_changed(path: Path, text: str) -> None:
    """Leave unchanged files alone, so the next build only recompiles what changed."""
    if path.exists() and path.read_text(encoding="utf-8") == text:
        return
    path.write_text(text, encoding="utf-8")


ERROR_LINE = re.compile(r"^(/.*?\.swift):(\d+):\d+: error: (.*)$", re.M)
# Mirrors the swiftSettings of Package.swift, for the whole-module check before each build.
SIL_CHECK_FLAGS = [
    "-wmo", "-parse-as-library", "-module-name", "CapybaraTraining", "-swift-version", "5",
    "-default-isolation", "MainActor", "-D", "SWIFT_PACKAGE", "-D", "DEBUG", "-Onone",
    "-target", "arm64-apple-macos26.4", "-continue-building-after-errors",
    *[arg for feature in ("NonisolatedNonsendingByDefault", "InferIsolatedConformances", "InferSendableFromCaptures",
                          "DisableOutwardActorInference", "GlobalActorIsolatedTypesUsability")
      for arg in ("-enable-upcoming-feature", feature)],
]
ANSI = re.compile(r"\x1b\[[0-9;]*m")


def build_until_green(
    sandbox: Path, originals: dict[str, str], sites: list[dict], log_dir: Path, pause: float = 0,
) -> list[dict]:
    """Build; drop the mutants the compiler rejects; repeat. Returns the sites that compile."""
    package = sandbox / PACKAGE
    root = str(sandbox.resolve()) + "/"
    # Mutants an earlier attempt of the same sample already dropped: no need to find them again.
    dropped_path = log_dir / "dropped.json"
    key = json.dumps(sorted((s["file"], s["line"], s["start"], s["repl"]) for s in sites))
    known: dict = {}
    if dropped_path.exists():
        known = json.loads(dropped_path.read_text(encoding="utf-8"))
    dropped_ids = set(known.get("ids", [])) if known.get("key") == key else set()
    if dropped_ids:
        print(f"  skipping {len(dropped_ids)} mutants an earlier build already dropped", flush=True)
        sites = [s for s in sites if s["id"] not in dropped_ids]
    for attempt in range(1, 201):
        if attempt > 1 and pause:
            time.sleep(pause)  # give the other work on the machine room between rounds
        instrument(sandbox, originals, sites)
        started = time.time()
        if attempt == 1:
            # The package's second module, which two files of the main one import; the
            # whole-module pass below finds it through -I (code review A15).
            run(["nice", "-n", "10", "swift", "build", "--target", "CapybaraDesignTokens"], cwd=package)
        # One cheap whole-module pass first: it reports the type errors and the definite-initialisation
        # errors of every file at once, where `swift build` stops at the first failing batch.
        result = run(["nice", "-n", "10", "xcrun", "swiftc", "-emit-sil", "-o", "/dev/null", *SIL_CHECK_FLAGS,
                      "-I", str(package / ".build/debug/Modules"), "-I", str(package / ".build/debug"),
                      *sorted(str(p) for p in (package / "Sources/CapybaraTraining").rglob("*.swift"))],
                     cwd=package, check=False)
        if result.returncode == 0 or not ERROR_LINE.search(ANSI.sub("", result.stdout)):
            result = run(
                ["nice", "-n", "10", "swift", "build", "--build-tests", "-Xswiftc", "-continue-building-after-errors"],
                cwd=package, check=False,
            )
        else:
            print(f"check {attempt}: whole-module pass found errors, {time.time() - started:.0f}s", flush=True)
        output = ANSI.sub("", result.stdout)
        (log_dir / f"build-{attempt:02d}.log").write_text(output, encoding="utf-8")
        print(f"build {attempt}: {len(sites)} mutants, exit {result.returncode}, {time.time() - started:.0f}s", flush=True)
        if result.returncode == 0:
            return sites
        errors: dict[str, set[int]] = defaultdict(set)
        for match in ERROR_LINE.finditer(output):
            path = os.path.realpath(match.group(1))
            rel = path[len(os.path.realpath(root)) + 1:] if path.startswith(os.path.realpath(root)) else path
            errors[rel].add(int(match.group(2)))
        if not errors:
            sys.exit(f"build failed without a readable error, see {log_dir}/build-{attempt:02d}.log")
        drop: set[int] = set()
        for rel, error_lines in errors.items():
            file_sites = [s for s in sites if s["file"] == rel]
            if not file_sites:
                if rel == str(HELPER):
                    sys.exit(f"the generated helper does not compile, see {log_dir}/build-{attempt:02d}.log")
                sys.exit(f"compile error outside the mutated files ({rel}), see {log_dir}/build-{attempt:02d}.log")
            for line in error_lines:
                exact = [s for s in file_sites if s["line"] == line]
                if not exact:
                    near = [s for s in file_sites if -3 <= line - s["line"] <= 15]
                    exact = sorted(near, key=lambda s: abs(line - s["line"]))[:1]
                if not exact:
                    exact = file_sites
                drop.update(s["id"] for s in exact)
        print(f"  dropping {len(drop)} mutants that do not compile", flush=True)
        dropped_ids |= drop
        dropped_path.write_text(json.dumps({"key": key, "ids": sorted(dropped_ids)}), encoding="utf-8")
        sites = [s for s in sites if s["id"] not in drop]
    sys.exit("build did not turn green after 200 attempts")


FAILURE_MARK = re.compile(r"✘|recorded an issue|: error: |Fatal error|failed after")


def wait_for_quiet_machine(max_load: float, patience: float = 900) -> None:
    """Other work on this Mac goes first: wait while the 1-minute load average is high."""
    started = time.time()
    while os.getloadavg()[0] > max_load and time.time() - started < patience:
        time.sleep(15)


def run_tests(package: Path, env_extra: dict[str, str], timeout: float, stop_at_first_failure: bool) -> dict:
    """One `swift test --skip-build`. Returns exit status, duration and the first failure line."""
    env = dict(os.environ, **env_extra)
    started = time.time()
    process = subprocess.Popen(
        ["nice", "-n", "10", "swift", "test", "--skip-build"], cwd=package, env=env, text=True, errors="replace",
        stdout=subprocess.PIPE, stderr=subprocess.STDOUT, start_new_session=True,
    )
    first_failure, tail = None, []

    def kill() -> None:
        try:
            os.killpg(process.pid, signal.SIGKILL)
        except ProcessLookupError:
            pass
        except PermissionError:
            # macOS refuses killpg once the group leader has exited and only zombies are left
            # (or a member changed credentials): kill what is still ours one by one.
            subprocess.run(["pkill", "-KILL", "-g", str(process.pid)], check=False)
            try:
                process.kill()
            except ProcessLookupError:
                pass

    def on_alarm(_signum, _frame):
        raise TimeoutError

    signal.signal(signal.SIGALRM, on_alarm)
    signal.alarm(int(timeout))
    timed_out = False
    try:
        assert process.stdout is not None
        for line in process.stdout:
            tail.append(line)
            del tail[:-40]
            if first_failure is None and FAILURE_MARK.search(line):
                first_failure = line.strip()[:300]
                if stop_at_first_failure:
                    kill()
                    break
        process.wait()
    except TimeoutError:
        timed_out = True
        kill()
        process.wait()
    finally:
        signal.alarm(0)
    return {
        "exit": process.returncode, "seconds": round(time.time() - started, 1), "timed_out": timed_out,
        "first_failure": first_failure, "tail": "".join(tail),
    }


# --------------------------------------------------------------------------------------------
# Commands
# --------------------------------------------------------------------------------------------


def command_scan(args: argparse.Namespace) -> None:
    root = Path(args.repo).expanduser()
    candidates = []
    for path in in_scope_files(root, args.focus):
        rel = str(path.relative_to(root))
        candidates.extend(find_sites(rel, path.read_text(encoding="utf-8")))
    counts: dict[str, int] = defaultdict(int)
    for site in candidates:
        counts[site["kind"]] += 1
    print(f"{len(candidates)} possible mutants in {len(in_scope_files(root, args.focus))} files: {dict(counts)}")
    chosen = choose_sites(candidates, args.sites, args.seed)
    print(f"sample of {len(chosen)}")
    if args.write:
        originals = {str(p.relative_to(root)): p.read_text(encoding="utf-8") for p in in_scope_files(root, args.focus)}
        target = Path(args.write)
        for rel, text in originals.items():
            (target / rel).parent.mkdir(parents=True, exist_ok=True)
        instrument(target, originals, chosen)
        print(f"wrote instrumented copy to {target}")
    else:
        for site in chosen[: args.show]:
            print(f"{site['file']}:{site['line']} [{site['kind']}] {site['desc']}\n    {site['src']}")


def command_run(args: argparse.Namespace) -> None:
    repo = Path(args.repo).expanduser().resolve()
    sandbox = Path(args.sandbox).expanduser()
    out = Path(args.out).expanduser()
    out.mkdir(parents=True, exist_ok=True)
    log_dir = out / "logs"
    log_dir.mkdir(exist_ok=True)
    results_path = out / "results.json"

    prepare_sandbox(repo, sandbox, args.ref)
    sandbox = sandbox.resolve()
    commit = run(["git", "rev-parse", "HEAD"], cwd=sandbox).stdout.strip()
    # The pristine sources come from git: the files on disk may still hold an earlier run's mutants.
    originals = {
        str(p.relative_to(sandbox)): run(["git", "show", f"HEAD:{p.relative_to(sandbox)}"], cwd=sandbox).stdout
        for p in in_scope_files(sandbox, args.focus)
    }

    if args.reuse:
        previous = json.loads(Path(args.reuse).expanduser().read_text(encoding="utf-8"))
        wanted = set(args.only.split(",")) if args.only else None
        sites = []
        for site in previous["mutants"]:
            if wanted and site.get("status") not in wanted:
                continue
            text = originals.get(site["file"], "").split("\n")
            if site["line"] > len(text) or text[site["line"] - 1].strip() != site["src"]:
                print(f"skipping mutant {site['id']}: {site['file']}:{site['line']} changed since the first run")
                continue
            sites.append({k: site[k] for k in ("id", "file", "line", "kind", "start", "end", "repl", "desc", "src")})
    else:
        candidates = []
        for rel, text in originals.items():
            candidates.extend(find_sites(rel, text))
        sites = choose_sites(candidates, args.sites, args.seed)
    print(f"sandbox {sandbox} at {commit[:7]}, {len(sites)} mutants planted", flush=True)

    planted = len(sites)
    sites = build_until_green(sandbox, originals, sites, log_dir, pause=args.pause_seconds)
    package = sandbox / PACKAGE

    baseline = run_tests(package, {}, timeout=3600, stop_at_first_failure=False)
    (log_dir / "baseline.log").write_text(baseline["tail"], encoding="utf-8")
    print(f"baseline: exit {baseline['exit']} in {baseline['seconds']}s", flush=True)
    if baseline["exit"] != 0:
        sys.exit(f"the tests fail with every mutant switched off, see {log_dir}/baseline.log")
    timeout = baseline["seconds"] * 4 + 60
    # If a clean run already prints something that looks like a failure, only the exit code counts.
    trust_output = baseline["first_failure"] is None
    if not trust_output:
        print(f"clean run prints a failure-like line, judging by exit code only: {baseline['first_failure']}", flush=True)

    order = list(sites)
    random.Random(args.seed).shuffle(order)
    state = {
        "commit": commit, "seed": args.seed, "planted": planted, "compiled": len(sites),
        "baseline_seconds": baseline["seconds"], "mutants": [],
    }
    # A stopped run of the same sample continues where it left off.
    if results_path.exists() and not args.reuse:
        earlier = json.loads(results_path.read_text(encoding="utf-8"))
        if (earlier.get("commit"), earlier.get("seed"), earlier.get("planted")) == (commit, args.seed, planted):
            compiled = {s["id"]: s for s in sites}
            state["mutants"] = [
                m for m in earlier["mutants"]
                if m["id"] in compiled and (m["file"], m["line"], m["repl"]) == (
                    compiled[m["id"]]["file"], compiled[m["id"]]["line"], compiled[m["id"]]["repl"])
            ]
            print(f"continuing: {len(state['mutants'])} mutants already judged", flush=True)
    judged = {m["id"] for m in state["mutants"]}
    spent = 0.0
    max_load = args.max_load or (os.cpu_count() or 8) * 0.5

    def save() -> None:
        results_path.write_text(json.dumps(state, indent=1, ensure_ascii=False), encoding="utf-8")
        write_summary(state, out / "summary.md")

    for index, site in enumerate(order, start=1):
        if site["id"] in judged:
            continue
        if spent > args.budget_minutes * 60:
            print("time budget used up, stopping", flush=True)
            break
        wait_for_quiet_machine(max_load)
        marker = out / "hit.marker"
        outcome, covered = None, False
        for _ in range(2):
            if marker.exists():
                marker.unlink()
            outcome = run_tests(
                package, {"CAPY_MUTANT": str(site["id"]), "CAPY_MUTANT_HIT": str(marker)},
                timeout=timeout, stop_at_first_failure=trust_output,
            )
            covered = marker.exists()
            spent += outcome["seconds"]
            seen_failure = trust_output and outcome["first_failure"] is not None
            failed = outcome["timed_out"] or seen_failure or outcome["exit"] != 0
            if not failed or covered:
                break  # a failure without the mutant's code having run is a flaky test: try once more
        if outcome["timed_out"]:
            status = "timeout"
        elif failed and covered:
            status = "killed"
        elif failed:
            status = "flaky"
        else:
            status = "survived" if covered else "not_covered"
        record = dict(site, status=status, seconds=outcome["seconds"], first_failure=outcome["first_failure"])
        state["mutants"].append(record)
        print(f"[{index}/{len(order)}] #{site['id']} {status:11} {site['file'].split('/')[-1]}:{site['line']} {site['desc']}", flush=True)
        save()
        time.sleep(args.pause_seconds)
    state["finished"] = len(state["mutants"]) == len(order)
    save()
    print(f"done, see {out / 'summary.md'}", flush=True)


def write_summary(state: dict, path: Path) -> None:
    mutants = state["mutants"]

    def table(key) -> list[str]:
        groups: dict[str, dict[str, int]] = defaultdict(lambda: defaultdict(int))
        for m in mutants:
            groups[key(m)][m["status"]] += 1
        rows = ["| | total | noticed | not noticed | never run by a test | score |", "|---|---|---|---|---|---|"]
        for name in sorted(groups):
            g = groups[name]
            noticed = g["killed"] + g["timeout"]
            total = sum(g.values())
            judged = noticed + g["survived"] + g["not_covered"]
            score = f"{100 * noticed / judged:.0f} %" if judged else "–"
            rows.append(f"| {name} | {total} | {noticed} | {g['survived']} | {g['not_covered']} | {score} |")
        return rows

    lines = [
        "# Mutation run", "",
        f"Commit {state['commit'][:7]}, seed {state['seed']}. Planted {state['planted']}, compiled "
        f"{state['compiled']}, run {len(mutants)}{'' if state.get('finished') else ' (still running)'}. "
        f"One clean test run takes {state['baseline_seconds']} s.", "",
        "## All", "", *table(lambda m: "all"), "",
        "## By folder", "", *table(lambda m: m["file"].split("/")[-2]), "",
        "## By kind of bug", "", *table(lambda m: m["kind"]), "",
        "## By file", "", *table(lambda m: m["file"].split("/")[-1]), "",
        "## Not noticed (the code runs in a test, but no test fails)", "",
    ]
    for status, title in (("survived", None), ("not_covered", "## Never run by any test"), ("flaky", "## Flaky")):
        if title:
            lines += ["", title, ""]
        for m in sorted((m for m in mutants if m["status"] == status), key=lambda m: (m["file"], m["line"])):
            lines.append(f"- #{m['id']} `{m['file'].split('CapybaraTraining/', 2)[-1]}:{m['line']}` {m['desc']}: `{m['src'][:150]}`")
    path.write_text("\n".join(lines) + "\n", encoding="utf-8")


def command_cleanup(args: argparse.Namespace) -> None:
    repo = Path(args.repo).expanduser()
    sandbox = Path(args.sandbox).expanduser()
    if "mutation-sandbox" not in sandbox.name:
        sys.exit("refusing: the sandbox folder name must contain 'mutation-sandbox'")
    if sandbox.exists():
        run(["git", "worktree", "remove", "--force", str(sandbox)], cwd=repo)
    run(["git", "worktree", "prune"], cwd=repo)
    print("sandbox removed")


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    commands = parser.add_subparsers(dest="command", required=True)

    scan = commands.add_parser("scan", help="list possible mutants without building anything")
    scan.add_argument("--repo", default=".")
    scan.add_argument("--sites", type=int, default=520)
    scan.add_argument("--seed", type=int, default=1)
    scan.add_argument("--show", type=int, default=40)
    scan.add_argument("--write", help="write an instrumented copy of the sources into this folder")
    scan.add_argument("--focus", choices=sorted(FOCUS_SETS), help="only these paths (see FOCUS_SETS)")
    scan.set_defaults(handler=command_scan)

    runner = commands.add_parser("run", help="plant, build and test the mutants in a sandbox worktree")
    runner.add_argument("--repo", required=True, help="the real checkout (only used to add the worktree)")
    runner.add_argument("--ref", required=True, help="commit to test")
    runner.add_argument("--out", required=True, help="folder for results.json, summary.md and logs")
    runner.add_argument("--sandbox", default=DEFAULT_SANDBOX)
    runner.add_argument("--sites", type=int, default=520)
    runner.add_argument("--seed", type=int, default=1)
    runner.add_argument("--budget-minutes", type=float, default=150, help="test time to spend, pauses not counted")
    runner.add_argument("--pause-seconds", type=float, default=20, help="rest after each mutant")
    runner.add_argument("--max-load", type=float, default=0, help="wait while the load average is above this (default: half the cores)")
    runner.add_argument("--reuse", help="results.json of an earlier run: plant the same mutants again")
    runner.add_argument("--focus", choices=sorted(FOCUS_SETS), help="only these paths (see FOCUS_SETS)")
    runner.add_argument("--only", help="with --reuse: comma-separated statuses, e.g. survived,not_covered")
    runner.set_defaults(handler=command_run)

    cleanup = commands.add_parser("cleanup", help="remove the sandbox worktree")
    cleanup.add_argument("--repo", required=True)
    cleanup.add_argument("--sandbox", default=DEFAULT_SANDBOX)
    cleanup.set_defaults(handler=command_cleanup)

    args = parser.parse_args()
    args.handler(args)


if __name__ == "__main__":
    main()
