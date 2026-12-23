#!/bin/zsh
# Bygger MacDockEverywhere.app i ./build
#
# Signering (Tilgjengelighet/Skjermopptak er knyttet til signaturen):
#   ./scripts/build.sh                         ad-hoc. Sikrest, men macOS spør om tillatelsene på nytt etter hver bygging.
#   SIGN_IDENTITY="Apple Development: …" ./scripts/build.sh
#                                              signer med eget sertifikat. Tillatelsene beholdes og er knyttet til sertifikatet.
#   KEEP_PERMISSIONS=1 ./scripts/build.sh      ad-hoc med fast identifikator. Tillatelsene beholdes, men ethvert program
#                                              signert med samme identifikator arver dem. Kun for egen utvikling.
set -euo pipefail
cd "$(dirname "$0")/.."

BUNDLE_ID="no.kihlstrom.MacDockEverywhere"
APP="build/MacDockEverywhere.app"

# Homebrew bygger i sin egen sandkasse og setter SWIFT_BUILD_FLAGS=--disable-sandbox.
SWIFT_FLAGS=(-c release ${=SWIFT_BUILD_FLAGS:-})

# zsh avbryter ikke på en feilende rørledning her selv med `set -e`, så sjekk eksplisitt.
if ! swift build "${SWIFT_FLAGS[@]}" 2>&1 | { grep -v '^\[' || true; }; then
  echo "Bygging feilet" >&2
  exit 1
fi
BIN="$(swift build "${SWIFT_FLAGS[@]}" --show-bin-path)/MacDockEverywhere"

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/MacDockEverywhere"
cp Resources/Info.plist "$APP/Contents/Info.plist"
# Utgivelser (Homebrew-formelen) setter versjonen fra taggen.
if [[ -n "${APP_VERSION:-}" ]]; then
  plutil -replace CFBundleShortVersionString -string "$APP_VERSION" "$APP/Contents/Info.plist"
  plutil -replace CFBundleVersion -string "$APP_VERSION" "$APP/Contents/Info.plist"
fi

if [[ -n "${SIGN_IDENTITY:-}" ]]; then
  codesign --force --sign "$SIGN_IDENTITY" --identifier "$BUNDLE_ID" --options runtime "$APP"
elif [[ "${KEEP_PERMISSIONS:-0}" == "1" ]]; then
  codesign --force --sign - --identifier "$BUNDLE_ID" \
    --requirements "=designated => identifier \"$BUNDLE_ID\"" "$APP"
else
  codesign --force --sign - --identifier "$BUNDLE_ID" "$APP"
fi

echo "Ferdig: $APP"
