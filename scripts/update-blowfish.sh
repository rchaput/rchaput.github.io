#!/bin/sh
#
# Update the Blowfish theme, check the Hugo versions supported by the theme,
# and suggests to update the version used in the CI/CD workflow.
#
# Changes are left in the working directory: nothing is staged nor committed.
#
# Usage: make update-blowfish
#
# Note: this must work on both Linux and macOS (BSD). Please only use POSIX
# features, e.g., no Bash syntax, no `sed -i`, no `sed -r`, no `grep -P`.

set -eu
cd "$(dirname "$0")/.."

BLOWFISH=themes/blowfish
WORKFLOW=.github/workflows/main.yml
# The file read by Hugo itself to check the compatibility
# (the version in the theme's Readme is not always up-to-date).
THEME_CONFIG="$BLOWFISH/config.toml"

warn() { echo "WARNING: $*"; }
die() { echo "ERROR: $*" >&2; exit 1; }

# Ask a yes/no question; anything other than "y" or "yes" means no.
confirm() {
  printf '%s [y/N] ' "$1"
  answer=""
  read -r answer || echo
  case "$answer" in
    [yY] | [yY][eE][sS]) return 0 ;;
    *) return 1 ;;
  esac
}

theme_version() { git -C "$BLOWFISH" describe --tags --always; }

# Get the `min` or `max` Hugo version supported by the theme.
supported_version() {
  sed -n "s/^[[:space:]]*$1[[:space:]]*=[[:space:]]*[\"']\([0-9.]*\)[\"'].*/\1/p" "$THEME_CONFIG" | head -n 1
}

# Convert a version (X.Y.Z) to an integer, so that versions can be compared.
# (in a subshell, to avoid changing IFS for the rest of the script)
version_to_int() (
  IFS=.
  # shellcheck disable=SC2086 # we want to split the version into $1, $2, $3
  set -- $1
  echo $(( $1 * 1000000 + ${2:-0} * 1000 + ${3:-0} ))
)


######################
# 1. Update the theme
######################
echo "==> Updating Blowfish"
old_commit=$(git -C "$BLOWFISH" rev-parse HEAD)
old_version=$(theme_version)
# `npm install` may rewrite the theme's package-lock.json, which would then prevent
# git from merging the new version: discard these (generated) changes.
git -C "$BLOWFISH" checkout --quiet -- package-lock.json
# (quiet, because the list of changed files is very long and hides our own messages)
git submodule --quiet update --remote --merge -- "$BLOWFISH"
if [ "$old_commit" = "$(git -C "$BLOWFISH" rev-parse HEAD)" ]; then
  echo "Already up-to-date ($old_version)"
else
  echo "Updated: $old_version -> $(theme_version)"
fi

#################################
# 2. Update the npm dependencies
#################################
echo
echo "==> Checking npm dependencies"
if git -C "$BLOWFISH" diff --quiet "$old_commit" HEAD -- package.json package-lock.json; then
  echo "Blowfish's dependencies have not changed."
else
  echo "Blowfish's dependencies have changed."
fi
if confirm "Run npm install?"; then
  make install-blowfish-deps || warn "npm install failed; retry with: make install-blowfish-deps"
fi

##############################################################################
# 3. Compare the Hugo versions (supported by the theme / used in the workflow)
##############################################################################
echo
echo "==> Checking Hugo version"
min=$(supported_version min)
max=$(supported_version max)
current=$(sed -n "s/^[[:space:]]*hugo-version:[[:space:]]*[\"']\{0,1\}\([0-9][0-9.]*\).*/\1/p" "$WORKFLOW" | head -n 1)
if [ -z "$min" ] || [ -z "$max" ]; then
  die "could not find the supported Hugo versions in $THEME_CONFIG"
fi
if [ -z "$current" ]; then
  die "could not find the current Hugo version in $WORKFLOW"
fi

echo "Supported by Blowfish: $min to $max"
echo "Used in the workflow:  $current"
if [ "$(version_to_int "$current")" -ge "$(version_to_int "$min")" ] &&
   [ "$(version_to_int "$current")" -le "$(version_to_int "$max")" ]; then
  echo "OK"
else
  warn "Hugo $current is not supported by this version of Blowfish!"
fi

#########################
# 4. Update the workflow
#########################
if confirm "Use Hugo $max in $WORKFLOW?"; then
  # Use a temporary file, because `sed -i` differs between Linux and macOS
  sed "s/^\([[:space:]]*hugo-version:[[:space:]]*[\"']\{0,1\}\)[0-9][0-9.]*/\1$max/" "$WORKFLOW" > "$WORKFLOW.tmp"
  cat "$WORKFLOW.tmp" > "$WORKFLOW"
  rm "$WORKFLOW.tmp"
  git --no-pager diff -- "$WORKFLOW"
  echo "Workflow updated (not committed). Remember to also update your local Hugo if necessary."
fi
