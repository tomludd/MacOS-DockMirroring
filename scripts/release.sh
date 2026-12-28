#!/bin/zsh
# Lager en ny utgivelse av Dock Everywhere:
#   1. sjekker at appen bygger, pusher main og en tagg v<versjon>
#   2. lager en GitHub-release med endringene siden forrige tagg
#   3. oppdaterer Homebrew-formelen i tomludd/homebrew-tap (url og sha256) og pusher den
#
#   ./scripts/release.sh 1.0.1
#   DRY_RUN=1 ./scripts/release.sh 1.0.1    viser hva som ville skjedd, uten å endre noe
#
# Krever `gh` innlogget på github.com og en ren arbeidskatalog på main. Tap-repoet ligger i
# TAP_DIR (standard: ../homebrew-tap ved siden av dette repoet) og klones dit hvis det mangler.
set -euo pipefail
cd "$(dirname "$0")/.."

export GH_HOST=github.com
REPO="tomludd/MacOS-DockMirroring"
TAP_REPO="tomludd/homebrew-tap"
FORMULA="Formula/dock-everywhere.rb"
TAP_DIR="${TAP_DIR:-${PWD:h}/homebrew-tap}"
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

PREVIOUS="$(git describe --tags --abbrev=0 2>/dev/null || true)"
CHANGES="$(git log --no-merges --format='- %s' ${PREVIOUS:+$PREVIOUS..}HEAD)"
[[ -n "$CHANGES" ]] || fail "Ingen nye commits siden $PREVIOUS."
NOTES="## Changes

$CHANGES

## Install or upgrade

\`\`\`bash
brew install tomludd/tap/dock-everywhere   # first time
brew upgrade dock-everywhere               # later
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

echo "Oppdaterer formelen i $TAP_REPO …"
if [[ ! -d "$TAP_DIR/.git" ]]; then
  run gh repo clone "$TAP_REPO" "$TAP_DIR"
fi
if [[ "$DRY_RUN" == "1" ]]; then
  echo "(ville satt) url \"$TARBALL\" og sha256 \"$SHA\" i $TAP_DIR/$FORMULA"
else
  git -C "$TAP_DIR" pull -q --ff-only
  URL="$TARBALL" SHA="$SHA" perl -pi -e 's{^  url ".*"}{  url "$ENV{URL}"}; s{^  sha256 ".*"}{  sha256 "$ENV{SHA}"}' \
    "$TAP_DIR/$FORMULA"
  git -C "$TAP_DIR" commit -q -am "dock-everywhere $VERSION"
  git -C "$TAP_DIR" push -q
fi

echo "Ferdig: https://github.com/$REPO/releases/tag/$TAG"
echo "Installer med: brew install tomludd/tap/dock-everywhere"
