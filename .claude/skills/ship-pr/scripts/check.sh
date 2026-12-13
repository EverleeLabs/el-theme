#!/usr/bin/env bash
# Checks what's committed on this branch, and only that: files are read from
# HEAD with `git show`, so uncommitted and untracked work in the tree can't
# affect the result.
#
#   1. Syntax-checks every PHP file in HEAD with `php -l`.
#   2. Runs PHPCS (WordPress-Extra and PHPCompatibilityWP) and PHPStan on a
#      clean checkout of HEAD, as the Checks workflow does.
#   3. Compares the style.css Version at HEAD with the commit the branch
#      started from.  Only PRs that will be released bump it.
#
# `php -l` uses the local PHP only.  The Checks workflow on the PR also lints
# on every PHP version from the theme's minimum up, and runs
# tests/smoke-test.sh against real WordPress installs.
#
# Usage:  check.sh [base-branch]      (default: main)
# Exit:   0 all clear (notes may be printed), 1 problems printed,
#         2 a tool or this script failed.

set -uo pipefail
export LC_ALL=C

base_branch="${1:-main}"
root="$(git rev-parse --show-toplevel)" || exit 2
cd "$root" || exit 2

fail() { echo "check.sh: $1" >&2; exit 2; }

command -v php >/dev/null || fail "php isn't installed"
git fetch -q origin "$base_branch" || fail "git fetch origin $base_branch failed"
# The merge-base, not the tip of main: once main moves on, comparing against
# its tip would blame the branch for what main changed since.
fork="$(git merge-base HEAD "origin/$base_branch")" || fail "no merge-base with origin/$base_branch"

problems=0
echo "Checking HEAD $(git rev-parse --short HEAD) against $(git rev-parse --short "$fork"), where it branched from origin/$base_branch."
echo

files="$(git ls-tree -r --name-only HEAD | grep -E '\.php$')" || fail "no PHP files in HEAD"
count=0
errors=""
while IFS= read -r f; do
  count=$((count + 1))
  out="$(git show "HEAD:$f" | php -l 2>&1)"
  if [ $? -ne 0 ]; then
    if ! grep -qiE 'error' <<<"$out"; then
      printf '%s\n' "$out" >&2
      fail "php -l failed on $f without reporting an error"
    fi
    errors+="$f: $(grep -iE 'error' <<<"$out" | grep -v '^Errors parsing' | sed -E 's/ in Standard input code//' | head -1)"$'\n'
  fi
done <<<"$files"

if [ -z "$errors" ]; then
  echo "PHP syntax: $count files, no errors ($(php -r 'echo PHP_VERSION;'))."
else
  problems=1
  printf 'PHP syntax errors:\n%s' "$errors"
fi
echo

# PHPCS and PHPStan, the same as the Checks workflow runs, on a clean checkout
# of HEAD.  The theme passes both cleanly, so any problem counts.
if git cat-file -e HEAD:phpcs.xml.dist 2>/dev/null; then
  if [ ! -x "$root/vendor/bin/phpcs" ] || [ ! -x "$root/vendor/bin/phpstan" ]; then
    echo "Installing the dev tools (composer install)..."
    (cd "$root" && composer install --no-interaction --no-progress -q) >/dev/null 2>&1 \
      || fail "composer install failed - run it by hand to see why"
  fi

  tmp="$(mktemp -d)"
  cleanup() {
    git -C "$root" worktree remove --force "$tmp/head" >/dev/null 2>&1
    rm -rf "$tmp"
  }
  trap cleanup EXIT
  git worktree add -q --detach "$tmp/head" HEAD || fail "couldn't check out HEAD"
  # HEAD's own tools if it changed composer.lock, otherwise this checkout's.
  if git diff --quiet "$fork" HEAD -- composer.lock 2>/dev/null; then
    ln -s "$root/vendor" "$tmp/head/vendor"
  else
    (cd "$tmp/head" && composer install --no-interaction --no-progress -q) >/dev/null 2>&1 \
      || fail "composer install failed for HEAD's composer.lock"
  fi

  (cd "$tmp/head" && vendor/bin/phpcs -q --no-colors --report=full) > "$tmp/phpcs.txt" 2>"$tmp/phpcs.err"
  case $? in
    0) echo "PHPCS: no problems." ;;
    1|2) problems=1; echo "PHPCS problems:"; grep -v '^$' "$tmp/phpcs.txt" | sed "s|/private$tmp/head/||; s|$tmp/head/||" ;;
    *) cat "$tmp/phpcs.txt" "$tmp/phpcs.err" >&2; fail "phpcs failed" ;;
  esac
  echo

  (cd "$tmp/head" && vendor/bin/phpstan analyse --no-progress --memory-limit=1G --error-format=raw) > "$tmp/phpstan.txt" 2>"$tmp/phpstan.err"
  case $? in
    0) echo "PHPStan: no errors." ;;
    1) problems=1; echo "PHPStan errors:"; grep -E '\.php:' "$tmp/phpstan.txt" | sed "s|/private$tmp/head/||; s|$tmp/head/||" ;;
    *) cat "$tmp/phpstan.txt" "$tmp/phpstan.err" >&2; fail "phpstan failed" ;;
  esac
  echo
fi

version() { git show "$1:style.css" 2>/dev/null | grep -m1 -E '^Version:' | awk '{print $2}' | tr -d '\r'; }
v_base="$(version "$fork")"
v_head="$(version HEAD)"
[ -n "$v_head" ] || fail "no Version line in style.css at HEAD"

if [ "$v_base" = "$v_head" ]; then
  echo "Version: $v_head, not bumped.  That's right unless this PR is getting the Release label and $v_head is already released."
elif [ "$(printf '%s\n%s\n' "$v_base" "$v_head" | sort -V | tail -1)" != "$v_head" ]; then
  problems=1
  echo "style.css Version went down: $v_base -> $v_head."
else
  echo "Version: $v_base -> $v_head."
fi

min_php="$(git show HEAD:style.css | grep -m1 -E '^Requires PHP:' | awk '{print $3}' | tr -d '\r')"
[ -n "$min_php" ] && echo "Not checked here: PHP $min_php syntax and the WordPress smoke test.  The Checks workflow runs both on the PR."

exit "$problems"
