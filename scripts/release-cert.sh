#!/bin/bash
# The certificate every free (GitHub) release of Pasteit is signed with.
#
# macOS ties the permissions people give Pasteit (Accessibility, Input Monitoring, Screen Recording) to the certificate that signed
# it. Sign every release with this same one and an update keeps them; sign one with another and everyone has to give them again.
# So: make it once, keep the backup this writes somewhere safe and private (a password manager, never this repository), and put the
# backup back on any other Mac that makes releases. It needs no Apple account and no password of your Mac.
#
#   scripts/release-cert.sh make BACKUP.p12      makes the certificate (good for 20 years) in a keychain of its own and writes a
#                                                password-protected backup of it to BACKUP.p12
#   scripts/release-cert.sh restore BACKUP.p12   puts a backup into that keychain on this Mac
#   scripts/release-cert.sh show                 prints the certificate's SHA-256 fingerprint (the README can publish it)
#
# The password is asked for, or taken from PASTEIT_RELEASE_PASSWORD when that is set.
#
# FREE=1 scripts/release.sh signs with it.
set -euo pipefail
cd "$(dirname "$0")/.."

name="Pasteit Release"
keychain="$HOME/Library/Keychains/pasteit-release.keychain-db"
repo="$(pwd -P)"

have_identity() { security find-identity -p codesigning "$keychain" 2>/dev/null | grep -F "\"$name\"" >/dev/null; }

# The backup is the key itself: it must never land inside the repository, where a commit could publish it.
outside_repo() {
    local dir
    dir="$(cd "$(dirname "$1")" 2>/dev/null && pwd -P)" || { echo "The folder for $1 does not exist." >&2; exit 1; }
    case "$dir/" in
        "$repo"/*) echo "Keep the backup outside the repository (it is the signing key): $1" >&2; exit 1 ;;
    esac
}

ask_password() {
    local first second
    # Given in PASTEIT_RELEASE_PASSWORD (a script that keeps it in the login keychain, say), nothing is asked.
    if [ -n "${PASTEIT_RELEASE_PASSWORD:-}" ]; then
        password="$PASTEIT_RELEASE_PASSWORD"
        [ ${#password} -ge 8 ] || { echo "PASTEIT_RELEASE_PASSWORD needs at least 8 characters." >&2; exit 1; }
        return
    fi
    read -r -s -p "$1: " first; echo >&2
    if [ "${2:-}" = twice ]; then
        read -r -s -p "Once more: " second; echo >&2
        [ "$first" = "$second" ] || { echo "The two did not match." >&2; exit 1; }
    fi
    [ ${#first} -ge 8 ] || { echo "Use at least 8 characters." >&2; exit 1; }
    password="$first"
}

# The keychain holds only this certificate and has the backup's password, so one password opens both.
store() {
    local p12="$1"
    security delete-keychain "$keychain" 2>/dev/null || true
    security create-keychain -p "$password" "$keychain"
    security set-keychain-settings -lut 3600 "$keychain" # locks itself after an hour unused
    security import "$p12" -k "$keychain" -P "$password" -T /usr/bin/codesign >/dev/null
    security set-key-partition-list -S apple-tool:,apple: -s -k "$password" "$keychain" >/dev/null
    have_identity || { echo "The certificate did not go into the keychain." >&2; exit 1; }
}

case "${1:-}" in
make)
    backup="${2:?Say where to write the backup, outside this folder: scripts/release-cert.sh make ~/Documents/pasteit-release.p12}"
    outside_repo "$backup"
    if have_identity; then
        echo "There is already a \"$name\" certificate on this Mac. Releases must keep using it; to replace it on purpose, delete $keychain first." >&2
        exit 1
    fi
    [ ! -e "$backup" ] || { echo "$backup already exists; choose another name." >&2; exit 1; }
    ask_password "A password for the certificate and its backup" twice
    tmp=$(mktemp -d)
    trap 'rm -rf "$tmp"' EXIT
    printf '[req]\ndistinguished_name=dn\nprompt=no\n[dn]\nCN=%s\n[ext]\nbasicConstraints=critical,CA:false\nkeyUsage=critical,digitalSignature\nextendedKeyUsage=critical,codeSigning\n' \
        "$name" >"$tmp/cert.cnf"
    # macOS's own openssl: its backup format is the one `security import` reads.
    /usr/bin/openssl req -x509 -newkey rsa:3072 -nodes -days 7300 -config "$tmp/cert.cnf" -extensions ext \
        -keyout "$tmp/key.pem" -out "$tmp/cert.pem" 2>/dev/null
    /usr/bin/openssl pkcs12 -export -inkey "$tmp/key.pem" -in "$tmp/cert.pem" -out "$tmp/id.p12" -passout "pass:$password"
    store "$tmp/id.p12"
    install -m 600 "$tmp/id.p12" "$backup"
    echo "Made the \"$name\" certificate and wrote its backup to $backup."
    echo "Keep that file and its password safe and private: losing them means people re-give permissions after the next update."
    "$0" show
    ;;
restore)
    backup="${2:?Say which backup to restore: scripts/release-cert.sh restore ~/Documents/pasteit-release.p12}"
    [ -f "$backup" ] || { echo "There is no file $backup." >&2; exit 1; }
    ask_password "The backup's password"
    store "$backup"
    echo "Restored the \"$name\" certificate on this Mac."
    "$0" show
    ;;
show)
    have_identity || { echo "There is no \"$name\" certificate on this Mac: scripts/release-cert.sh make (or restore) first." >&2; exit 1; }
    security find-certificate -c "$name" -p "$keychain" | /usr/bin/openssl x509 -noout -fingerprint -sha256 | sed 's/^.*Fingerprint=/SHA-256 of the "Pasteit Release" certificate: /'
    ;;
*)
    sed -n '2,15p' "$0" | sed 's/^# \{0,1\}//'
    exit 1
    ;;
esac
