#!/bin/sh
# scripts/publish-gh-pages.sh: publish a built site directory to the gh-pages branch.
#
# GitHub Pages serves bakestead.com from the gh-pages branch of the GitHub mirror, and the
# GitLab push mirror carries every branch there. This script turns a verified dist/ into one
# fast-forward commit on gh-pages (never a force push, never built output on main), so each
# merge to main goes live through git alone. homesteadnet/bakestead#3.
#
# Usage: publish-gh-pages.sh <site-dir>
#
# Environment:
#   PUBLISH_REMOTE        git URL (or path) of the repository to push to. Required. It may carry
#                         a credential, so this script never prints it.
#   PUBLISH_SOURCE_SHA    the commit the site was built from. Required. Recorded as a trailer.
#   PUBLISH_SOURCE_REF    branch whose tip must still be PUBLISH_SOURCE_SHA (default: main). When
#                         the branch has moved on, a newer pipeline publishes, so this exits 0
#                         without pushing; an older build never overwrites a newer one. An empty
#                         value turns the check off.
#   PUBLISH_BRANCH        branch to publish to (default: gh-pages).
#   PUBLISH_CNAME         the custom domain the site must carry in CNAME (default: bakestead.com).
#   PUBLISH_PUSH_OPTIONS  space-separated git push options (for example ci.skip).
#   PUBLISH_MAX_ATTEMPTS  pushes to try when the branch moves under us (default: 3).
#   PUBLISH_PIPELINE_URL  optional; recorded as a Published-By trailer.
#
# Exit codes: 0 published, already current or superseded; 1 invalid site or failed push;
# 2 usage error.

set -eu

die() { echo "publish-gh-pages: ERROR: $*" >&2; exit 1; }
usage() { echo "publish-gh-pages: usage: $*" >&2; exit 2; }

[ "$#" -eq 1 ] || usage "publish-gh-pages.sh <site-dir>"
site_dir=$1
remote=${PUBLISH_REMOTE:-}
source_sha=${PUBLISH_SOURCE_SHA:-}
source_ref=${PUBLISH_SOURCE_REF-main}
branch=${PUBLISH_BRANCH:-gh-pages}
cname=${PUBLISH_CNAME:-bakestead.com}
max_attempts=${PUBLISH_MAX_ATTEMPTS:-3}

[ -n "$remote" ] || usage "PUBLISH_REMOTE is not set"
[ -n "$source_sha" ] || usage "PUBLISH_SOURCE_SHA is not set"
case "$max_attempts" in ''|*[!0-9]*) usage "PUBLISH_MAX_ATTEMPTS must be a whole number, got '$max_attempts'" ;; esac
[ "$max_attempts" -ge 1 ] || usage "PUBLISH_MAX_ATTEMPTS must be at least 1"
command -v git >/dev/null 2>&1 || die "git is not installed in this image"

# --- The publishing contract (README, .astro-magazine/decisions.md) ---
[ -d "$site_dir" ] || die "site directory '$site_dir' does not exist; did the build run?"
[ -f "$site_dir/index.html" ] || die "'$site_dir/index.html' is missing; refusing to publish a site without a home page"
[ -f "$site_dir/CNAME" ] || die "'$site_dir/CNAME' is missing; GitHub Pages would drop the custom domain $cname"
actual_cname=$(tr -d ' \t\r\n' < "$site_dir/CNAME")
[ "$actual_cname" = "$cname" ] || die "'$site_dir/CNAME' holds '$actual_cname', expected '$cname'"
[ -f "$site_dir/.nojekyll" ] || die "'$site_dir/.nojekyll' is missing; Jekyll would drop the _astro/ assets"
[ ! -s "$site_dir/.nojekyll" ] || die "'$site_dir/.nojekyll' must be empty"
site_abs=$(cd "$site_dir" && pwd)

# A private scratch repository: the caller's checkout, index and config are never touched.
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT INT TERM
GIT_DIR="$work/repo.git"
GIT_INDEX_FILE="$work/index"
export GIT_DIR GIT_INDEX_FILE
git init -q --bare "$GIT_DIR"
git config core.autocrlf false
git config core.excludesFile /dev/null

: "${GIT_AUTHOR_NAME:=BakeStead publisher}"
: "${GIT_AUTHOR_EMAIL:=noreply@developerdojo.org}"
: "${GIT_COMMITTER_NAME:=$GIT_AUTHOR_NAME}"
: "${GIT_COMMITTER_EMAIL:=$GIT_AUTHOR_EMAIL}"
export GIT_AUTHOR_NAME GIT_AUTHOR_EMAIL GIT_COMMITTER_NAME GIT_COMMITTER_EMAIL

# One tree for the whole site, dotfiles included, nothing ignored.
git --work-tree="$site_abs" add -A -f .
tree=$(git write-tree)
files=$(git ls-tree -r --name-only "$tree" | wc -l | tr -d ' ')
echo "publish-gh-pages: site tree $tree ($files files) built from $source_sha"

push_args=""
for opt in ${PUBLISH_PUSH_OPTIONS:-}; do push_args="$push_args -o $opt"; done

attempt=1
while :; do
  if [ -n "$source_ref" ]; then
    refs=$(git ls-remote "$remote" "refs/heads/$source_ref") \
      || die "cannot read refs/heads/$source_ref from the remote"
    tip=$(printf '%s' "$refs" | cut -f1)
    if [ "$tip" != "$source_sha" ]; then
      echo "publish-gh-pages: $source_ref is now at ${tip:-<missing>}, not $source_sha; the newer pipeline publishes. Nothing pushed."
      exit 0
    fi
  fi

  parent=""
  rc=0
  git ls-remote --exit-code "$remote" "refs/heads/$branch" >/dev/null || rc=$?
  case "$rc" in
    0)
      git fetch -q --depth=1 "$remote" "+refs/heads/$branch:refs/remotes/publish/$branch" \
        || die "cannot fetch $branch from the remote"
      parent=$(git rev-parse "refs/remotes/publish/$branch")
      if [ "$(git rev-parse "$parent^{tree}")" = "$tree" ]; then
        echo "publish-gh-pages: $branch ($parent) already serves this tree. Nothing pushed."
        exit 0
      fi
      ;;
    2) echo "publish-gh-pages: $branch does not exist yet; publishing its first commit" ;;
    *) die "cannot read refs/heads/$branch from the remote (git ls-remote exit $rc)" ;;
  esac

  message=$(printf 'publish: %s\n\nPublished-From: %s\n' "$(printf '%s' "$source_sha" | cut -c1-12)" "$source_sha")
  if [ -n "${PUBLISH_PIPELINE_URL:-}" ]; then
    message=$(printf '%s\nPublished-By: %s\n' "$message" "$PUBLISH_PIPELINE_URL")
  fi
  if [ -n "$parent" ]; then
    commit=$(printf '%s\n' "$message" | git commit-tree "$tree" -p "$parent")
  else
    commit=$(printf '%s\n' "$message" | git commit-tree "$tree")
  fi

  # shellcheck disable=SC2086 # push_args is a list of "-o value" words built above.
  if git push -q $push_args "$remote" "$commit:refs/heads/$branch"; then
    echo "publish-gh-pages: published $commit to $branch (from $source_sha)"
    exit 0
  fi
  [ "$attempt" -lt "$max_attempts" ] || die "push to $branch was refused $attempt times; see the git error above"
  echo "publish-gh-pages: push refused (attempt $attempt of $max_attempts); reading $branch again"
  attempt=$((attempt + 1))
done
