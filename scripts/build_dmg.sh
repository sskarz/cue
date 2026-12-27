#!/bin/zsh
set -euo pipefail

# Builds a native macOS drag-to-Applications DMG installer for Aere Cue
# styled in Aere Browser's Scribble design language.
#
# Usage:
#     ./scripts/build_dmg.sh [version]
#
# Uses an existing build/Cue.app if present, or runs ./scripts/build_app.sh
# first if missing. Outputs build/Cue.dmg (compressed read-only UDZO).

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
APP_NAME="Cue"
VOL_NAME="Install Cue"
APP_PATH="${CUE_APP_PATH:-${ROOT_DIR}/build/${APP_NAME}.app}"
OUT_DMG="${CUE_DMG_PATH:-${ROOT_DIR}/build/${APP_NAME}.dmg}"
BG_DIR="${ROOT_DIR}/build"
BG_TIFF="${BG_DIR}/dmg-bg.tiff"

# Build Cue.app if it doesn't exist yet
if [[ ! -d "${APP_PATH}" ]]; then
  echo "${APP_PATH} not found; building ${APP_NAME}.app first..."
  zsh "${ROOT_DIR}/scripts/build_app.sh" "${1:-}"
fi

if [[ ! -d "${APP_PATH}" ]]; then
  echo "error: ${APP_PATH} was not created." >&2
  exit 1
fi

# Generate the Retina HiDPI Scribble DMG background
echo "Generating Scribble DMG background..."
swift "${ROOT_DIR}/scripts/generate_dmg_bg.swift" "${BG_DIR}"
if [[ ! -f "${BG_TIFF}" ]]; then
  echo "error: expected DMG background at ${BG_TIFF}." >&2
  exit 1
fi

WORK_DIR="$(mktemp -d "${TMPDIR:-/tmp}/cue-dmg.XXXXXX")"
STAGE_DIR="${WORK_DIR}/stage"
RW_DMG="${WORK_DIR}/${APP_NAME}-rw.dmg"
MOUNT_DEV=""
MOUNT_DIR=""

cleanup() {
  if [[ -n "${MOUNT_DEV}" ]]; then
    hdiutil detach "${MOUNT_DEV}" -quiet >/dev/null 2>&1 \
      || hdiutil detach "${MOUNT_DEV}" -force -quiet >/dev/null 2>&1 \
      || true
  fi
  rm -rf "${WORK_DIR}"
}
trap cleanup EXIT

mkdir -p "${STAGE_DIR}/.background"

echo "Staging ${APP_NAME}.app and Applications symlink..."
ditto "${APP_PATH}" "${STAGE_DIR}/${APP_NAME}.app"
ln -s /Applications "${STAGE_DIR}/Applications"
cp "${BG_TIFF}" "${STAGE_DIR}/.background/bg.tiff"

# Optional volume icon matching Cue's native macOS AppIcon
if [[ -f "${ROOT_DIR}/Resources/AppIcon.icns" ]]; then
  cp "${ROOT_DIR}/Resources/AppIcon.icns" "${STAGE_DIR}/.VolumeIcon.icns"
fi

# Create a read-write HFS+ disk image so Finder can store layout metadata (.DS_Store)
echo "Creating temporary read-write disk image..."
hdiutil create \
  -srcfolder "${STAGE_DIR}" \
  -volname "${VOL_NAME}" \
  -fs HFS+ \
  -fsargs "-c c=64,a=16,e=16" \
  -format UDRW \
  -ov \
  "${RW_DMG}" >/dev/null

# Mount the read-write image
echo "Mounting temporary disk image..."
ATTACH_OUTPUT="$(hdiutil attach -readwrite -noverify -noautoopen "${RW_DMG}")"
MOUNT_DEV="$(print -r -- "${ATTACH_OUTPUT}" | awk '/^\/dev\// { print $1; exit }')"
MOUNT_DIR="$(print -r -- "${ATTACH_OUTPUT}" | awk -F'\t' '/\/Volumes\// { print $NF; exit }')"

if [[ -z "${MOUNT_DEV}" || -z "${MOUNT_DIR}" ]]; then
  echo "error: failed to attach ${RW_DMG}" >&2
  print -r -- "${ATTACH_OUTPUT}" >&2
  exit 1
fi

