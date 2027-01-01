# Scrutineer

**A thorough, self-hosted, model-agnostic AI code reviewer for GitHub pull requests.**

> *A thorough second pair of eyes on every pull request.*

Scrutineer posts a structured review on your PRs (grouped by severity, with concrete fixes)
using **Google Gemini, GLM 5.3 Flash, or any model on [OpenRouter](https://openrouter.ai)**. It runs
entirely in GitHub Actions with your own API key(s). No third-party app to install, no data
sent anywhere except the model provider you choose, and you control cost, host, and privacy
down to the routing level.

---

## Set it up with an AI assistant (easiest - no coding needed)

If you use an AI coding assistant like **Claude Code**, you do not need to understand any of
the YAML or scripts below. Open your assistant in the repository you want reviewed and paste
this:

> Set up the Scrutineer code reviewer from https://github.com/jonespr1/scrutineer on this
> repository. Read that repo's README for the exact steps, then:
> 1. Ask me which model(s) I want to review with (Gemini, GLM 5.3 Flash, or both), and get any API
>    keys you need from me.
> 2. Add my key(s) as GitHub repository secrets.
> 3. Add the caller workflow. Set the `REVIEWERS` configuration variable only if I do not want the
>    default panel.
> 4. Open a small test pull request and confirm a review is posted, then clean it up.

The assistant will read this README, walk you through getting a (free-to-create) API key, add
the one small file, and verify it works. Everything it needs is documented below.

---

## What it does

- **It just works.** It does one deterministic thing: fetch the diff, ask a model, post the
  review. No fragile agent tool-loops to break.
- **Reads the whole file, not just the diff.** Each changed file's full current content is sent
  alongside the diff, so the model catches bugs that depend on code the hunk does not show
  (callers, error paths, a value set in one place and misused in another).
- **Your choice of model.** Gemini on its own, Gemini plus a second model, or two models
  entirely via OpenRouter - a genuine second opinion from two independent AIs on the same diff.
- **Bring one key.** Route everything through OpenRouter and you only need a single account.
- **Privacy and cost you control.** For OpenRouter models you pin the exact hosts
  (jurisdiction), forbid training on your code, cap price, and sort by cost or speed.
- **Conversation-aware.** Re-reviews read the prior thread: they acknowledge fixes, accept
  your reasoning, and stop re-raising settled points.

---

## Manual setup

Four steps. (An AI assistant can do all of this for you - see above.)

**1. Get an API key**
- Gemini: <https://aistudio.google.com/> (enable billing for reliable throughput; reviews cost
  cents - the free tier's daily caps are exhausted by a handful of reviews)
- OpenRouter: <https://openrouter.ai/> (one account covers Gemini, GLM, and hundreds of models)

**2. Add the key(s) as repository Secrets**
Settings > Secrets and variables > Actions > Secrets: `GEMINI_API_KEY` and/or `OPENROUTER_API_KEY`.

**3. Add the caller workflow**
Copy [`examples/scrutineer.yml`](examples/scrutineer.yml) into your repo at
`.github/workflows/scrutineer.yml`. That is the only file you add.

**4. (Optional) Choose your model(s)**
Leave `REVIEWERS` unset and you get the default three-slot panel:
`gemini, z-ai/glm-5.3-flash, minimax/minimax-m3`. See the next section to change it.

Open a pull request and you get a review. Comment `@review` any time for a fresh pass.

---

## Choosing your model(s)

Set the `REVIEWERS` repository Variable to a comma-separated list of slots. Each slot is
either `gemini` (direct Google), `gemini:<model>`, or an **OpenRouter model id**.

Unset, it defaults to the three-slot panel `gemini, z-ai/glm-5.3-flash, minimax/minimax-m3` —
three independent readings of the same diff, which is what catches findings a single model misses.
`setup.ps1 -Reviewers default` deliberately *deletes* the variable so an onboarded repo inherits
that panel and follows it as the default moves.

| Mode | `REVIEWERS` | Keys needed |
|---|---|---|
| Three-slot panel *(default)* | *(leave unset)* | both |
| Gemini only | `gemini` | `GEMINI_API_KEY` |
| Gemini plus GLM (dual) | `gemini, z-ai/glm-5.3-flash` | both |
| Two models, one account | `google/gemini-2.5-flash, z-ai/glm-5.3-flash` | `OPENROUTER_API_KEY` |
| GLM only | `z-ai/glm-5.3-flash` | `OPENROUTER_API_KEY` |

Each slot posts its own independent review on the PR, and can be any model; different
training lineages catch different issues.

---

## Configuration reference

All are **repository Variables** (Settings > Secrets and variables > Actions > Variables)
unless noted.

| Name | Default | Purpose |
|---|---|---|
| `REVIEWERS` | *(unset — the three-slot panel)* | Reviewer slots (see above). Unset inherits `gemini, z-ai/glm-5.3-flash, minimax/minimax-m3` |
| `GEMINI_MODEL` | `gemini-flash-latest` | Model for a bare `gemini` slot. Flash is the default: it partners the GLM and MiniMax slots in the default panel, where breadth comes from having three readings rather than one expensive one. Set `gemini-pro-latest` for materially fewer false positives at ~2-3x the cost. Use a `*-latest` alias to avoid retired-model errors |
| `GEMINI_THINKING` | *(unset)* | Thinking budget in tokens for Gemini slots; `-1` lets the model decide. Unset leaves the model's own default, which already thinks |
| `OPENROUTER_HOSTS` | *(none)* | Allow-list of host slugs for OpenRouter slots, e.g. `novita,fireworks,together,gmicloud` |
| `OPENROUTER_IGNORE` | *(none)* | Deny-list of host slugs to avoid, e.g. `deepinfra,venice` |
| `OPENROUTER_SORT` | `throughput` | `throughput` \| `price` \| `latency` - how to pick among eligible hosts. A slow host can run a review into the 600s call timeout, which is why speed is the default |
| `OPENROUTER_MAXPRICE` | `3,10` | Hard ceiling `"in,out"` in USD per 1M tokens. A single value applies to both; `none` removes it, which dearer models need |
| `OPENROUTER_MAXTOKENS` | `32000` | Output ceiling per review, reasoning included. A runaway backstop: a tight value can buy an empty review. `none` removes it |
| `OPENROUTER_ZDR` | `true` | Zero-data-retention hosts only (on by default). Set `false` to allow non-ZDR hosts |
| `OPENROUTER_DATA_COLLECTION` | `deny` | `allow` permits hosts that train on your prompts. Only for non-proprietary code |
| `CONTEXT_BUDGET` | `600000` | Max characters of full changed-file content sent alongside the diff. Both Gemini and GLM have ~1M-token context, so this is a cost/latency guard rather than a context limit; the default fits every changed file in a normal PR. Raise or lower to taste |
| `DIFF_MAX_CHARS` | `200000` | Character cap on the diff sent for review, truncated at a line boundary. A malformed, non-positive or over-15-digit value falls back to the default with a warning. A cap too small to hold the diff's first hunk posts a "no review was produced" comment instead of reviewing nothing. Raising it is rarely the right fix: use `DIFF_EXCLUDE` or split the PR |
| `DIFF_EXCLUDE` | *(none)* | Comma-separated globs of paths to keep out of the review, e.g. `package-lock.json,*.lock`. `*` also matches `/`. The posted review says how many files were held back |
| `CI_RUNNER` | *(unset - `ubuntu-latest`)* | Label of a self-hosted runner to run the review on, e.g. `pc-docker`, to take the minutes off GitHub's bill. Obeyed only when the repo is **private**; a public repo always gets `ubuntu-latest`, so a fork's pull request never runs on your machine. The runner needs `gh`, `jq`, `curl` (7.55 or later), `base64` and `iconv`; the review fails loudly if one is missing |
| `GEMINI_API_KEY` | - | **Secret** for direct Gemini slots |
| `OPENROUTER_API_KEY` | - | **Secret** for OpenRouter slots |

By default every OpenRouter request sends `data_collection: "deny"` **and** requires zero data
retention, so hosts neither train on nor retain your code. Set `OPENROUTER_ZDR=false` only if
you need a model whose hosts do not offer ZDR.

---

## Privacy, jurisdiction and cost (OpenRouter models)

OpenRouter can route the same model to many hosts at wildly different prices, quality
(quantization), and jurisdictions. Scrutineer gives you the controls:

- **Guarantee the host / jurisdiction** with `OPENROUTER_HOSTS`. This is an allow-list, the only
  reliable way to bound where your code goes. `OPENROUTER_ZDR=true` does **not** guarantee a
  jurisdiction (a host in any country can be zero-retention); use the allow-list for that.
- **Ensure quality.** For open-weight models, some hosts serve lossy 4-bit (`fp4`)
  quantizations that miss bugs. Curate `OPENROUTER_HOSTS` to reputable `fp8`/full-precision hosts.
- **Control cost.** `OPENROUTER_SORT=price` picks the cheapest eligible host; `OPENROUTER_MAXPRICE`
  hard-caps it. The default sort, `throughput`, prioritises speed.
- **Redundancy.** Requests use `allow_fallbacks` and OpenRouter auto-skips hosts with recent
  errors, so no single host is a point of failure.

**Recommended for GLM** (reputable, non-Chinese, fp8, cheapest-first with failover):
```
OPENROUTER_HOSTS = novita,fireworks,together,gmicloud
OPENROUTER_SORT  = price
```

Note that **Fireworks does not currently serve `glm-5.3-flash`** (it serves 5.2). The list is
still correct for both — an allow-list entry that cannot serve the model is inert, and the other
three leave enough redundancy — but on 5.3-flash you are choosing between three hosts, not four.
Verify with `https://openrouter.ai/api/v1/models/<model>/endpoints` before narrowing it further:
an allow-list naming only hosts that do not serve your model produces "no host matched the current
routing constraints" rather than a review.

> **Data residency note.** For strict compliance (for example EU data residency), prefer the
> direct Gemini slot (Google offers residency controls) over routing via OpenRouter, which adds
> an intermediary.

---

## Cost

Reviews are a single API call each. Rough per-review cost (a medium PR):

| Model | approx per review |
|---|---|
| GLM 5.3 Flash (OpenRouter, default GLM slot) | ~2 cents (but slow - see below) |
| GLM 5.2 (OpenRouter) | ~9 cents |
| Gemini Pro (`gemini-pro-latest`) | ~5 to 8 cents |
| Gemini Flash (`gemini-flash-latest`, default gemini slot) | ~2 to 5 cents |

**The cheapest slot is the slowest.** GLM 5.3 Flash is roughly 5x cheaper than 5.2 in practice
but writes far more to get there: measured on one PR, **298s against 5.2's 48s**. That eats half
the 600s per-call window, so on a large diff it is the default slot most likely to time out. Repos
with consistently big PRs may prefer to pin `REVIEWERS` to `z-ai/glm-5.2`, which stays available.

Sending each changed file's full content adds input tokens, which the figures above already
reflect; input tokens are cheap and the quality gain is large. At typical volume this is still a
few dollars a month at most.

---

## Triggers and commands

By default (see the caller workflow):
- **Automatic** review when a PR is **opened** or **reopened** (runs all configured reviewers).
  **Bot-authored PRs are skipped.** GitHub gives a Dependabot-triggered `pull_request` run no
  Actions secrets, so a review from this caller could not call a model. Comment `@review` to review
  one on demand. To review every Dependabot PR automatically, add a second caller on
  `pull_request_target`: copy
  [`examples/scrutineer-dependabot.yml`](examples/scrutineer-dependabot.yml), and read the safety
  notes in that file first. Use it in a **private** repo: since December 2026 GitHub blocks that
  trigger by default in public repos, and the run ends in `startup_failure`.
- **On demand** by commenting on the PR, and you can choose which reviewer(s) run:

  | Comment | Runs |
  |---|---|
  | `@review` / `@review both` / `@review all` | every configured reviewer |
  | `@review gemini` | reviewer(s) whose model id contains "gemini" |
  | `@review glm` | the GLM reviewer |
  | `@review <keyword>` | any reviewer whose model id contains `<keyword>` (e.g. `flash`, `pro`) |

Matching is a case-insensitive substring of the model id; an unrecognised keyword safely falls
back to running all reviewers.

The command rule lives in the reusable workflow, not in your caller — so it improves when you
pin `@v1`, with no change to your repo. Your caller only prefilters on the word `@review`.

`@review` must be a **whole word at the start of a line** — flush left, with nothing but a space,
a tab, a line end, or `,` `:` `.` `!` `?` `;` after it. That is what keeps a comment merely
*discussing* `@review` from spending a paid round, and stops `@reviewer`, `@reviews` or
`@review-bot` firing one.

Limits of matching text rather than meaning, worth knowing:

- **A fenced code block still fires.** Showing someone the command, flush left inside ```` ``` ````,
  spends a round — the fence lines are just newlines as far as the match is concerned.
- **Prose that *starts* a line still fires.** `@review is the only command we support` spends a
  round. Only a mention later in a line (`the command is @review`) is inert — telling prose from an
  invocation needs meaning, not matching.
- **Indented `@review` does not fire.** Inside a list item, a blockquote, or behind any leading
  whitespace, it is inert. Put it flush left.

And one that is a trigger-design choice rather than a matching limit:

- **Opening a draft PR fires a review**, because the trigger is on `opened`. Swap `opened` for
  `ready_for_review` in your caller if drafts should not be reviewed.

Bot-authored comments never trigger a round, so a bot with collaborator access cannot spend your
credits by quoting the command back at you.

**Two ways to type `@review` and get nothing**, both silent, both deliberate:

- **Editing an existing comment to add it.** Only newly *created* comments are subscribed, because
  edits are a cheap way to fire rounds by accident.
- **Leaving it as an inline review comment** on the Files tab. That is a different event; wiring it
  would mean a paid round per line comment.

In both cases post a new conversation comment instead. Found by `z-ai/glm-5.3-flash` reviewing this
project's own rollout.

**Who can trigger it:** for security, `@review` comment triggers only run for **repo owners,
members, and collaborators** (the caller checks `author_association`). This stops strangers from
triggering reviews - and spending your API credits or runner minutes - on public repos. The
automatic review on PR open is unaffected.

**No duplicate reviews.** Runs for a single PR are serialised, and a running review is never
cancelled. GitHub keeps only one run waiting, so of several triggers in quick succession the newest
waits and an older waiting one shows as cancelled. If
the current commit was already reviewed and nothing new has been said since, a repeat trigger exits
as a successful (green) check instead of posting again. So opening a PR and immediately commenting
`@review` produces one review, not two - while pushing a new commit or posting a substantive reply still triggers a fresh review. If a model fails, its
comment says why and the check stays green. The check goes red when GitHub's API fails, a review
cannot be posted, or the runner lacks a tool.

It deliberately does **not** review on every push or comment (that reviews half-finished work
and adds noise). To change this, edit the caller's `on:` triggers: add `synchronize` to review
every push, or use `ready_for_review` to review when a draft PR is marked ready.

---

## Conversation-aware re-reviews

Scrutineer is not stateless. On a re-review it reads the PR's prior review plus your replies and
opens with a **Since last review** section: Resolved, Acknowledged (it accepts a sound reason
not to change something and will not re-raise it), and Still open. Reply to a review, push a
fix, comment `@review`, and it carries the whole thread forward - a real back-and-forth rather
than the same list every round.

---

## Custom review style

Drop a `.review/styleguide.md` file in a repo. Its contents are injected into the review prompt,
so you can enforce team conventions in plain English (for example *"require error handling on
all I/O", "prefer composition over inheritance"*).

---

## Rolling out to many repos

Each repo needs the caller file plus its secret and variables. For personal accounts (which
cannot share secrets across repos), the helper script [`setup.ps1`](setup.ps1) sets the secret,
variables, and caller file for any repo in one command, and opens a PR automatically if the
default branch is protected:

```powershell
# Gemini on some repos, GLM on others:
./setup.ps1 -Repos you/app -Reviewers "gemini"
./setup.ps1 -Repos you/side-project -Reviewers "z-ai/glm-5.3-flash" -OpenRouterHosts "novita,fireworks,together,gmicloud"
```

---

## Staying up to date

Callers pin the major tag `@v1`, which moves forward as non-breaking fixes and improvements land -
so you get them automatically on the next review, with nothing to change in your repos. A breaking
change would ship as a new major tag (`@v2`) that you opt into by bumping the `uses:` ref.

To be notified of new versions, **Watch → Custom → Releases** on this repo, or read the
[CHANGELOG](CHANGELOG.md). If you prefer to pin an exact version for reproducibility, reference a
release tag (for example `@v1.1.0`) or a full commit SHA instead of `@v1`, and let Dependabot
(the `github-actions` ecosystem) open update PRs when a newer version is published. Those Dependabot
PRs are **not** auto-reviewed by the standard caller (see the bot-skip rule under [Triggers and commands](#triggers-and-commands)) -
comment `@review` on one if you want Scrutineer to look it over.

## Example review

A trimmed example of what Scrutineer posts on a PR:

> ## Review - `gemini-flash-latest`
>
> ### Summary
> Adds a user-search helper and a backup utility. The change works but contains a SQL injection,
> a shell command injection, and two runtime bugs that should be fixed before merge.
>
> ### Findings
>
> **Critical**
> - `src/users.ts:5` - SQL injection: `term` is concatenated into the query. Use a parameterised
>   query: `db.query("SELECT * FROM users WHERE name LIKE ?", ["%" + term + "%"])`.
> - `src/users.ts:15` - Command injection: `userId` is passed to `execSync`. Use `execFileSync`
>   with an argument array and validate `userId` against `/^[a-zA-Z0-9_-]+$/`.
>
> **High**
> - `src/users.ts:7` - Off-by-one: `i <= rows.length` reads `rows[rows.length]` (undefined) and
>   throws. Use `i < rows.length`.
>
> ### Positives
> - Clear typing and a helpful file header comment.

---

## FAQ

**Does my Gemini app subscription (Google One AI Premium) work?** No. That is separate from the
Gemini API. You need an API key from [AI Studio](https://aistudio.google.com/).

**Is my code used to train models, or retained?** By default OpenRouter requests send
`data_collection:"deny"` and require zero data retention (no training, no retention), and
Gemini's paid API does not train on your data. Keep secret-scanning on so diffs never carry
live credentials.

**Reviews are not posting?** Check the Actions run log. Usually it is a missing or expired key,
an empty diff, or a retired model id (use `*-latest` aliases). Note that `@review` comment
triggers only work once the caller workflow is on the repository's default branch.

---

## Notes

This is an independent, from-scratch project and is not affiliated with or endorsed by Google,
Z.ai, OpenRouter, or any model provider. "Gemini", "GLM", "OpenRouter" and other names are
trademarks of their respective owners and are used here only to describe compatibility.

You bring your own API keys and are responsible for the providers' terms of service and any
costs incurred.

## License

MIT - see [LICENSE](LICENSE).
