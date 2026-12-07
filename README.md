# dev-loop

Tickets go in as GitHub issues. One agent designs each ticket, you approve the design, and a second agent builds it and opens a pull request. This repository holds the loop. A project joins with one workflow file.

## States

Each ticket carries one of these labels.

| Label | Who moves it on | What happens |
|---|---|---|
| `idea` | You | You open an issue and add `idea`. |
| `designing` | Design agent | It reads the ticket, `CLAUDE.md` and the code, then posts a design. A concept too big for one PR becomes several tickets, each with its own design. |
| `needs-approval` | You | Reply and the design gets revised. Comment `/approve` or add `approved` to queue the build. |
| `approved` | Build agent | The oldest approved ticket is built next, one at a time. |
| `building` | Build agent | It implements the design on `dev-loop/issue-N` and runs the check command. The workflow runs the check again, then a separate job pushes and opens the PR. |
| `in-review` | You | Review and merge. The PR closes the ticket, and a closed ticket loses its loop labels. |
| `loop-failed` | You | A run failed. The comment links the run. Add `idea` or `approved` again to retry. |

If the build agent can't build a design as written, it says why on the ticket and the ticket goes back to `needs-approval`.

A comment approves a design when `/approve` is its first word or stands alone on a line, and its author has write access to the repository. A note followed by `/approve` on its own line approves the design and leaves the note for the build agent. Any other comment on a `needs-approval` ticket is a request to revise the design.

## What a project needs

- A check command that proves a change is sound, such as tests plus typecheck.
- A `CLAUDE.md` that describes the architecture and conventions. Both agents read it on every run, and it is the only place they learn about the project.
- CI that runs the check command on pull requests. `templates/ci.yml` is a starting point. If your GitHub plan allows it, protect the default branch and require that check. The free plan doesn't offer branch protection on private repositories, and the loop doesn't depend on it.

## Set up once

1. Push this repository to GitHub.
2. If it is private, open its Settings, then Actions, then General, and under Access allow your other repositories to use its workflows.
3. Create a Claude credential. `claude setup-token` makes one from a Claude subscription. An API key from the Claude Console works too.
4. Optional but recommended: create a fine-grained personal access token with read and write access to Contents and Pull requests on the projects that will use the loop. See "Why the extra token" below.

## Add the loop to a project

1. Add the caller workflow and the labels:
   ```bash
   scripts/add-to-repo.sh owner/project "npm test"
   ```
   The second argument is the check command. A third, optional one is the setup command. Add `--dry-run` to see the workflow file without changing anything, or `--pr` to get a pull request instead of a commit on the default branch. The script is safe to run again, and it ends by listing what the project still lacks.
2. Store the secrets:
   ```bash
   scripts/set-secrets.sh owner/project
   ```
   It asks for the Claude credential and the GitHub token once each, with hidden input, strips stray whitespace, and sends them straight to GitHub. Give it several repositories to store the same values on all of them. Every run of the loop also checks the Claude credential first, so a bad paste fails early with a clear message.
3. Open an issue, add `idea`, and watch the Actions tab.

To cover many repositories with one GitHub token, create the fine-grained token with access to all repositories. It is only ever present in the publish job.

`templates/dev-loop.yml` shows the workflow file the script writes, if you'd rather add it by hand.

## Inputs

| Input | Default | Meaning |
|---|---|---|
| `check_command` | required | Proves a change is sound. |
| `setup_command` | empty | Installs toolchain and dependencies on a fresh runner. |
| `design_model` | `fable` | Model for the design agent. |
| `build_model` | `opus` | Model for the build agent. |
| `runs_on` | `ubuntu-latest` | Runner label. |
| `show_full_output` | `false` | Print everything the agents say and do into the run log. Turn it on to debug a failing run. |

## Why the extra token

GitHub doesn't start workflows for events made with a workflow's own token. A PR opened that way gets no CI run, and a required status check then blocks the merge. With `DEV_LOOP_TOKEN` set, the push and the PR come from you, so CI runs as usual.

Without it the loop falls back to the workflow token. Two things change. You must turn on "Allow GitHub Actions to create and approve pull requests" in the project's Actions settings. And CI won't run on the loop's PRs, so the only proof is the check the build workflow ran before it opened the PR.

## How the queue works

The labels are the queue. A workflow run is only a wake-up call. Every run takes the oldest open ticket labelled `approved`, whichever event started the run, and a finished run starts another if tickets are still waiting.

Builds run one at a time per repository, and the `building` label is the lock. While a ticket carries it, no other ticket is picked. Every build ends by moving its ticket out of `building`, pass or fail. If a run is ever killed so hard that it can't, the queue stops. Remove the `building` label from that ticket by hand and add `approved` to restart it.

Each build branches from the default branch as it is at that moment. Two approved tickets that touch the same code will conflict until you merge the first PR, so approve related tickets one at a time.

## Safety

- Plain shell steps do every GitHub write: comments, labels, new issues, the push and the PR. The agents' job is to read and write files in the checkout.
- The design agent's shell and web tools are disallowed, which leaves it file tools only. Its job's token can't write to the repository, and its checkout is thrown away after the run.
- The build agent can run any command on the runner, so it runs in a job whose token can only read. `DEV_LOOP_TOKEN` is not in that job. The check command runs there too, after the agent has stopped.
- The agent's commits travel to a separate publish job as a git bundle. That job holds the tokens that can write, and it runs only git and gh. It never checks out or executes what the agent wrote.
- The one secret the agents can reach is the Claude credential, which they need to run at all.
- Ticket text is input to the agents. Only someone with write access can add a label or trigger a revision, but anyone who can file an issue supplies text an agent will read once you add `idea`. Read a ticket before you label it.
- The second approval is the PR merge. Don't enable auto-merge on loop PRs until you trust the loop on that project.

## Tested so far

A private sandbox project has run the loop end to end: the `idea` label, a design, a revision from a reply, approval by an `/approve` comment, the build, the workflow's second check, the push, and a PR that links the ticket and started CI. A run with full output confirmed the design agent called file tools only. Three failure paths have run too: a truncated Claude credential, a token that couldn't push, and a token that couldn't open a PR. Not yet exercised:

- `allowed_bots: "github-actions[bot]"` letting a queued build start after the previous one finishes. Approve two tickets at once to see it.
- The fallback without `DEV_LOOP_TOKEN`.
- `scripts/add-to-repo.sh --pr`. The default mode has run for real.
- The `tidy` job on a real closed ticket.

That pass ran before the build was split into separate pick, build and publish jobs. The split has passed local tests of each step and has not yet built a ticket on GitHub.
