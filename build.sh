#!/bin/bash
# Builds Kwotabar (for Apple-chip and Intel Macs), installs it in /Applications and starts it.
#
#   ./build.sh                 test, build, sign, install, launch   (the normal "update" command)
#   ./build.sh --release       same, and also notarize with Apple and make build/Kwotabar-<version>.dmg to share
#   ./build.sh --skip-tests    same, without running the tests first
#   ./build.sh --no-install    test and build only; the app is left in ./build
#
# Signing: uses the "Developer ID Application" certificate in the keychain if there is one (or the one named
# in KWOTABAR_SIGN_ID); otherwise it signs ad-hoc, which only runs on the Mac that built it.
# A file named build.local next to this script can set BACKUP="<path>.zip" to save a zip of the source after
# every build.
# Notarizing (--release) uses the notarytool keychain profile "kwotabar-notary" (or KWOTABAR_NOTARY_PROFILE),
# saved once with: xcrun notarytool store-credentials kwotabar-notary --apple-id <email> --team-id <team>
set -euo pipefail
cd "$(dirname "$0")"

APP_NAME="Kwotabar"
EXE="Kwotabar"
BUNDLE_ID="com.kwotabar.Kwotabar"
VERSION="1.0"
BUILD_NUMBER="$(git rev-list --count HEAD 2>/dev/null || echo 1)"
APP="build/$APP_NAME.app"
INSTALLED="/Applications/$APP_NAME.app"
BACKUP=""
OLD_APP="/Applications/AI Usage Bar.app"   # the app's name until December 2026
NOTARY_PROFILE="${KWOTABAR_NOTARY_PROFILE:-kwotabar-notary}"
[ -f build.local ] && source build.local

RUN_TESTS=1
INSTALL=1
RELEASE=0
for arg in "$@"; do
  case "$arg" in
    --release) RELEASE=1 ;;
    --skip-tests) RUN_TESTS=0 ;;
    --no-install) INSTALL=0 ;;
    *) echo "Unknown option: $arg"; exit 1 ;;
  esac
done

step() { printf '\n==> %s\n' "$1"; }

