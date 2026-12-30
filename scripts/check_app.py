"""Guard for the built app in scripts/check.sh. Run with python3 -I.

  check_app.py <built .app> <expected bundle ID>

Reads the Info.plist Xcode generated and fails when the camera text is
missing or empty, the bundle ID is not the expected one, the app shares its
Documents folder (UIFileSharingEnabled), or the icons of the backup file
type are not named or not in the bundle.
"""
import pathlib
import plistlib
import sys

BACKUP_ICONS = {"BackupIcon64.png", "BackupIcon320.png"}

app, expected_id = pathlib.Path(sys.argv[1]), sys.argv[2]
try:
    with open(app / "Info.plist", "rb") as file:
        info = plistlib.load(file)
except (OSError, ValueError, plistlib.InvalidFileException) as error:
    sys.exit(f"FAIL: cannot read the Info.plist of the built app: {error}")

problems = []
camera = info.get("NSCameraUsageDescription")
if not isinstance(camera, str) or not camera.strip():
    problems.append("NSCameraUsageDescription is missing or empty; the app would crash when it asks for the camera")
if info.get("CFBundleIdentifier") != expected_id:
    problems.append(f"CFBundleIdentifier is {info.get('CFBundleIdentifier')!r}, expected {expected_id!r}")
# Anything but an absent key or a plain false counts as on, e.g. the text "YES".
if info.get("UIFileSharingEnabled", False) is not False:
    problems.append("UIFileSharingEnabled is on; the Files app would show the app's Documents folder")
for types, key in (("UTExportedTypeDeclarations", "UTTypeIconFiles"), ("CFBundleDocumentTypes", "CFBundleTypeIconFiles")):
    named = {icon for entry in info.get(types, []) for icon in entry.get(key, [])}
    problems += [f"backup file icon {icon} is not named in {types}" for icon in sorted(BACKUP_ICONS - named)]
    problems += [f"backup file icon {icon}, named in {types}, is not in the bundle"
                 for icon in sorted(named) if not (app / icon).is_file()]
if problems:
    sys.exit("\n".join(f"FAIL: {p}" for p in problems))
print(f"Built app: bundle ID {expected_id}, camera text, no file sharing, backup icons OK")
