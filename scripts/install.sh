#!/bin/bash
# Builds Pasteit.app, signs it, installs it in ~/Applications and starts it, replacing any Pasteit that's running.
#   Usage: scripts/install.sh [--build-only]    (--build-only leaves out/Pasteit.app and installs nothing)
#
# macOS ties Pasteit's Accessibility permission (which lets it press ⌘V for you) to its code signature, so every build is
# signed with the same local certificate and the permission survives rebuilds. The first run makes that certificate, in a
# keychain of its own (~/Library/Keychains/pasteit-signing.keychain-db), and asks macOS to trust it for signing code, which
# takes your password once.
set -euo pipefail
cd "$(dirname "$0")/.."

name="Pasteit Local Signing"
keychain="$HOME/Library/Keychains/pasteit-signing.keychain-db"
password="pasteit"
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

# The signing identity, made on the first run; a keychain left without one (a first run cut short) is made again.
if ! security find-identity -p codesigning "$keychain" 2>/dev/null | grep -F "$name" >/dev/null; then
    security delete-keychain "$keychain" 2>/dev/null || true
    printf '[req]\ndistinguished_name=dn\nprompt=no\n[dn]\nCN=%s\n[ext]\nbasicConstraints=critical,CA:false\nkeyUsage=critical,digitalSignature\nextendedKeyUsage=critical,codeSigning\n' \
        "$name" >"$tmp/cert.cnf"
    /usr/bin/openssl req -x509 -newkey rsa:2048 -nodes -days 3650 -config "$tmp/cert.cnf" -extensions ext \
        -keyout "$tmp/key.pem" -out "$tmp/cert.pem" 2>/dev/null
    /usr/bin/openssl pkcs12 -export -inkey "$tmp/key.pem" -in "$tmp/cert.pem" -out "$tmp/id.p12" -passout "pass:$password"
    security create-keychain -p "$password" "$keychain"
    security import "$tmp/id.p12" -k "$keychain" -P "$password" -T /usr/bin/codesign >/dev/null
    security set-key-partition-list -S apple-tool:,apple: -s -k "$password" "$keychain" >/dev/null
fi
security unlock-keychain -p "$password" "$keychain"
if ! security find-identity -v -p codesigning "$keychain" | grep -F "$name" >/dev/null; then
    echo "macOS will now ask for your password once, to trust the local certificate for signing code."
    security find-certificate -c "$name" -p "$keychain" >"$tmp/cert.pem"
    security add-trusted-cert -r trustRoot -p codeSign "$tmp/cert.pem"
fi

swift build -c release
app="$tmp/Pasteit.app"
mkdir -p "$app/Contents/MacOS"
cp "$(swift build -c release --show-bin-path)/Pasteit" "$app/Contents/MacOS/Pasteit"
cp Sources/Pasteit/Info.plist "$app/Contents/Info.plist"
mkdir -p "$app/Contents/Resources"
cp Sources/Pasteit/AppIcon.icns "$app/Contents/Resources/AppIcon.icns"
# codesign only looks in keychains on the search list, so this one goes on it for the signing and comes off again (left on,
# other apps could ask for its password). The trap puts the list back even if signing fails.
searchList=()
while IFS= read -r line; do
    line="${line#"${line%%[![:space:]]*}"}"
    line="${line#\"}"
    searchList+=("${line%\"}")
done < <(security list-keychains -d user)
trap 'security list-keychains -d user -s "${searchList[@]}"; rm -rf "$tmp"' EXIT
security list-keychains -d user -s "$keychain" "${searchList[@]}"
security unlock-keychain -p "$password" "$keychain" # right before signing: it locks itself after 5 idle minutes or on sleep
codesign --force --sign "$name" --keychain "$keychain" "$app"
security list-keychains -d user -s "${searchList[@]}"
trap 'rm -rf "$tmp"' EXIT

if [ "${1:-}" = "--build-only" ]; then
    rm -rf out/Pasteit.app
    mkdir -p out
    ditto "$app" out/Pasteit.app
    echo "Built and signed out/Pasteit.app (not installed, not started)."
    exit 0
fi

pkill -x Pasteit || true
while pgrep -x Pasteit >/dev/null; do sleep 0.1; done
mkdir -p "$HOME/Applications"
rm -rf "$HOME/Applications/Pasteit.app"
ditto "$app" "$HOME/Applications/Pasteit.app"
# Finder and the Dock remember an app's icon by where it is: telling macOS this is a new copy makes them look again (an app that
# was installed before it had a logo would otherwise keep the blank one until a restart).
touch "$HOME/Applications/Pasteit.app"
lsregister=/System/Library/Frameworks/CoreServices.framework/Versions/A/Frameworks/LaunchServices.framework/Versions/A/Support/lsregister
[ -x "$lsregister" ] && "$lsregister" -f "$HOME/Applications/Pasteit.app" || true
open "$HOME/Applications/Pasteit.app"
echo "Pasteit.app is installed in ~/Applications and running."
echo "First time: its settings open. Turn on Pasteit in System Settings › Privacy & Security › Accessibility so it can paste for you."