SIGN_ID="${KWOTABAR_SIGN_ID:-$(security find-identity -v -p codesigning 2>/dev/null \
  | grep -o '"Developer ID Application: [^"]*"' | head -1 | tr -d '"' || true)}"
if [ "$RELEASE" = 1 ] && [ -z "$SIGN_ID" ]; then
  echo "--release needs a Developer ID Application certificate in the keychain, and none was found."
  exit 1
fi

if [ "$RUN_TESTS" = 1 ]; then
  step "Running tests"
  TEST_LOG="$(mktemp -t kwotabar-tests)"
  if ! swift test >"$TEST_LOG" 2>&1; then
    grep -E "error:|failed" "$TEST_LOG" | head -20 || true
    echo "Tests failed (full log: $TEST_LOG). Nothing was installed."
    exit 1
  fi
  grep -E "Executed [0-9]+ tests" "$TEST_LOG" | tail -1 || true
  rm -f "$TEST_LOG"
fi

step "Building (Release, Apple chip and Intel)"
ARCHS=(--arch arm64 --arch x86_64)
swift build -c release "${ARCHS[@]}"
BIN="$(swift build -c release "${ARCHS[@]}" --show-bin-path)/$EXE"
lipo -archs "$BIN"

step "Assembling $APP_NAME.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/$EXE"
cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key><string>en</string>
    <key>CFBundleExecutable</key><string>$EXE</string>
    <key>CFBundleIconFile</key><string>AppIcon</string>
    <key>CFBundleIdentifier</key><string>$BUNDLE_ID</string>
    <key>CFBundleInfoDictionaryVersion</key><string>6.0</string>
    <key>CFBundleName</key><string>$APP_NAME</string>
    <key>CFBundleDisplayName</key><string>$APP_NAME</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleShortVersionString</key><string>$VERSION</string>
    <key>CFBundleVersion</key><string>$BUILD_NUMBER</string>
    <key>LSMinimumSystemVersion</key><string>14.0</string>
    <key>LSUIElement</key><true/>
    <key>LSApplicationCategoryType</key><string>public.app-category.utilities</string>
    <key>NSHighResolutionCapable</key><true/>
    <key>NSHumanReadableCopyright</key><string>Free and open source. Not affiliated with Anthropic or OpenAI.</string>
</dict>
</plist>
PLIST
plutil -lint -s "$APP/Contents/Info.plist"

if [ -n "$SIGN_ID" ]; then
  step "Signing with $SIGN_ID"
  # Hardened runtime and a secure timestamp: what Apple's notarization requires.
  # (The first time, macOS may ask to let codesign use the key: type your Mac password, then Always Allow.)
  codesign --force --options runtime --timestamp --sign "$SIGN_ID" "$APP"
else
  step "Signing to run on this Mac only (ad-hoc: no Developer ID certificate found)"
  codesign --force --sign - --timestamp=none "$APP"
fi
codesign --verify --strict "$APP"

# Sends a file to Apple's notary service and waits for the answer; on a rejection, prints Apple's reasons and stops.
notarize() {
  local file="$1" log
  log="$(mktemp -t kwotabar-notary)"
  if ! xcrun notarytool submit "$file" --keychain-profile "$NOTARY_PROFILE" --wait | tee "$log" \
       || ! grep -q "status: Accepted" "$log"; then
    local submission
    submission="$(grep -m1 -oE 'id: [0-9a-f-]{36}' "$log" | cut -d' ' -f2 || true)"
    [ -n "$submission" ] && xcrun notarytool log "$submission" --keychain-profile "$NOTARY_PROFILE" || true
    echo "Apple did not accept $(basename "$file") (details above). Nothing was installed."
    exit 1
  fi
  rm -f "$log"
}

if [ "$RELEASE" = 1 ]; then
  # 1. The app itself, so the approval travels with it once it's copied to Applications.
  step "Notarizing the app with Apple (usually a few minutes)"
  SUBMIT_ZIP="$(mktemp -t kwotabar-notarize).zip"
  rm -f "$SUBMIT_ZIP"
  ditto -c -k --keepParent "$APP" "$SUBMIT_ZIP"
  notarize "$SUBMIT_ZIP"
  rm -f "$SUBMIT_ZIP"
  xcrun stapler staple "$APP"
  xcrun stapler validate "$APP"
  spctl --assess --type execute --verbose=2 "$APP"

  # 2. The disk image people download: a black window with Kwotabar, an arrow and the
  #    Applications folder, to drag it onto (Tools/make-dmg.sh).
  step "Making the disk image"
  DMG="build/$APP_NAME-$VERSION.dmg"
  Tools/make-dmg.sh "$APP" "$DMG"
  codesign --force --timestamp --sign "$SIGN_ID" "$DMG"

  step "Notarizing the disk image with Apple"
  notarize "$DMG"
  xcrun stapler staple "$DMG"
  xcrun stapler validate "$DMG"
  spctl --assess --type open --context context:primary-signature --verbose=2 "$DMG"
  rm -f "build/$APP_NAME-$VERSION.zip"   # the zip download used before the disk image
  echo "Ready to share: $(pwd)/$DMG"
fi

if [ -n "$BACKUP" ]; then
  step "Backing up the source code"
  TMP_ZIP="$(mktemp -t kwotabar-source).zip"
  rm -f "$TMP_ZIP"
  PROJECT_DIR="$(pwd)"
  ( cd "$(dirname "$PROJECT_DIR")" && zip -rq "$TMP_ZIP" "$(basename "$PROJECT_DIR")" \
      -x "*/.build/*" "*/build/*" "*/.git/*" "*/.swiftpm/*" "*.DS_Store" )
  mv -f "$TMP_ZIP" "$BACKUP"
  echo "Saved $BACKUP"
fi

if [ "$INSTALL" = 0 ]; then
  echo
  echo "Built: $(pwd)/$APP (not installed)"
  exit 0
fi

step "Installing in /Applications"
if pgrep -x "$EXE" >/dev/null; then
  pkill -x "$EXE" || true
  for _ in 1 2 3 4 5 6 7 8 9 10; do pgrep -x "$EXE" >/dev/null || break; sleep 0.5; done
fi
rm -rf "$INSTALLED"
ditto "$APP" "$INSTALLED"

# The app used to be called "AI Usage Bar". Quit that copy and move it to the Trash (settings and
# history were carried over on the first launch of Kwotabar).
if [ -d "$OLD_APP" ]; then
  pkill -x AIUsageBar 2>/dev/null || true
  sleep 1
  TRASHED="$HOME/.Trash/AI Usage Bar $(date +%Y-%m-%d-%H%M%S).app"
  mv "$OLD_APP" "$TRASHED" && echo "Moved the old AI Usage Bar app to the Trash"
fi

step "Starting $APP_NAME"
open "$INSTALLED"
echo
echo "Done. Look for Kwotabar (the Claude and ChatGPT logos) in your menu bar."
