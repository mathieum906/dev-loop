#!/usr/bin/env bash
# Create or update the dev-loop labels in a repository.
# Usage: scripts/setup-labels.sh owner/repo
set -euo pipefail

repo="${1:?usage: setup-labels.sh owner/repo}"

label() {
  gh label create "$1" --repo "$repo" --color "$2" --description "$3" --force
}

label idea           fbca04 "dev-loop: new ticket or concept, waiting for a design"
label designing      c5def5 "dev-loop: the design agent is working on it"
label needs-approval d93f0b "dev-loop: design posted, waiting for you"
label approved       0e8a16 "dev-loop: queued for the build agent"
label building       c5def5 "dev-loop: the build agent is working on it"
label in-review      5319e7 "dev-loop: PR open, waiting for your review"
label loop-failed    b60205 "dev-loop: an agent run failed, see the comment on the issue"

echo "Labels ready in $repo"
