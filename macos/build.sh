#!/bin/bash
# Builds Desktop Cats for macOS.
#
#   ./build.sh            Release build, ad-hoc signed  -> dist/Desktop Cats.app + dist/DesktopCats-<version>.zip
#                         (for trying it out / sending to friends; no Apple account needed)
#   ./build.sh dmg        Developer ID signed, notarised and stapled -> dist/DesktopCats-<version>.dmg
#                         needs: TEAM_ID, NOTARY_PROFILE  (see README.md)
#   ./build.sh appstore   Archive and upload to App Store Connect (or just export with UPLOAD=0)
#                         needs: TEAM_ID; optional BUILD_NUMBER (defaults to a timestamp)
#
# Environment:
#   TEAM_ID         your 10-character Apple Developer team ID
#   NOTARY_PROFILE  keychain profile made once with: xcrun notarytool store-credentials <name> ...
#   BUILD_NUMBER    overrides CURRENT_PROJECT_VERSION (must grow with every App Store upload)
#   UPLOAD=0        appstore mode: export the signed .pkg into dist/ instead of uploading it
set -euo pipefail

cd "$(dirname "$0")"
MODE="${1:-adhoc}"
PROJECT="DesktopCats.xcodeproj"
SCHEME="DesktopCats"
APP="Desktop Cats.app"
BUILD="build"
DIST="dist"
VERSION=$(sed -n 's/.*MARKETING_VERSION = \(.*\);/\1/p' "$PROJECT/project.pbxproj" | head -1)

say() { printf '\n\033[1m==> %s\033[0m\n' "$*"; }
die() { printf '\033[31merror:\033[0m %s\n' "$*" >&2; exit 1; }
need() { [ -n "${!1:-}" ] || die "$1 is not set. $2"; }
# runs a command quietly; on failure shows the errors and where the full log is
run() {
    local log="$BUILD/last.log"
    if ! "$@" > "$log" 2>&1; then
        grep -E "error:|Error" "$log" | head -20 >&2
        die "failed - full log: $log"
    fi
    grep -E "warning: " "$log" | grep -v "Metadata extraction skipped" | sort -u | head -20 || true
}

command -v xcodebuild >/dev/null || die "Xcode is not installed (xcodebuild not found)."
mkdir -p "$BUILD" "$DIST"

signed_archive() {   # $1 = archive path; extra build settings follow
    local archive="$1"; shift
    need TEAM_ID "Find it at https://developer.apple.com/account (Membership details)."
    say "Archiving (team $TEAM_ID)"
    rm -rf "$archive"
    run xcodebuild -project "$PROJECT" -scheme "$SCHEME" -configuration Release \
        -archivePath "$archive" -destination 'generic/platform=macOS' \
        -allowProvisioningUpdates \
        DEVELOPMENT_TEAM="$TEAM_ID" CODE_SIGN_STYLE=Automatic CODE_SIGN_IDENTITY="Apple Development" \
        "$@" archive
}

export_archive() {   # $1 = archive, $2 = method, $3 = destination (export|upload), $4 = output dir
    local plist="$BUILD/ExportOptions-$2.plist"
    cat > "$plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>method</key><string>$2</string>
    <key>destination</key><string>$3</string>
    <key>teamID</key><string>$TEAM_ID</string>
    <key>signingStyle</key><string>automatic</string>
</dict>
</plist>
EOF
    rm -rf "$4"
    run xcodebuild -exportArchive -archivePath "$1" -exportOptionsPlist "$plist" -exportPath "$4" \
        -allowProvisioningUpdates
}

