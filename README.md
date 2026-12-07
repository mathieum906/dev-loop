# dev-loop

An AI development loop that runs on GitHub Issues and GitHub Actions. You file a ticket. One agent designs it and waits for your approval. A second agent builds the approved design and opens a pull request. You review and merge.

The whole loop is one reusable workflow. A project joins with a single workflow file and two secrets. There is no server to run.

```
you            open an issue, add the `idea` label
                 |
design agent   posts a design on the ticket
                 |
you            reply to revise it, or comment /approve      <- first gate
                 |
build agent    writes code and tests, runs your check command
                 |
publish job    pushes a branch, opens a pull request, CI runs
                 |
you            review and merge                             <- second gate
```

## Why it's built this way

- **Two human gates.** An agent never decides what gets built or what gets merged. You approve the design before any code exists, and you merge the pull request.
- **The agents hold no write access.** The build agent can run any command, so its job gets a read-only token. Its commits travel as a git bundle to a separate job, which holds the write tokens and never runs what the agent wrote.
- **Labels are the queue.** State lives on the ticket, where you can read it and change it by hand. A workflow run is only a wake-up call, so a lost or repeated run can't lose a ticket.
- **Nothing about your project lives in the loop.** A project supplies a check command and a `CLAUDE.md`. Everything the agents know about the project comes from those two.
- **Shell steps do every GitHub write.** Comments, labels, pushes and pull requests are plain `gh` and `git` commands in the workflow. That keeps them predictable, and each one can be tested without an agent.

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

1. Fork this repository to your own account. Your projects call the workflow from your fork, so the loop changes only when you update it.
2. If your fork is private, open its Settings, then Actions, then General, and under Access allow your other repositories to use its workflows.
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

## Versions

Projects call the loop at the `v1` tag, so a change on `main` reaches them only when the tag moves. To release, test the change on a project that follows `main`, then move the tag:

```bash
git tag -f v1 && git push -f origin v1
```

`DEV_LOOP_REF=main scripts/add-to-repo.sh owner/test-project "npm test"` points a test project at `main`. Run the script again without the variable to put it back on `v1`. Tags like `v1.0.0` mark each release and never move.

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

A private sandbox project has run the loop end to end on three tickets:

- The `idea` label, a design, a revision from a reply, and approval by an `/approve` comment.
- The build, the workflow's second check, the push, and a PR that links the ticket and started CI.
- Two tickets approved a second apart. The first was built while the second waited at `approved`, and the second started three seconds after the first was published, with nobody touching it.
- The token each job received, read from the run log: issues write for `pick`, read-only for `build`, write for `publish`.
- A closed ticket losing its loop labels.
- A run with full output, which confirmed the design agent called file tools only.

Four failure paths have run too: a truncated Claude credential, a token that couldn't push, a token that couldn't open a PR, and an approval written in a form the loop didn't yet accept. Each one now fails with a clear message or can't happen.

Not yet exercised:

- The fallback without `DEV_LOOP_TOKEN`.
- `scripts/add-to-repo.sh --pr`. The default mode has run for real.

## How this was built

The requirements and the decisions are mine: what the loop should do, that it must know nothing about any one project, where a person has to approve, and what to hold back, such as automatic merging. Claude Code proposed much of the mechanism and wrote the workflow and scripts while we worked through it together, and its co-author line is on every commit. The failures listed above are real ones we hit on the way.

## Licence

MIT. See [LICENSE](LICENSE).
