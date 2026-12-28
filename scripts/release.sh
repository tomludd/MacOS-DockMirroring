#!/bin/zsh
# Lager en ny utgivelse av Dock Everywhere:
#   1. sjekker at appen bygger, pusher main og en tagg v<versjon>
#   2. lager en GitHub-release med endringene siden forrige tagg
#   3. peker Homebrew-formelen i Formula/ (dette repoet er sin egen tap) på den nye taggen,
#      committer det og pusher main igjen
#
#   ./scripts/release.sh 1.0.1
#   DRY_RUN=1 ./scripts/release.sh 1.0.1    viser hva som ville skjedd, uten å endre noe
#
# Krever `gh` innlogget på github.com og en ren arbeidskatalog på main.
set -euo pipefail
cd "$(dirname "$0")/.."

export GH_HOST=github.com
REPO="tomludd/MacOS-DockMirroring"
FORMULA="Formula/dock-everywhere.rb"
DRY_RUN="${DRY_RUN:-0}"

VERSION="${1:-}"
if [[ ! "$VERSION" =~ '^[0-9]+\.[0-9]+\.[0-9]+$' ]]; then
  echo "Bruk: $0 <versjon>, for eksempel 1.0.1" >&2
  exit 1
fi
TAG="v$VERSION"

fail() { echo "$1" >&2; exit 1; }
run() {
  if [[ "$DRY_RUN" == "1" ]]; then echo "(ville kjørt) $*"; else "$@"; fi
}

[[ "$(git branch --show-current)" == "main" ]] || fail "Stå på main."
[[ -z "$(git status --porcelain)" ]] || fail "Arbeidskatalogen har endringer som ikke er committet."
git fetch -q origin main --tags
git merge-base --is-ancestor origin/main HEAD || fail "main er bak origin/main; hent endringene først."
git rev-parse -q --verify "refs/tags/$TAG" >/dev/null && fail "$TAG finnes allerede."

echo "Sjekker at appen bygger …"
swift build -c release >/dev/null || fail "Bygging feilet."

# Formeloppdateringen fra forrige utgivelse kommer etter taggen, så commits som bare endrer
# Formula/ regnes ikke som endringer.
PREVIOUS="$(git describe --tags --abbrev=0 2>/dev/null || true)"
CHANGES="$(git log --no-merges --format='- %s' ${PREVIOUS:+$PREVIOUS..}HEAD -- . ':(exclude)Formula')"
[[ -n "$CHANGES" ]] || fail "Ingen nye commits siden $PREVIOUS."
NOTES="## Changes

$CHANGES

## Install or upgrade

\`\`\`bash
# First time
brew tap tomludd/dock https://github.com/$REPO
brew install tomludd/dock/dock-everywhere

# Later
brew upgrade dock-everywhere
\`\`\`"

echo "Publiserer $TAG …"
run git push -q origin main
run git tag -a "$TAG" -m "Dock Everywhere $VERSION"
run git push -q origin "$TAG"
run gh release create "$TAG" --repo "$REPO" --title "Dock Everywhere $VERSION" --notes "$NOTES" --verify-tag

TARBALL="https://github.com/$REPO/archive/refs/tags/$TAG.tar.gz"
if [[ "$DRY_RUN" == "1" ]]; then
  SHA="<sha256 av $TARBALL>"
else
  SHA="$(curl -fsSL "$TARBALL" | shasum -a 256 | cut -d' ' -f1)"
fi

echo "Oppdaterer $FORMULA …"
if [[ "$DRY_RUN" == "1" ]]; then
  echo "(ville satt) url \"$TARBALL\" og sha256 \"$SHA\" i $FORMULA"
else
  URL="$TARBALL" SHA="$SHA" perl -pi -e 's{^  url ".*"}{  url "$ENV{URL}"}; s{^  sha256 ".*"}{  sha256 "$ENV{SHA}"}' "$FORMULA"
fi
run git commit -q -m "Point the Homebrew formula at the $TAG release" -- "$FORMULA"
run git push -q origin main

echo "Ferdig: https://github.com/$REPO/releases/tag/$TAG"
echo "Installer med: brew tap tomludd/dock https://github.com/$REPO && brew install tomludd/dock/dock-everywhere"
