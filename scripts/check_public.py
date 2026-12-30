"""Guard against private data in the public repository. Run with python3 -I.

  check_public.py <folder>

In a git repository it reads the tracked files, elsewhere every file below
the folder. Fails on folders and files that are not meant for the public,
signing team IDs, private keys, addresses of a local network, paths of a home
folder or a drive, email addresses other than GitHub's no-reply ones, and
backup files. A finding names the file and line, never the text.

Every run first tries the patterns on invented lines. Patterns and lines are
written so that this file does not match itself.
"""
import os
import re
import subprocess
import sys

PRIVATE = re.compile(r"(?:notes|design|tools|\.claude)/|LOOP\.md$", re.IGNORECASE)
BACKUP = "LuxbrakeTests/Fixtures/backup-v1.luxbrake"
BACKUP_START = b"LUXBRAKE-BACKUP\n"
PATTERNS = {
    "signing team ID": re.compile(r'(?:DEVELOPMENT_TEAM|DevelopmentTeam)(?:\[[^\]]*\])?"?\s*=\s*"?[A-Z0-9]{10}\b'),
    "private key": re.compile(r"BEGIN [A-Z ]*PRIVATE KEY"),
    "local network address": re.compile(
        r"\b(?:192\.168|10\.\d{1,3}|172\.(?:1[6-9]|2\d|3[01]))\.\d{1,3}\.\d{1,3}\b"),
    "home folder or drive path": re.compile(r"/[U]sers/|(?<![\w.-])/(?:[h]ome|[V]olumes)/"),
}
EMAIL = re.compile(r"[A-Za-z0-9._%+-]+@(?:[A-Za-z0-9-]+\.)+[A-Za-z]{2,}")
# GitHub's no-reply addresses, and image names such as Icon@2x.png.
NO_ADDRESS = re.compile(r"noreply@github\.com|.+@users\.noreply\.github\.com|.+@[23]x\.png")

# Invented. Each line must be found as its kind, and nothing in the last ones.
MUST_FIND = [
    ("signing team ID", "DEVELOPMENT_TEAM" + " = A1B2C3D4E5;"),
    ("signing team ID", "DEVELOPMENT_TEAM[sdk=iphoneos*]" + ' = "ABCDEFGHIJ"'),
    ("signing team ID", "DevelopmentTeam" + " = A1B2C3D4E5;"),
    ("private key", "-----BEGIN " + "EC PRIVATE KEY-----"),
    ("local network address", ".".join(["192", "168", "1", "20"])),
    ("local network address", ".".join(["10", "0", "0", "5"])),
    ("local network address", ".".join(["172", "16", "0", "5"])),
    ("home folder or drive path", "file://" + "/Us" + "ers/someone/x"),
    ("home folder or drive path", '"/ho' + 'me/someone/x"'),
    ("home folder or drive path", "cd /Vol" + "umes/Disk"),
    ("email address", "some.one" + "@" + "mail.test.example"),
]
MUST_PASS = [
    "DEVELOPMENT_TEAM = YOUR_TEAM_ID, Icon@2x.png, version 10.2.1",
    "1+name@users.noreply.github.com https://test.example/home/x",
]


def kinds(line):
    found = [kind for kind, pattern in PATTERNS.items() if pattern.search(line)]
    if any(not NO_ADDRESS.fullmatch(address) for address in EMAIL.findall(line)):
        found.append("email address")
    return found


def self_test():
    wrong = [f"{kind} (line {number})" for number, (kind, line) in enumerate(MUST_FIND, 1) if kinds(line) != [kind]]
    wrong += [f"harmless line {number}" for number, line in enumerate(MUST_PASS, 1) if kinds(line)]
    wrong += [f"no test line for: {kind}" for kind in {*PATTERNS, "email address"} - {kind for kind, _ in MUST_FIND}]
    if wrong:
        sys.exit("FAIL: self-test of check_public.py: " + ", ".join(wrong))


def stop(error):
    raise error


def names(folder):
    if os.path.exists(os.path.join(folder, ".git")):
        listed = subprocess.run(["git", "-C", folder, "ls-files", "-z"], check=True, stdout=subprocess.PIPE)
        return listed.stdout.decode().split("\0")[:-1]
    return [os.path.relpath(os.path.join(path, name), folder)
            for path, folders, files in os.walk(folder, onerror=stop)
            for name in files + [f for f in folders if os.path.islink(os.path.join(path, f))]]


def problems(folder, name):
    path = os.path.join(folder, name)
    if PRIVATE.match(name):
        yield f"not meant for the public: {name}"
    if os.path.islink(path) or not os.path.isfile(path):
        yield f"not a plain file: {name}"
        return
    with open(path, "rb") as file:
        data = file.read()
    if name != BACKUP and (name.lower().endswith(".luxbrake") or data.startswith(BACKUP_START)):
        yield f"backup file: {name}"
    # Without the zero bytes, text in UTF-16 can be searched too.
    for number, line in enumerate(data.replace(b"\0", b"").decode("utf-8", "replace").split("\n"), 1):
        for kind in kinds(line):
            yield f"{kind}: {name}:{number}"


if __name__ == "__main__":
    if len(sys.argv) != 2 or not os.path.isdir(sys.argv[1]):
        sys.exit("Usage: check_public.py <folder>")
    self_test()
    try:
        files = sorted(names(sys.argv[1]))
        found = [problem for name in files for problem in problems(sys.argv[1], name)]
    except OSError as error:
        sys.exit(f"FAIL: cannot read everything: {error.strerror}")
    if not files:
        sys.exit("FAIL: no files to check")
    if found:
        sys.exit("\n".join(f"FAIL: {p}" for p in found))
    print(f"No private data found in {len(files)} files")
