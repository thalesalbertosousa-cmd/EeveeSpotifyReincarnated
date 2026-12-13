#!/bin/bash
# Read only the main executable and Info.plist. Never sign or alter the IPA.
set -euo pipefail
ipa=${1:?Pass the path to the Spotify IPA}
root="$HOME/Desktop/Spotify"
mkdir -p "$root"
out=$(mktemp -d "$root/platform.XXXXXX")
unzip -p "$ipa" Payload/Spotify.app/Info.plist > "$out/Info.plist"
exe=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleExecutable' "$out/Info.plist")
[[ $exe =~ ^[a-zA-Z0-9._-]+$ ]] || exit 1
unzip -p "$ipa" "Payload/Spotify.app/$exe" > "$out/executable"
xcrun vtool -show-build "$out/executable" | tee "$out/platform.txt"
echo "Relatório em $out/platform.txt"
if grep -Eq 'platform[[:space:]]+IOSSIMULATOR([[:space:]]|$)' "$out/platform.txt"; then
    echo "Executável para simulador detectado. Confira também os frameworks e extensões."
else
    echo "Plataforma IOSSIMULATOR não confirmada."
    exit 2
fi