case "$MODE" in
# -----------------------------------------------------------------------------------------------
adhoc|friends|"")
    say "Building Desktop Cats $VERSION (Release, ad-hoc signed)"
    run xcodebuild -project "$PROJECT" -scheme "$SCHEME" -configuration Release \
        -derivedDataPath "$BUILD/dd" -destination 'generic/platform=macOS' \
        CODE_SIGN_INJECT_BASE_ENTITLEMENTS=NO build
    SRC="$BUILD/dd/Build/Products/Release/$APP"
    [ -d "$SRC" ] || die "build failed"
    rm -rf "$DIST/$APP"
    ditto "$SRC" "$DIST/$APP"
    ZIP="$DIST/DesktopCats-$VERSION.zip"
    rm -f "$ZIP"
    ditto -c -k --keepParent "$DIST/$APP" "$ZIP"
    say "Done"
    echo "  App: $DIST/$APP"
    echo "  Zip: $ZIP"
    echo
    echo "  Friends who get the zip: unzip, move to Applications, then the first time open it via"
    echo "  System Settings > Privacy & Security > 'Open Anyway' (the app isn't notarised)."
    echo "  For a no-warnings download use ./build.sh dmg."
    ;;
# -----------------------------------------------------------------------------------------------
dmg|developer-id)
    need NOTARY_PROFILE "Create it once: xcrun notarytool store-credentials desktopcats --apple-id <id> --team-id <team> --password <app-specific password>"
    ARCHIVE="$BUILD/DesktopCats-devid.xcarchive"
    signed_archive "$ARCHIVE"
    say "Exporting with Developer ID"
    OUT="$BUILD/export-devid"
    export_archive "$ARCHIVE" developer-id export "$OUT"
    [ -d "$OUT/$APP" ] || die "export failed (is a 'Developer ID Application' certificate in your keychain / Xcode account?)"

    say "Making the disk image"
    STAGE="$BUILD/dmg-stage"
    rm -rf "$STAGE"; mkdir -p "$STAGE"
    ditto "$OUT/$APP" "$STAGE/$APP"
    ln -s /Applications "$STAGE/Applications"
    DMG="$DIST/DesktopCats-$VERSION.dmg"
    rm -f "$DMG"
    hdiutil create -volname "Desktop Cats" -srcfolder "$STAGE" -ov -format UDZO "$DMG" >/dev/null
    IDENTITY=$(security find-identity -v -p codesigning | sed -n "s/.*\"\(Developer ID Application:.*($TEAM_ID)\)\"/\1/p" | head -1)
    [ -n "$IDENTITY" ] || die "no 'Developer ID Application' certificate for team $TEAM_ID in the keychain"
    codesign --sign "$IDENTITY" --timestamp "$DMG"

    say "Notarising (this usually takes a few minutes)"
    xcrun notarytool submit "$DMG" --keychain-profile "$NOTARY_PROFILE" --wait
    xcrun stapler staple "$DMG"
    spctl -a -t open --context context:primary-signature -v "$DMG" || true
    say "Done"
    echo "  $DMG  (signed, notarised and stapled - opens without warnings on any Mac with macOS 13+)"
    ;;
# -----------------------------------------------------------------------------------------------
appstore|mas)
    BUILD_NUMBER="${BUILD_NUMBER:-$(date +%Y%m%d%H%M)}"
    ARCHIVE="$BUILD/DesktopCats-appstore.xcarchive"
    signed_archive "$ARCHIVE" CURRENT_PROJECT_VERSION="$BUILD_NUMBER"
    if [ "${UPLOAD:-1}" = "0" ]; then
        say "Exporting for the App Store (version $VERSION, build $BUILD_NUMBER)"
        export_archive "$ARCHIVE" app-store-connect export "$BUILD/export-appstore"
        ls "$BUILD/export-appstore"/*.pkg >/dev/null 2>&1 || die "export failed"
        cp "$BUILD/export-appstore"/*.pkg "$DIST/"
        say "Done: $(ls "$DIST"/*.pkg)  (upload it with the Transporter app)"
    else
        say "Uploading to App Store Connect (version $VERSION, build $BUILD_NUMBER)"
        export_archive "$ARCHIVE" app-store-connect upload "$BUILD/export-appstore"
        say "Uploaded. It shows up in App Store Connect > TestFlight after processing (10-30 min)."
    fi
    ;;
# -----------------------------------------------------------------------------------------------
clean)
    rm -rf "$BUILD" "$DIST"
    echo "removed $BUILD/ and $DIST/"
    ;;
*)
    sed -n '2,16p' "$0" | sed 's/^# \{0,1\}//'
    exit 1
    ;;
esac
