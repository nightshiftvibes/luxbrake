"""String Catalog guards for scripts/check.sh. Run with python3 -I.

  check_strings.py catalogs <file.xcstrings>...
      Every key needs a German value in state "translated" (keys marked
      shouldTranslate: false are exempt), with the same format specifiers
      as the English key. A catalog without strings fails.

  check_strings.py extracted <Objects-normal/arch dir> <file.xcstrings>...
      Every key the compiler extracted from the sources of this build must
      exist in the catalog named after its table (Localizable ->
      Localizable.xcstrings). Only the *.stringsdata of the sources listed
      in the build's *.SwiftFileList are read, and each must name that
      source, so files left by older builds (other architectures, deleted
      or renamed sources, pre-localization builds) are ignored. A listed
      source without its .stringsdata, or zero keys in total, fails.
"""
import json
import os
import re
import sys

# printf-style specifier: optional position, flags, width, precision,
# length modifier, conversion. %% is a literal percent sign. The space flag
# is left out on purpose, so "100 % sure" is plain text, not a specifier.
SPEC = re.compile(
    r"%(?:%|(?:(\d+)\$)?[-+#0']*(?:\d+|\*)?(?:\.(?:\d+|\*))?"
    r"(hh|h|ll|l|q|z|t|j|L)?([@dDiuUxXoOfFeEgGaAcCsSp]))"
)
# Plural categories that may leave out the number ("eine Blendenstufe").
MAY_OMIT = {"zero", "one", "two"}


# Plural substitution token, e.g. %#@stops@ or %1$#@stops@. It counts as a
# placeholder of type "#@" (not %@); the specifiers inside the entry's
# "substitutions" are not checked.
SUBST = re.compile(r"%(?:(\d+)\$)?#@\w+@")


def specs(text):
    """Sorted (position, type) pairs; unnumbered specifiers count 1, 2, ..."""
    out, implicit = [], 0
    tokens = []
    for m in SUBST.finditer(text):
        tokens.append((m.start(), m.group(1), "#@"))
    plain = SUBST.sub(lambda m: "\0" * len(m.group(0)), text)
    for m in SPEC.finditer(plain):
        if m.group(0) != "%%":
            tokens.append((m.start(), m.group(1), (m.group(2) or "") + m.group(3)))
    for _, pos, kind in sorted(tokens):
        implicit += 1
        out.append((int(pos) if pos else implicit, kind))
    return sorted(out)


def units(node, path=()):
    """Yield (variation path, stringUnit) for a localization, recursing into
    plural/device variations. A leaf without stringUnit yields None."""
    if "stringUnit" in node:
        yield path, node["stringUnit"]
    variations = node.get("variations")
    if variations:
        for kind, cases in variations.items():
            for case, sub in cases.items():
                yield from units(sub, path + (f"{kind}.{case}",))
    elif "stringUnit" not in node:
        yield path, None


def q(text):
    return json.dumps(text, ensure_ascii=False)


def load(path):
    try:
        with open(path, encoding="utf-8") as fh:
            strings = json.load(fh)["strings"]
    except (OSError, ValueError, KeyError, TypeError) as err:
        fail(f"FAIL: cannot read {path}: {err}")
    if not isinstance(strings, dict) or not strings:
        fail(f"Catalog has no strings: {path}")
    return strings


def fail(message):
    print(message, file=sys.stderr)
    sys.exit(1)


def check_catalogs(paths):
    missing, mismatched = [], []
    for path in paths:
        for key, entry in load(path).items():
            if entry.get("shouldTranslate") is False:
                continue
            de = entry.get("localizations", {}).get("de")
            found = list(units(de)) if de else []
            if not found:  # no German entry, or variations without cases
                found = [((), None)]
            if any(u is None or u.get("state") != "translated"
                   or not str(u.get("value", "")).strip() for _, u in found):
                missing.append(key)
                continue
            want = specs(key)
            for var, u in found:
                got = specs(u["value"])
                ok = got == want
                if not ok and var and var[-1].split(".")[-1] in MAY_OMIT:
                    ok = all(s in want for s in got)
                if not ok:
                    mismatched.append((key, u["value"]))
    for key in missing:
        print(f"Missing German translation: {q(key)}", file=sys.stderr)
    for key, value in mismatched:
        print(f"Placeholder mismatch: {q(key)} -> de {q(value)}", file=sys.stderr)
    if missing or mismatched:
        fail(f"FAIL: {len(missing)} string(s) without German translation, "
             f"{len(mismatched)} placeholder mismatch(es)")


def swift_file_list(arch_dir):
    lists = [f for f in os.listdir(arch_dir) if f.endswith(".SwiftFileList")]
    if len(lists) != 1:
        fail(f"FAIL: expected one .SwiftFileList in {arch_dir}, found {len(lists)}")
    with open(os.path.join(arch_dir, lists[0]), encoding="utf-8") as fh:
        # One path per line, spaces escaped with a backslash.
        return [re.sub(r"\\(.)", r"\1", line.strip()) for line in fh if line.strip()]


def check_extracted(arch_dir, paths):
    catalogs = {os.path.splitext(os.path.basename(p))[0]: p for p in paths}
    if not os.path.isdir(arch_dir):
        fail(f"FAIL: no build folder {arch_dir}")
    files = []
    for source in swift_file_list(arch_dir):
        stem = os.path.splitext(os.path.basename(source))[0]
        files.append((os.path.join(arch_dir, stem + ".stringsdata"), source))
    # Strings from App Shortcuts, written by every build of the target.
    extra = os.path.join(arch_dir, "ExtractedAppShortcutsMetadata.stringsdata")
    if os.path.exists(extra):
        files.append((extra, None))
    known, absent, total = {}, set(), 0
    for f, source in files:
        try:
            with open(f, encoding="utf-8") as fh:
                data = json.load(fh)
        except (OSError, ValueError) as err:
            fail(f"FAIL: no strings extracted for {source or f}: {err}")
        if source is not None and data.get("source") != source:
            fail(f"FAIL: {f} belongs to {data.get('source')}, not {source}")
        for table, entries in data.get("tables", {}).items():
            if table not in catalogs:
                fail(f"FAIL: strings for table {table} but no {table}.xcstrings given")
            if table not in known:
                known[table] = set(load(catalogs[table]))
            total += len(entries)
            absent |= {e["key"] for e in entries} - known[table]
    if total == 0:
        fail(f"FAIL: no strings extracted under {arch_dir}")
    for key in sorted(absent):
        print(f"String in code but not in catalog: {q(key)}", file=sys.stderr)
    if absent:
        fail(f"FAIL: {len(absent)} string(s) in code but not in catalog")


if __name__ == "__main__":
    args = sys.argv[1:]
    if len(args) >= 2 and args[0] == "catalogs":
        check_catalogs(args[1:])
    elif len(args) >= 3 and args[0] == "extracted":
        check_extracted(args[1], args[2:])
    else:
        fail(__doc__)
