#!/bin/bash
# Builds Pasteit.app the way a buyer's Mac will accept it: one app for Apple silicon and Intel, signed with a Developer ID and
# the hardened runtime, notarized by Apple and stapled, then put in Pasteit.dmg next to a shortcut to Applications to drag it
# onto. install.sh is for this Mac only (its certificate is made here and no other Mac trusts it); this is the one to sell
# from. It never starts Pasteit: that would begin recording this Mac's clipboard.
#
# Needs, once:
#   1. A "Developer ID Application" certificate in your login keychain (Apple Developer Program).
#   2. A notarytool profile:  xcrun notarytool store-credentials pasteit-notary --apple-id YOU@EXAMPLE.COM --team-id TEAMID
#      (it asks for an app-specific password, made at account.apple.com › Sign-In and Security).
#
# Usage: DEVELOPER_ID="Developer ID Application: Your Name (TEAMID)" NOTARY_PROFILE=pasteit-notary scripts/release.sh
#        DRY_RUN=1 scripts/release.sh   the same app and disk image, signed ad hoc and not notarized (no account needed)
#        FREE=1 scripts/release.sh      for a free GitHub release without Apple's paid account: signed with the "Pasteit Release"
#                                       certificate (scripts/release-cert.sh), not notarized, so people open it the first time with
#                                       System Settings › Privacy & Security › Open Anyway. Every release is signed with that same
#                                       certificate, so the permissions people gave Pasteit survive an update. Gives
#                                       dist/Pasteit-VERSION.dmg, the same as dist/Pasteit.dmg (for a download link that is
#                                       always the newest), and their SHA-256 in dist/Pasteit-VERSION.dmg.sha256.
# Result in dist/: Pasteit.app and Pasteit.dmg. The version and build are Info.plist's.
set -euo pipefail
cd "$(dirname "$0")/.."

dry="${DRY_RUN:-}"
free="${FREE:-}"
releaseKeychain="$HOME/Library/Keychains/pasteit-release.keychain-db"
releaseName="Pasteit Release"
if [ -n "$free" ]; then
    if ! security find-identity -p codesigning "$releaseKeychain" 2>/dev/null | grep -F "\"$releaseName\"" >/dev/null; then
        echo "There is no \"$releaseName\" certificate on this Mac: run scripts/release-cert.sh make (or restore) first." >&2
        exit 1
    fi
elif [ -z "$dry" ]; then
    : "${DEVELOPER_ID:?Set DEVELOPER_ID to your \"Developer ID Application: Name (TEAMID)\" identity, or DRY_RUN=1}"
    : "${NOTARY_PROFILE:?Set NOTARY_PROFILE to a notarytool keychain profile (xcrun notarytool store-credentials), or DRY_RUN=1}"
    if ! security find-identity -v -p codesigning | grep -F "$DEVELOPER_ID" >/dev/null; then
        echo "There is no signing identity \"$DEVELOPER_ID\" in the keychain." >&2
        exit 1
    fi
fi
plist=Sources/Pasteit/Info.plist
version=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$plist")
build=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "$plist")
out=dist
app="$out/Pasteit.app"
dmg="$out/Pasteit.dmg"
rm -rf "$out"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"

# One executable for both kinds of Mac.
for arch in arm64 x86_64; do
    swift build -c release --triple "$arch-apple-macosx14.0"
    cp "$(swift build -c release --triple "$arch-apple-macosx14.0" --show-bin-path)/Pasteit" "$out/Pasteit-$arch"
done
lipo -create "$out/Pasteit-arm64" "$out/Pasteit-x86_64" -output "$app/Contents/MacOS/Pasteit"
rm "$out/Pasteit-arm64" "$out/Pasteit-x86_64"
cp "$plist" "$app/Contents/Info.plist"
cp Sources/Pasteit/AppIcon.icns "$app/Contents/Resources/AppIcon.icns"
lipo -info "$app/Contents/MacOS/Pasteit"

# The writable disk while it is mounted (empty otherwise). However the script ends, even stopped with Ctrl-C, it is unmounted:
# a disk left in dist/ would be deleted from inside by the next run's cleanup.
disk_mounted=""
cleanup_disk() {
    if [ -n "$disk_mounted" ]; then
        local mount="$disk_mounted"
        disk_mounted=""
        detach_disk "$mount"
    fi
}
trap cleanup_disk EXIT
trap 'exit 130' INT TERM # leaving through exit runs the EXIT trap above

