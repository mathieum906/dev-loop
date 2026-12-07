#!/usr/bin/env bash
# Store the loop's secrets on one or more repositories.
#
# Usage:
#   scripts/set-secrets.sh owner/repo [owner/repo ...]
#
# Asks for each value once, with hidden input, and sends it straight to
# GitHub. Press Return at a prompt to leave that secret as it is.
set -euo pipefail

if [ $# -eq 0 ]; then
  echo "usage: set-secrets.sh owner/repo [owner/repo ...]" >&2
  exit 2
fi

# ask NAME PROMPT: read a value without echoing it, strip all whitespace.
# A token copied from a terminal often carries a space or a line break.
ask() {
  local value
  printf '%s: ' "$2" >&2
  IFS= read -rs value || true
  printf '\n' >&2
  value="$(printf '%s' "$value" | tr -d '[:space:]')"
  printf '%s' "$value"
}

store() {
  local name="$1" value="$2" repo
  if [ -z "$value" ]; then
    echo "$name: skipped."
    return 0
  fi
  echo "$name: ${#value} characters."
  for repo in "${repos[@]}"; do
    printf '%s' "$value" | gh secret set "$name" --repo "$repo"
  done
}

repos=("$@")

echo "Claude credential. Paste a token from \`claude setup-token\`, or an API key."
claude="$(ask claude "Claude token or API key (Return to skip)")"
echo "GitHub token for pushing and opening PRs. A fine-grained token with"
echo "read and write on Contents and Pull requests for these repositories."
github="$(ask github "GitHub token (Return to skip)")"

case "$claude" in
  "") store CLAUDE_CODE_OAUTH_TOKEN "" ;;
  sk-ant-api*) store ANTHROPIC_API_KEY "$claude" ;;
  *) store CLAUDE_CODE_OAUTH_TOKEN "$claude" ;;
esac
store DEV_LOOP_TOKEN "$github"
