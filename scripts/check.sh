#!/bin/sh
# Full check before every merge: signing guard, then build and unit tests
# on a simulator.
# Usage: scripts/check.sh   (run from anywhere)
# With your own bundle ID in Config/Local.xcconfig:
#   EXPECTED_BUNDLE_ID=<your own bundle ID> scripts/check.sh
set -eu
cd "$(dirname "$0")/.."

# The signing team lives only in the git-ignored Config/Local.xcconfig.
# Xcode's Signing pane writes DEVELOPMENT_TEAM into the project file at
# target level, where it would silently override the xcconfig.
if grep -n "DEVELOPMENT_TEAM" Luxbrake.xcodeproj/project.pbxproj; then
  echo "FAIL: DEVELOPMENT_TEAM found in project.pbxproj; keep it in Config/Local.xcconfig" >&2
  exit 1
fi
if git ls-files --error-unmatch Config/Local.xcconfig >/dev/null 2>&1; then
  echo "FAIL: Config/Local.xcconfig is tracked by git" >&2
  exit 1
fi

# Every string in the String Catalogs needs a German translation with the
# same placeholders (English is the source language). Keys marked
# shouldTranslate: false (brand and format names) are exempt.
CATALOGS="Luxbrake/Localizable.xcstrings Luxbrake/InfoPlist.xcstrings"
# shellcheck disable=SC2086
/usr/bin/python3 -I scripts/check_strings.py catalogs $CATALOGS

# Every "required reason" API the code uses is declared in the privacy manifest.
/usr/bin/python3 -I scripts/check_privacy.py Luxbrake Luxbrake/PrivacyInfo.xcprivacy

# Unit tests run on our own simulator only; no other simulator on this Mac is
# used or booted. Created on first run.
SIM_NAME="Luxbrake Test iPhone"
sim_udid() {
  xcrun simctl list devices available -j | /usr/bin/python3 -I -c '
import json, sys
name = sys.argv[1]
for runtime, devices in json.load(sys.stdin)["devices"].items():
    if "iOS" in runtime:
        for d in devices:
            if d["name"] == name:
                print(d["udid"]); sys.exit(0)
' "$SIM_NAME"
}
UDID=$(sim_udid)
if [ -z "$UDID" ]; then
  # The newest installed iOS from 26.0 (the app's minimum) up to the SDK of this
  # Xcode, and an iPhone that this iOS supports: not every type Xcode lists fits.
  PICK=$(xcrun simctl list runtimes available -j | /usr/bin/python3 -I -c '
import json, re, sys
def version(text): return tuple(map(int, (text + ".0").split(".")[:2]))
found = [(version(r["version"]), r["identifier"], d["identifier"])
         for r in json.load(sys.stdin)["runtimes"] if ".iOS-" in r["identifier"]
         for d in r.get("supportedDeviceTypes", []) if re.match(r"iPhone \d", d["name"])
         if (26, 0) <= version(r["version"]) <= version(sys.argv[1])]
if found:
    newest = max(found)[0]
    print(*next(f[1:] for f in found if f[0] == newest))
' "$(xcrun --sdk iphonesimulator --show-sdk-version)")
  if [ -z "$PICK" ]; then
    echo "FAIL: no iPhone simulator for this Xcode; install an iOS 26 or later simulator in Xcode > Settings > Components" >&2
    exit 1
  fi
  RUNTIME=${PICK% *} DEVTYPE=${PICK#* }
  UDID=$(xcrun simctl create "$SIM_NAME" "$DEVTYPE" "$RUNTIME")
  echo "Created simulator $SIM_NAME ($UDID, $DEVTYPE, $RUNTIME)"
fi

xcodebuild -project Luxbrake.xcodeproj -scheme Luxbrake \
  -destination "platform=iOS Simulator,id=$UDID" \
  test CODE_SIGNING_ALLOWED=NO -quiet

# The Info.plist of the app just built. The expected bundle ID is not read from the
# project on purpose: with another ID the App Store and the iPhone would see a different app.
APP=$(xcodebuild -project Luxbrake.xcodeproj -scheme Luxbrake \
  -destination "platform=iOS Simulator,id=$UDID" -showBuildSettings -json 2>/dev/null |
  /usr/bin/python3 -I -c '
import json, os, sys
for t in json.load(sys.stdin):
    if t["target"] == "Luxbrake":
        s = t["buildSettings"]
        print(os.path.join(s["TARGET_BUILD_DIR"], s["WRAPPER_NAME"]))
        break
')
if [ -z "$APP" ]; then
  echo "FAIL: cannot find the built app of target Luxbrake" >&2
  exit 1
fi
/usr/bin/python3 -I scripts/check_app.py "$APP" "${EXPECTED_BUNDLE_ID:-de.nightshiftvibes.luxbrake}"

# Every string the compiler extracted from the app's code must be in the
# catalog; otherwise it would show in English on a German device. Only the
# folder of the architecture just built is read (older builds may have left
# other architectures behind), and within it only the sources this build
# compiled (see scripts/check_strings.py).
ARCH_DIRS=$(xcodebuild -project Luxbrake.xcodeproj -scheme Luxbrake \
  -destination "platform=iOS Simulator,id=$UDID" -showBuildSettings -json 2>/dev/null |
  /usr/bin/python3 -I -c '
import json, os, sys
for t in json.load(sys.stdin):
    if t["target"] == "Luxbrake":
        s = t["buildSettings"]
        for arch in s["ARCHS"].split():
            print(os.path.join(s["OBJECT_FILE_DIR_normal"], arch))
        break
')
if [ -z "$ARCH_DIRS" ]; then
  echo "FAIL: cannot find the build folder of target Luxbrake" >&2
  exit 1
fi
echo "$ARCH_DIRS" | while IFS= read -r dir; do
  # shellcheck disable=SC2086
  /usr/bin/python3 -I scripts/check_strings.py extracted "$dir" $CATALOGS
done
echo "OK: signing guard, German translations, privacy manifest, simulator build, unit tests, built Info.plist and catalog coverage passed"