detach_disk() {
    local tries=0
    until hdiutil detach "$1" -quiet 2>/dev/null; do # Spotlight may hold a new disk for a moment
        tries=$((tries + 1))
        if [ "$tries" -ge 10 ]; then
            hdiutil detach "$1" -force -quiet
            break
        fi
        sleep 1
    done
}

# The disk image holds exactly two things: Pasteit and a shortcut to Applications to drag it onto, side by side in a window
# laid out as an installer. Nothing else is on it (no background picture, no disk icon, no log folder), so even a Mac that shows
# hidden files sees only those two. The layout is the .DS_Store Finder writes, which Finder never shows. The disk is made writable
# first, mounted where Finder sees it so Finder can lay out its window, then compressed into the final image. Finder asks once
# for permission to be controlled.
make_dmg() {
    # The writable disk is made in a fixed folder of its own: Finder's layout can record where the disk image file was, and a path
    # inside this project would carry the builder's user name into every download.
    local stage="$out/dmg" rwDir=/tmp/pasteit-dmg rw=/tmp/pasteit-dmg/Pasteit.dmg mount volume
    rm -rf "$stage" "$dmg" "$rwDir"
    mkdir -p "$rwDir"
    if [ -e /Volumes/Pasteit ]; then
        echo "A disk named Pasteit is mounted: eject it first (Finder would lay out that one's window)." >&2
        exit 1
    fi
    mkdir -p "$stage"
    ditto "$app" "$stage/Pasteit.app"
    ln -s /Applications "$stage/Applications"
    # Room for the .DS_Store Finder writes: the files plus a few megabytes.
    hdiutil create -volname Pasteit -srcfolder "$stage" -fs HFS+ -size "$(($(du -sm "$stage" | cut -f1) + 8))m" -ov -format UDRW "$rw" >/dev/null
    mount=$(hdiutil attach "$rw" -noverify -noautoopen | awk -F'\t' '/\/Volumes\// { print $NF; exit }')
    [ -n "$mount" ] || { echo "The disk image did not mount." >&2; exit 1; }
    disk_mounted="$mount"
    volume=$(basename "$mount")
    # The window: no toolbar or status bar, big icons, Pasteit on the left and Applications on the right. The window keeps the
    # system's own colour, so it looks right in light and dark mode.
    if ! osascript - "$volume" >/dev/null <<'APPLESCRIPT'
on run argv
    set volumeName to item 1 of argv
    tell application "Finder"
        tell disk volumeName
            open
            set current view of container window to icon view
            set toolbar visible of container window to false
            set statusbar visible of container window to false
            set the bounds of container window to {200, 120, 760, 470}
            set viewOptions to the icon view options of container window
            set arrangement of viewOptions to not arranged
            set icon size of viewOptions to 128
            set text size of viewOptions to 13
            set position of item "Pasteit.app" of container window to {140, 160}
            set position of item "Applications" of container window to {420, 160}
            close
            open
            delay 1
            close
        end tell
    end tell
end run
APPLESCRIPT
    then
        echo "Finder could not lay out the disk's window (allow this app to control Finder in System Settings › Privacy & Security › Automation)." >&2
        exit 1
    fi
    sleep 1 # Finder writes .DS_Store a moment after the window closes
    [ -f "$mount/.DS_Store" ] || { echo "Finder did not save the window's layout." >&2; exit 1; }
    if strings -a "$mount/.DS_Store" | grep -q -F "$HOME"; then
        echo "Finder's layout records a path inside $HOME; not releasing it." >&2
        exit 1
    fi
    rm -rf "$mount/.fseventsd" # a log macOS keeps of a writable disk: nothing a person should see in the window
    cleanup_disk
    hdiutil convert "$rw" -format UDZO -o "$dmg" >/dev/null
    rm -rf "$stage" "$rwDir"
    # Nothing of this Mac's user folder may be inside: the image is checked before it is signed.
    if strings -a "$dmg" | grep -q -F "$HOME"; then
        echo "The disk image holds a path inside $HOME; not releasing it." >&2
        exit 1
    fi
}

# The logo as the icon of Pasteit.dmg itself, as Finder shows the file (it is kept in the file's extended attributes, so it is
# there on this Mac and in a copy made by Finder, but a download from a web page arrives with the generic disk image icon).
# Done last: it does not touch what was signed, notarized and stapled.
# A failure here does not fail the release: the image is finished (signed, notarized, stapled) and its disk and app have the logo.
mark_dmg() {
    swift scripts/seticon.swift Sources/Pasteit/AppIcon.icns "$dmg" ||
        echo "Note: $dmg is ready, but Finder's icon for the file itself could not be set. The disk and the app inside are not affected." >&2
}

