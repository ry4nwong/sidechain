#!/bin/bash
# Usage: Scripts/resign-rekordbox.sh
#
# Re-signs rekordbox 7 on this Mac so that RAYS can read its memory (the "rekordbox" beat source).
# It keeps the permissions rekordbox already has and Apple's hardened runtime, and adds one
# permission: com.apple.security.get-task-allow ("a debugger may attach to this program").
#
# You run it yourself, once, with rekordbox closed, and again after a rekordbox update.
# RAYS never runs it. It asks before it changes anything.
# What this changes about rekordbox, and the risks: docs/rekordbox.md.
# Undo: run rekordbox's installer again.
set -euo pipefail

APP="/Applications/rekordbox 7/rekordbox.app"
# The only rekordbox RAYS can read (Sources/RaysTempo/RekordboxTypes.swift).
SUPPORTED="7.2.18"
PERMISSION="com.apple.security.get-task-allow"
PLIST_BUDDY="/usr/libexec/PlistBuddy"

usage() {
  echo "Usage: Scripts/resign-rekordbox.sh"
  echo "Re-signs \"$APP\" so that RAYS can read it. Takes no arguments. See docs/rekordbox.md."
}

# Asks a yes/no question; anything but "y" or "yes" (also no answer at all) is a no.
confirm() {
  local answer=""
  printf '%s [y/N] ' "$1"
  read -r answer || true
  case "$answer" in
    y | Y | yes | Yes | YES) return 0 ;;
    *) return 1 ;;
  esac
}

if [ "$#" -gt 0 ]; then
  case "$1" in
    -h | --help)
      usage
      exit 0
      ;;
    *)
      usage >&2
      exit 2
      ;;
  esac
fi

if [ ! -d "$APP" ]; then
  echo "rekordbox is not at \"$APP\". Nothing was changed." >&2
  exit 1
fi

# Anything that runs from inside the app counts: rekordbox itself and its background programs.
RUNNING="$(pgrep -fl "rekordbox.app/Contents/MacOS/" || true)"
if [ -n "$RUNNING" ]; then
  echo "rekordbox is running:" >&2
  echo "$RUNNING" >&2
  echo "Quit it first, then run this again. Nothing was changed." >&2
  exit 1
fi

# The permissions rekordbox is signed with now, in a file of our own that is removed at the end.
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
ENTITLEMENTS="$WORK/rekordbox-entitlements.plist"
if ! codesign -d --entitlements - --xml "$APP" >"$ENTITLEMENTS" 2>/dev/null || [ ! -s "$ENTITLEMENTS" ]; then
  echo "Could not read the permissions rekordbox is signed with. Nothing was changed." >&2
  exit 1
fi
# It must be a list of named permissions ("Dict {"); anything else is not signed over rekordbox.
LISTING="$("$PLIST_BUDDY" -c "Print" "$ENTITLEMENTS" 2>/dev/null || true)"
case "$LISTING" in
  "Dict {"*) ;;
  *)
    echo "The permissions rekordbox is signed with could not be understood. Nothing was changed." >&2
    exit 1
    ;;
esac

CURRENT="$("$PLIST_BUDDY" -c "Print :$PERMISSION" "$ENTITLEMENTS" 2>/dev/null || true)"
if [ "$CURRENT" = "true" ]; then
  echo "rekordbox already has $PERMISSION: it is re-signed. Nothing to do."
  exit 0
fi

VERSION="$("$PLIST_BUDDY" -c "Print :CFBundleShortVersionString" "$APP/Contents/Info.plist" 2>/dev/null || true)"
case "$VERSION" in
  "$SUPPORTED" | "$SUPPORTED".*)
    echo "Found rekordbox $VERSION."
    ;;
  *)
    echo "Warning: this is rekordbox ${VERSION:-of an unknown version}. RAYS reads only rekordbox $SUPPORTED,"
    echo "so re-signing this one will not make the rekordbox beat source work."
    if ! confirm "Re-sign it anyway?"; then
      echo "Nothing was changed."
      exit 1
    fi
    ;;
esac

# 1 on Apple silicon, also in a Terminal that runs under Rosetta (where `uname -m` says x86_64).
if [ "$(sysctl -n hw.optional.arm64 2>/dev/null || true)" != "1" ]; then
  echo "Warning: RAYS reads rekordbox only on a Mac with Apple silicon for now, and this is not one."
  if ! confirm "Re-sign rekordbox anyway?"; then
    echo "Nothing was changed."
    exit 1
  fi
fi

if [ -n "$CURRENT" ]; then
  "$PLIST_BUDDY" -c "Set :$PERMISSION true" "$ENTITLEMENTS"
else
  "$PLIST_BUDDY" -c "Add :$PERMISSION bool true" "$ENTITLEMENTS"
fi

echo
echo "rekordbox will be signed with these permissions (its own, plus $PERMISSION):"
"$PLIST_BUDDY" -c "Print" "$ENTITLEMENTS"
echo
# One list for what is printed and what is run, so the two cannot differ.
# --sign - is a local signature without a name ("ad hoc"); --options runtime keeps the hardened runtime.
SIGN=(codesign --force --deep --sign - --options runtime --entitlements "$ENTITLEMENTS" "$APP")
echo "This is the command that will run, as administrator (rekordbox's folder belongs to the system):"
printf '  sudo'
printf ' %q' "${SIGN[@]}"
printf '\n'
echo
echo "It replaces AlphaTheta's signature on rekordbox, and on every program inside it, with a local one."
echo "  - rekordbox is then no longer notarized by AlphaTheta, and macOS may warn when you open it."
echo "  - macOS may ask again for rekordbox's permissions, and rekordbox for your account sign-in."
echo "  - Another program allowed to debug (or one run as root) could read rekordbox's memory."
echo "  - rekordbox's licence terms may not allow modifying it. That is your decision."
echo "  - A rekordbox update undoes it. To undo it yourself, run rekordbox's installer again."
echo "More in docs/rekordbox.md."
echo
if ! confirm "Re-sign rekordbox now?"; then
  echo "Nothing was changed."
  exit 1
fi

echo "Re-signing (sudo asks for your Mac password; this takes a minute)..."
if ! sudo "${SIGN[@]}"; then
  echo >&2
  echo "Re-signing stopped with an error (above). rekordbox may be left half-signed:" >&2
  echo "if it does not open, run rekordbox's installer again to restore it." >&2
  exit 1
fi

echo
echo "Checking the result..."
FAILED=0
if ! codesign --verify --deep --strict "$APP"; then
  echo "macOS does not accept the new signature (message above)." >&2
  FAILED=1
fi
SIGNED="$(codesign -d --entitlements - --xml "$APP" 2>/dev/null || true)"
case "$SIGNED" in
  *"$PERMISSION"*) ;;
  *)
    echo "The new permission ($PERMISSION) is missing." >&2
    FAILED=1
    ;;
esac
# "flags=0x10002(adhoc,runtime)": runtime is Apple's hardened runtime, which must still be on.
FLAGS="$(codesign -dv "$APP" 2>&1 | grep "flags=" || true)"
case "$FLAGS" in
  *runtime*) ;;
  *)
    echo "The hardened runtime is no longer on (${FLAGS:-no flags found})." >&2
    FAILED=1
    ;;
esac
if [ "$FAILED" = 1 ]; then
  echo "Something went wrong. Run rekordbox's installer again to restore rekordbox." >&2
  exit 1
fi

echo "Done. rekordbox is re-signed:"
echo "  $FLAGS"
echo "Open rekordbox, then choose rekordbox as the beat source in RAYS (Setup > Controller)."
echo "To undo this, run rekordbox's installer again."