# Mark custom volume icon bit if SetFile is available (Xcode Command Line Tools)
if [[ -f "${MOUNT_DIR}/.VolumeIcon.icns" ]] && command -v SetFile >/dev/null 2>&1; then
  SetFile -c icnC "${MOUNT_DIR}/.VolumeIcon.icns" 2>/dev/null || true
  SetFile -a C "${MOUNT_DIR}" 2>/dev/null || true
fi

# Configure the Finder window layout via AppleScript.
# Handled gracefully for headless/CI environments where Finder GUI is unavailable.
configure_finder_window() {
  local vol_name="$1"
  osascript <<EOF
tell application "Finder"
  tell disk "${vol_name}"
    open
    set current view of container window to icon view
    set toolbar visible of container window to false
    set statusbar visible of container window to false
    -- 660 x 400 content canvas (+28 pt macOS titlebar)
    set the bounds of container window to {140, 120, 800, 548}
    set viewOptions to the icon view options of container window
    set arrangement of viewOptions to not arranged
    set icon size of viewOptions to 112
    set text size of viewOptions to 13
    set background picture of viewOptions to file ".background:bg.tiff"
    set position of item "${APP_NAME}.app" of container window to {185, 215}
    set position of item "Applications" of container window to {475, 215}
    update without registering applications
    delay 2
    close
  end tell
end tell
EOF
}

if [[ "${CUE_DMG_SKIP_FINDER:-0}" != "1" ]]; then
  echo "Configuring Finder window layout..."
  if ! configure_finder_window "${VOL_NAME}"; then
    echo "warning: Finder layout AppleScript did not complete (headless or Finder busy); continuing with DMG packaging." >&2
  fi
fi

# Ensure hidden metadata stays hidden and flush .DS_Store to disk
chflags hidden "${MOUNT_DIR}/.background" 2>/dev/null || true
rm -rf "${MOUNT_DIR}/.fseventsd" "${MOUNT_DIR}/.Trashes" 2>/dev/null || true
sync
sleep 1

# Detach cleanly with brief retries in case Finder is still flushing .DS_Store
echo "Detaching temporary disk image..."
DETACHED=0
for attempt in 1 2 3 4 5; do
  if hdiutil detach "${MOUNT_DEV}" -quiet >/dev/null 2>&1; then
    DETACHED=1
    break
  fi
  sleep 1
done
if [[ "${DETACHED}" != "1" ]]; then
  hdiutil detach "${MOUNT_DEV}" -force -quiet
fi
MOUNT_DEV=""
MOUNT_DIR=""

# Convert to compressed read-only UDZO DMG
mkdir -p "$(dirname "${OUT_DMG}")"
rm -f "${OUT_DMG}"
echo "Compressing final DMG to ${OUT_DMG}..."
hdiutil convert "${RW_DMG}" \
  -format UDZO \
  -imagekey zlib-level=9 \
  -ov \
  -o "${OUT_DMG}" >/dev/null

# Sign Cue.dmg if a Developer ID Application identity (or explicit non-adhoc identity) is available
pick_dev_id() {
  security find-identity -v -p codesigning 2>/dev/null \
    | awk -F'"' '/Developer ID Application:/ { print $2; exit }' || true
}

DMG_SIGN_IDENTITY="${CUE_SIGN_IDENTITY:-${BENSON_SIGN_IDENTITY:-${JARVIS_SIGN_IDENTITY:-}}}"
if [[ -z "${DMG_SIGN_IDENTITY}" ]]; then
  DMG_SIGN_IDENTITY="$(pick_dev_id)"
fi

if [[ -n "${DMG_SIGN_IDENTITY}" && "${DMG_SIGN_IDENTITY}" != "-" ]]; then
  echo "Signing ${OUT_DMG} with identity: ${DMG_SIGN_IDENTITY}"
  SIGN_ARGS=(--force --sign "${DMG_SIGN_IDENTITY}")
  if [[ "${DMG_SIGN_IDENTITY}" == "Developer ID Application:"* || "${BENSON_SIGN_TIMESTAMP:-0}" == "1" ]]; then
    SIGN_ARGS+=(--timestamp)
  fi
  codesign "${SIGN_ARGS[@]}" "${OUT_DMG}"
  codesign --verify --verbose=2 "${OUT_DMG}"
else
  echo "No Developer ID signing identity found; leaving ${OUT_DMG} unsigned."
fi

echo "Built DMG installer: ${OUT_DMG}"
ls -lh "${OUT_DMG}"
