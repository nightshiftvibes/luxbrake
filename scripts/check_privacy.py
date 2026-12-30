"""Privacy manifest guard for scripts/check.sh. Run with python3 -I.

  check_privacy.py <source folder> <PrivacyInfo.xcprivacy>

Fails when the Swift code names an API of one of Apple's "required reason"
categories that the manifest does not declare, or when the manifest declares
a category no code uses. A plain text search for the symbols Apple lists
(NSPrivacyAccessedAPIType, read 2026-12-24); comments are skipped. It cannot
judge whether the reason code fits. @AppStorage counts as UserDefaults.
"""
import pathlib
import plistlib
import re
import sys

APIS = {
    "UserDefaults": r"UserDefaults|AppStorage",
    "FileTimestamp": r"creationDate(?:Key)?|modificationDate|fileModificationDate|contentModificationDate(?:Key)?"
                     r"|f?getattrlist(?:bulk|at)?|[fl]?stat(?=\()|fstatat",
    "SystemBootTime": r"systemUptime|mach_absolute_time",
    "DiskSpace": r"volumeAvailableCapacity\w*|volumeTotalCapacity\w*|systemFreeSize|systemSize|f?statv?fs",
    "ActiveKeyboards": r"activeInputModes",
}
COMMENT = re.compile(r"/\*.*?\*/|(?<!:)//[^\n]*", re.S)

folder, manifest = pathlib.Path(sys.argv[1]), sys.argv[2]
sources = sorted(folder.rglob("*.swift"))
if not sources:
    sys.exit(f"FAIL: no Swift sources in {folder}")
used = {}
for path in sources:
    code = COMMENT.sub("", path.read_text(encoding="utf-8"))
    for name, pattern in APIS.items():
        if match := re.search(rf"\b(?:{pattern})\b", code):
            used.setdefault("NSPrivacyAccessedAPICategory" + name, f"{match.group(0)} in {path}")
with open(manifest, "rb") as file:
    declared = {entry["NSPrivacyAccessedAPIType"] for entry in plistlib.load(file)["NSPrivacyAccessedAPITypes"]}

problems = [f"{c} is used ({used[c]}) but not in {manifest}" for c in sorted(used.keys() - declared)]
problems += [f"{c} is in {manifest} but no code uses it" for c in sorted(declared - used.keys())]
if problems:
    sys.exit("FAIL: " + "\nFAIL: ".join(problems))
