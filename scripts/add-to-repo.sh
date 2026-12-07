#!/usr/bin/env bash
# Add the dev loop to a repository: the caller workflow and the labels.
#
# Usage:
#   scripts/add-to-repo.sh [--pr] [--dry-run] owner/repo "check command" ["setup command"]
#
#   check command   proves a change is sound, for example "npm test"
#   setup command   installs toolchain and dependencies on a fresh runner (optional)
#   --pr            open a pull request with the workflow file instead of
#                   committing it to the default branch
#   --dry-run       print what would happen and change nothing
#
# Secrets are separate: run scripts/set-secrets.sh for them.
#
# The project follows the loop's v1 tag. Set DEV_LOOP_REF=main to follow the
# main branch instead, which is what a test project wants.
set -euo pipefail

pr=false
dry=false
while [ $# -gt 0 ]; do
  case "$1" in
    --pr) pr=true; shift ;;
    --dry-run) dry=true; shift ;;
    -h | --help) sed -n '2,16p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
    --) shift; break ;;
    -*) echo "Unknown option: $1" >&2; exit 2 ;;
    *) break ;;
  esac
done

repo="${1:?usage: add-to-repo.sh [--pr] [--dry-run] owner/repo \"check command\" [\"setup command\"]}"
check="${2:?give the check command, for example \"npm test\"}"
setup="${3:-}"

here="$(cd "$(dirname "$0")" && pwd)"
ref="${DEV_LOOP_REF:-v1}"
path=".github/workflows/dev-loop.yml"

# Which repository holds the loop: DEV_LOOP_REPO, or this checkout's origin.
loop_repo="${DEV_LOOP_REPO:-}"
if [ -z "$loop_repo" ]; then
  origin="$(git -C "$here" remote get-url origin 2> /dev/null || true)"
  loop_repo="$(printf '%s' "$origin" | sed -E 's#^(https://github\.com/|git@github\.com:)##; s#\.git$##')"
fi
case "$loop_repo" in
  */*) ;;
  *) echo "Can't tell which repository holds the loop. Set DEV_LOOP_REPO=owner/dev-loop." >&2; exit 1 ;;
esac

# A YAML single-quoted string: the only escape is a doubled quote.
yaml_quote() {
  printf "'%s'" "$(printf '%s' "$1" | sed "s/'/''/g")"
}

workflow() {
  cat << EOF
name: dev-loop

on:
  issues:
    types: [labeled, closed]
  issue_comment:
    types: [created]
  workflow_dispatch:

# A called workflow can't hold more permissions than its caller grants.
permissions:
  contents: write
  issues: write
  pull-requests: write
  actions: write

jobs:
  loop:
    uses: $loop_repo/.github/workflows/loop.yml@$ref
    with:
      check_command: $(yaml_quote "$check")
EOF
  if [ -n "$setup" ]; then
    echo "      setup_command: $(yaml_quote "$setup")"
  fi
  cat << 'EOF'
    secrets:
      CLAUDE_CODE_OAUTH_TOKEN: ${{ secrets.CLAUDE_CODE_OAUTH_TOKEN }}
      ANTHROPIC_API_KEY: ${{ secrets.ANTHROPIC_API_KEY }}
      DEV_LOOP_TOKEN: ${{ secrets.DEV_LOOP_TOKEN }}
EOF
}

default_branch="$(gh api "repos/$repo" --jq .default_branch)"
new="$(workflow)"
old="$(gh api "repos/$repo/contents/$path?ref=$default_branch" --jq .content 2> /dev/null | base64 --decode 2> /dev/null || true)"
sha="$(gh api "repos/$repo/contents/$path?ref=$default_branch" --jq .sha 2> /dev/null || true)"

echo "Repository:     $repo (default branch $default_branch)"
echo "Loop:           $loop_repo@$ref"
echo "Check command:  $check"
echo "Setup command:  ${setup:-none}"
echo

if [ "$new" = "$old" ]; then
  echo "Workflow:       $path is already up to date."
  write=false
else
  write=true
  if [ -n "$sha" ]; then
    echo "Workflow:       $path exists and will be updated."
  else
    echo "Workflow:       $path will be created."
  fi
fi

if [ "$dry" = true ]; then
  echo
  echo "Dry run. This is the workflow file:"
  echo "----"
  printf '%s\n' "$new"
  echo "----"
  echo "Labels would be created or updated. Nothing was changed."
  exit 0
fi

if [ "$write" = true ]; then
  branch="$default_branch"
  if [ "$pr" = true ]; then
    branch="add-dev-loop"
    head_sha="$(gh api "repos/$repo/git/ref/heads/$default_branch" --jq .object.sha)"
    gh api -X POST "repos/$repo/git/refs" -f "ref=refs/heads/$branch" -f "sha=$head_sha" --silent 2> /dev/null ||
      echo "Branch $branch already exists. Reusing it."
    sha="$(gh api "repos/$repo/contents/$path?ref=$branch" --jq .sha 2> /dev/null || true)"
  fi
  args=(-f "message=Add the dev loop workflow" -f "content=$(printf '%s\n' "$new" | base64 | tr -d '\n')" -f "branch=$branch")
  if [ -n "$sha" ]; then
    args+=(-f "sha=$sha")
  fi
  gh api -X PUT "repos/$repo/contents/$path" "${args[@]}" --silent
  if [ "$pr" = true ]; then
    gh pr create --repo "$repo" --head "$branch" --base "$default_branch" \
      --title "Add the dev loop workflow" \
      --body "Adds the caller workflow for $loop_repo. The loop starts working once this is merged."
  else
    echo "Committed $path to $default_branch."
  fi
fi

"$here/setup-labels.sh" "$repo" > /dev/null
echo "Labels:         ready."

# What the loop still needs, as far as this script can see.
echo
todo=0
secrets="$(gh secret list --repo "$repo" --json name --jq '.[].name' 2> /dev/null || true)"
if ! grep -qxE "CLAUDE_CODE_OAUTH_TOKEN|ANTHROPIC_API_KEY" <<< "$secrets"; then
  echo "TODO  No Claude credential on $repo. Run: scripts/set-secrets.sh $repo"
  todo=1
fi
if ! grep -qx "DEV_LOOP_TOKEN" <<< "$secrets"; then
  echo "TODO  No DEV_LOOP_TOKEN on $repo. Without it, PRs from the loop don't start CI. Run: scripts/set-secrets.sh $repo"
  todo=1
fi
if ! gh api "repos/$repo/contents/CLAUDE.md?ref=$default_branch" --silent 2> /dev/null; then
  echo "TODO  $repo has no CLAUDE.md. The agents learn about the project from it and nowhere else."
  todo=1
fi
if [ "$(gh api "repos/$loop_repo" --jq .private)" = "true" ]; then
  access="$(gh api "repos/$loop_repo/actions/permissions/access" --jq .access_level 2> /dev/null || echo unknown)"
  if [ "$access" = "none" ]; then
    echo "TODO  $loop_repo is private and closed to other repositories. Open its Settings, Actions, General, Access."
    todo=1
  fi
fi
if [ "$todo" = 0 ]; then
  echo "Ready. Open an issue on $repo and add the idea label."
fi
