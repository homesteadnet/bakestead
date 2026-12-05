#!/bin/sh
# scripts/test-publish-gh-pages.sh: contract test for scripts/publish-gh-pages.sh.
# Runs against throwaway local repositories only (no network, no credentials). CI runs it as
# TEST_COMMANDS; locally: sh scripts/test-publish-gh-pages.sh
set -eu

here=$(cd "$(dirname "$0")" && pwd)
publish="$here/publish-gh-pages.sh"
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT INT TERM
unset GIT_DIR GIT_INDEX_FILE GIT_WORK_TREE
export GIT_AUTHOR_NAME=test GIT_AUTHOR_EMAIL=test@example.invalid
export GIT_COMMITTER_NAME=test GIT_COMMITTER_EMAIL=test@example.invalid
export GIT_CONFIG_NOSYSTEM=1 HOME="$tmp/home"
mkdir -p "$HOME"

fail() { echo "FAIL: $*" >&2; exit 1; }
pass() { echo "ok - $*"; }

remote="$tmp/origin.git"
git init -q --bare "$remote"
git --git-dir="$remote" config receive.advertisePushOptions true

# main with one commit; gh-pages with an old hand-made publish.
seed="$tmp/seed"
git init -q "$seed"
echo source > "$seed/README.md"
git -C "$seed" add README.md
git -C "$seed" commit -q -m "source"
git -C "$seed" push -q "$remote" HEAD:refs/heads/main
main_sha=$(git -C "$seed" rev-parse HEAD)
git -C "$seed" checkout -q --orphan pages
git -C "$seed" rm -q -rf --cached .
rm -f "$seed/README.md"
echo old > "$seed/index.html"
git -C "$seed" add index.html
git -C "$seed" commit -q -m "old hand publish"
git -C "$seed" push -q "$remote" HEAD:refs/heads/gh-pages
old_pages=$(git -C "$seed" rev-parse HEAD)

make_site() {
  rm -rf "$1"; mkdir -p "$1/_astro"
  echo "<h1>BakeStead</h1>" > "$1/index.html"
  echo "body{}" > "$1/_astro/site.css"
  printf 'bakestead.com\n' > "$1/CNAME"
  : > "$1/.nojekyll"
}
run() { PUBLISH_REMOTE="$remote" PUBLISH_SOURCE_SHA="$main_sha" PUBLISH_PUSH_OPTIONS=ci.skip sh "$publish" "$@"; }
pages_tip() { git --git-dir="$remote" rev-parse refs/heads/gh-pages; }

site="$tmp/dist"
make_site "$site"

# 1. Publishes a fast-forward commit carrying the whole site, dotfiles included.
run "$site"
new=$(pages_tip)
[ "$new" != "$old_pages" ] || fail "gh-pages did not move"
[ "$(git --git-dir="$remote" rev-parse "$new^")" = "$old_pages" ] || fail "publish is not a fast-forward of the old gh-pages"
listing=$(git --git-dir="$remote" ls-tree -r --name-only "$new")
for f in index.html CNAME .nojekyll _astro/site.css; do
  printf '%s\n' "$listing" | grep -qx "$f" || fail "published tree lacks $f"
done
git --git-dir="$remote" log -1 --format=%B "$new" | grep -qx "Published-From: $main_sha" || fail "no Published-From trailer"
pass "publishes dist as one fast-forward commit with a Published-From trailer"

# 2. Same site again: nothing pushed.
run "$site"
[ "$(pages_tip)" = "$new" ] || fail "an unchanged site produced a new commit"
pass "an unchanged site pushes nothing"

# 3. main moved on: a stale build never overwrites a newer publish.
next=$(git --git-dir="$remote" commit-tree "$main_sha^{tree}" -p "$main_sha" -m "a newer merge")
git --git-dir="$remote" update-ref refs/heads/main "$next" "$main_sha"
echo "<h1>changed</h1>" > "$site/index.html"
run "$site"
[ "$(pages_tip)" = "$new" ] || fail "a superseded build was published"
pass "a superseded build is skipped"
main_sha=$(git --git-dir="$remote" rev-parse refs/heads/main)

# 4. Contract violations fail before any push.
make_site "$site"; echo "<h1>changed</h1>" > "$site/index.html"
printf 'example.com\n' > "$site/CNAME"
if run "$site" 2>/dev/null; then fail "a wrong CNAME was published"; fi
make_site "$site"; echo "<h1>changed</h1>" > "$site/index.html"; rm "$site/.nojekyll"
if run "$site" 2>/dev/null; then fail "a site without .nojekyll was published"; fi
make_site "$site"; echo "<h1>changed</h1>" > "$site/index.html"; echo x > "$site/.nojekyll"
if run "$site" 2>/dev/null; then fail "a non-empty .nojekyll was published"; fi
make_site "$site"; rm "$site/index.html"
if run "$site" 2>/dev/null; then fail "a site without index.html was published"; fi
if run "$tmp/missing" 2>/dev/null; then fail "a missing site directory was published"; fi
[ "$(pages_tip)" = "$new" ] || fail "a refused publish still moved gh-pages"
pass "an invalid site is refused and gh-pages stays put"

# 5. A changed site on the current main publishes again, on top of the last publish.
make_site "$site"; echo "<h1>changed</h1>" > "$site/index.html"
run "$site"
[ "$(git --git-dir="$remote" rev-parse "$(pages_tip)^")" = "$new" ] || fail "second publish is not a fast-forward"
pass "a new build publishes on top of the previous one"

# 6. No gh-pages branch yet: the first publish creates it.
git --git-dir="$remote" update-ref -d refs/heads/gh-pages
run "$site"
git --git-dir="$remote" rev-parse -q --verify refs/heads/gh-pages >/dev/null || fail "gh-pages was not created"
pass "creates gh-pages when it does not exist"

# 7. Usage errors exit 2.
rc=0; PUBLISH_SOURCE_SHA="$main_sha" sh "$publish" "$site" 2>/dev/null || rc=$?
[ "$rc" -eq 2 ] || fail "missing PUBLISH_REMOTE exited $rc, expected 2"
pass "usage errors exit 2"

echo "publish-gh-pages: all tests passed"