# Uploads a file to Apple's notary service and waits; anything but "Accepted" stops the release with Apple's log.
notarize() {
    local result id
    result=$(xcrun notarytool submit "$1" --keychain-profile "$NOTARY_PROFILE" --wait 2>&1) || true
    echo "$result"
    # Here-strings, not "echo | grep -q": under pipefail grep quitting early can make echo die of SIGPIPE on long output, and a
    # submission Apple accepted would be reported as refused.
    id=$(awk '/^ *id:/ { print $2; exit }' <<<"$result")
    if ! grep -q "status: Accepted" <<<"$result"; then
        if [ -n "$id" ]; then xcrun notarytool log "$id" --keychain-profile "$NOTARY_PROFILE" || true; fi
        echo "Apple did not accept $1, so nothing was stapled." >&2
        exit 1
    fi
}

if [ -n "$dry" ]; then
    # The same flags as a release (hardened runtime), with an ad hoc signature in place of a Developer ID.
    codesign --force --options runtime --sign - "$app"
    make_dmg
    codesign --force --sign - "$dmg"
    mark_dmg
    echo "Dry run: $app and $dmg, version $version (build $build), signed ad hoc. Nothing was signed with a Developer ID or notarized."
    exit 0
fi

if [ -n "$free" ]; then
    # codesign only looks in keychains on the search list: the release keychain goes on it for the signing and comes off again,
    # however the script ends.
    searchList=()
    while IFS= read -r line; do
        line="${line#"${line%%[![:space:]]*}"}"
        line="${line#\"}"
        searchList+=("${line%\"}")
    done < <(security list-keychains -d user)
    restore_search_list() { security list-keychains -d user -s "${searchList[@]}"; }
    trap 'cleanup_disk; restore_search_list' EXIT
    if [ -n "${PASTEIT_RELEASE_PASSWORD:-}" ]; then
        security unlock-keychain -p "$PASTEIT_RELEASE_PASSWORD" "$releaseKeychain"
    else
        security unlock-keychain "$releaseKeychain" # asks for the certificate's password
    fi
    security list-keychains -d user -s "$releaseKeychain" "${searchList[@]}"
    # The hardened runtime as in a notarized release; no timestamp, since Apple's timestamp service serves only its own certificates.
    codesign --force --options runtime --timestamp=none --sign "$releaseName" --keychain "$releaseKeychain" "$app"
    codesign --verify --strict --verbose=2 "$app"
    make_dmg
    codesign --force --timestamp=none --sign "$releaseName" --keychain "$releaseKeychain" "$dmg"
    restore_search_list
    mark_dmg
    named="$out/Pasteit-$version.dmg"
    mv "$dmg" "$named"
    # The same image under a name that never changes too: .../releases/latest/download/Pasteit.dmg is then always the newest.
    cp "$named" "$out/Pasteit.dmg"
    (cd "$out" && shasum -a 256 "Pasteit-$version.dmg" "Pasteit.dmg" >"Pasteit-$version.dmg.sha256")
    echo "Free release: $named, version $version (build $build), signed with the \"$releaseName\" certificate, not notarized."
    cat "$out/Pasteit-$version.dmg.sha256"
    exit 0
fi

# Sign with the hardened runtime and a secure timestamp: notarization refuses anything less. Pasteit needs no entitlements:
# Accessibility, Input Monitoring and Screen Recording are permissions the user grants, not entitlements.
codesign --force --options runtime --timestamp --sign "$DEVELOPER_ID" "$app"
codesign --verify --strict --deep --verbose=2 "$app"

# Notarize the app (zipped for the upload), then staple the ticket to it so it opens without a network connection.
ditto -c -k --keepParent "$app" "$out/notarize.zip"
notarize "$out/notarize.zip"
rm "$out/notarize.zip"
xcrun stapler staple "$app"
spctl --assess --type execute --verbose=2 "$app"

# The disk image holds the stapled app, and is itself signed, notarized and stapled.
make_dmg
codesign --force --timestamp --sign "$DEVELOPER_ID" "$dmg"
notarize "$dmg"
xcrun stapler staple "$dmg"
spctl --assess --type open --context context:primary-signature --verbose=2 "$dmg"
mark_dmg

echo "Done: $dmg, version $version (build $build), signed with a Developer ID, notarized and stapled."
