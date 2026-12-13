---
name: ship-pr
description: Commit this session's work, review it, fix what's really wrong, and if the checks pass, push it and open the pull request. Leaves any other work in the tree alone. Ends by asking the user to type /ship so the new PR gets watched. Only runs when the user types /ship-pr.
disable-model-invocation: true
argument-hint: "[anything the PR should mention]"
---

# /ship-pr: review, then open the PR

The user runs this when a change is done.  The job is to get it from "working tree" to "open pull request" without them having to step in: commit it, review it, fix it, check it, push it, open the PR.  /ship can't do this part by itself - on a branch with no PR it only reviews, and it never commits.

Stop and ask instead of pushing on when something needs the user's call: a finding that's really a product decision, a check you can't make pass, or a branch or file that looks like the wrong place for this work.  Opening a PR is easy to undo, but a PR built on a guess wastes a review.

If the user passed arguments, they're notes for the PR description or the review - fold them in.

## What ships: this session's work, nothing else

The PR carries the changes made in this session - the files you created or edited while doing what the user asked.  Other work in the tree belongs to someone else: edits from before this session, another Claude session working in the same checkout, the user's own experiments, scratch files.  Leave all of it exactly as it is - don't review it, commit it, stash it, revert it or tidy it.

- A file that holds your changes **and** someone else's can't be split safely here (interactive staging isn't available), so stop and ask.  `style.css` is the usual one: it holds the theme's Version as well as its styles.
- If you made no changes in this session - the user ran /ship-pr in a fresh one - list what's changed in the tree and ask which of it to ship.
- Commits already on the branch go into the PR whether this session made them or not.  That's normal on a branch with an open PR; if they look unrelated to this work, ask.

## 1. See what's there

```bash
git fetch -q origin main
git status -sb
git log --oneline origin/main..HEAD
gh pr list --head "$(git branch --show-current)" --state all
```

Sort the changed and untracked files into "this session's" and "leave alone", and say which is which in a line or two before going on.

- **None of it is this session's** (or nothing has changed at all): say so and stop, or ask, as above.
- **On main:** the change needs a branch.  Pick a short kebab-case name for what it does (like `site-code`) and `git switch -c <name>`.  If local main has commits that aren't on origin/main, or is behind it, stop and ask - the commits would stay on local main too, and work done against old code needs a look first.
- **The branch's PR is merged or closed:** this is new work.  Move onto a fresh branch with `git switch -c <name> origin/main` (uncommitted changes come along, yours and anyone else's - only yours get committed).  If that fails, or there are unpushed commits on the old branch, stop and ask.
- **The branch already has an open PR:** fine - the new commits go onto it, and step 5 updates its description if the scope grew.
- **The branch started from another open PR's branch** (the commits from `git log origin/main..HEAD` include that PR's): it's stacked.  That's fine if it was meant to be - say so at the top of the PR body, as #4 does.  If it wasn't, ask.

## 2. Release or not, then commit, locally

Merging a PR only publishes a release if the PR has the `Release` label.  Then the Release workflow tags the `style.css` Version, attaches the zip, and every site running the theme is offered the update.  Most PRs don't need it: their changes go out with the next PR that has the label.

```bash
gh release view --json tagName -q .tagName          # latest release
git show origin/main:style.css | grep -m1 '^Version:'
git log --oneline --first-parent <latest tag>..origin/main   # merged, not released yet (git fetch --tags first)
```

**Ask the user whether merging this PR should publish a release** (AskUserQuestion), and say what else would go out with it: whatever is merged but not released yet.  Recommend no when the change only touches files the zip leaves out (`.zipignore`, `.github`).  Don't ask when they've already said, in the arguments or earlier in the session, or when the branch's open PR already has the label.  Never add the label without a yes.

- **No:** leave `Version:` alone.
- **Yes:** the Version in the `style.css` header has to be newer than the latest release.  It's the only place the version lives: the workflow tags the release with it, and the updater compares against it.
  - If main's Version is the latest release, bump it: minor if anything going out is a new feature (1.2.0 -> 1.3.0), patch if it's all fixes (1.1.0 -> 1.1.1).
  - If main's Version is already newer than the latest release, it was bumped but never released.  Leave it, unless it was a patch bump and this PR adds a feature.
  - If it's unclear which, or `style.css` already has someone else's uncommitted edits, ask.  On a branch whose open PR already bumped it, leave it.

Commit before reviewing, so the review and the checks see exactly what will ship and nothing else in the tree.  Nothing is pushed until step 5.

Stage this session's files by name - never `git add -A`, `git add .` or `git commit -a`.

Separate pieces of work get separate commits, in the order they make sense.

Commit messages follow the repo's style - look at `git log origin/main --no-merges -5` if unsure:

- Subject: a plain imperative sentence saying what changed for the people using the site or admin, under ~65 characters, with ` - v<version>` on the end if the commit bumps the version.  No `feat:`-style prefixes.  ("Add Site Code screen for head, body and footer code - v1.3.0")
- Body: short `- ` bullets, wrapped at ~72, saying what changed and why.  Mention a behavior change someone might not expect.
- End with the attribution lines the session tells you to use, if any.

## 3. Review

Call the Skill tool with `skill: "code-review"` and `args: "high origin/main...HEAD"`.

If it says the review runs in the background, wait for the findings to arrive - don't move on without them.

Check each finding against the code and against what the change is for.  The review would rather report a doubtful finding than miss a bug, so expect some that don't hold up, and some that are right about the code but describe exactly what the user asked for.  Then:

- **Real bug:** fix it, and fix the same fault anywhere else in the change.
- **Wrong, or the intended behavior:** leave it, and note why.
- **Needs the user's call** (a behavior change, a stored-option change, a tradeoff): stop after the review, list it, and ask.  Say the commits are local and nothing was pushed.

While you're in the diff, look for PHP the theme's minimum can't run (`Requires PHP:` in `style.css`, 7.4 at the time of writing): `match`, `?->`, named arguments, union types, constructor property promotion, enums, `readonly`.  The local check runs on a newer PHP; the Checks workflow lints on 7.4 too, but only after the push.

Keep fixes inside the files this change touches.  Don't touch `.github/`, `CLAUDE.md`, `.claude/`, `.env*` or anything holding secrets unless the change itself is there.

Fold the fixes into the commits: with one unpushed commit, stage the fixed files by name and `git commit --amend --no-edit`.  Otherwise - several commits, or commits already pushed to an open PR - add a short follow-up commit.

## 4. Check

```bash
.claude/skills/ship-pr/scripts/check.sh
```

It checks HEAD, so only what's committed counts and the rest of the tree can't skew it.  It syntax-checks every PHP file with `php -l`, runs PHPCS (`phpcs.xml.dist`: WordPress-Extra, the theme's text domain and prefix, and PHPCompatibilityWP for PHP 7.4 and up) and PHPStan (`phpstan.neon.dist`), and compares the `style.css` Version with the commit the branch started from.  The theme passes PHPCS and PHPStan cleanly, so any problem they report is the change's.  It runs `composer install` first if `vendor/` is missing.

- **Exit 0:** all clear.  If the PR is getting the `Release` label, make sure the Version it prints is newer than the latest release; if not, go back to step 2.
- **Exit 1:** PHP syntax errors, PHPCS or PHPStan problems, or the Version went down.  Fix them (`vendor/bin/phpcbf` fixes most formatting), fold the fix in as in step 3, and run it again.  Don't silence a finding with a `phpcs:ignore` or `@phpstan-ignore` unless it's wrong, and then say why in the PR.
- **Exit 2:** the check itself broke (PHP or composer missing, git trouble).  Report it and stop.

If something won't pass and the fix isn't clear, stop and report what's failing.  Don't open a PR with red checks.

After the push, the Checks workflow lints on every PHP version from 7.4 up and runs `tests/smoke-test.sh`, which installs WordPress (6.1 on PHP 7.4, latest on 7.4 and 8.5), activates the theme, and loads the front end and the admin screens it touches, failing on PHP errors or broken theme markup.  The smoke test can run locally too if there's a MySQL to point it at - see the top of the script.  If the change adds a screen or template, add it to the smoke test.

None of that has Beaver Builder or Themer installed, so anything that only runs with them is untested until someone tries it.  If there's a local WordPress site to try the change on, try it there - load the affected screens and pages, and check the PHP error log - and say in the PR what you tried.  If there isn't, say that plainly instead.

## 5. Push and open the PR

```bash
git push -u origin <branch>
```

The PR is read by the dev team.  If the session has a voice skill for dev-team writing (Jamie has `jamie-voice`), load it first.

```bash
gh pr create --base main --title "<title>" --body-file -      # add --label Release if the user said yes in step 2
```

The title is the change in plain words, with the version in front only if the PR has the `Release` label: `v1.3.0: Site Code screen for head, body and footer code`.  PR titles become the release notes, so write them for the people who'll read those.  The body follows the repo's PRs (see `gh pr view 4` for one):

- A **Summary** section: bullets on what changed, especially behavior changes on the front end or in the admin.  If it has the `Release` label, say that merging publishes the release, and what else goes out with it.
- A **Notes for review** section, when there's something to say: security reasoning, anything the review flagged that was left on purpose, open questions.
- A **Testing** section: the check results (syntax, PHPCS, PHPStan, and the smoke test if you ran it), and what was tried on a local site and how (WordPress and PHP version, Beaver Builder/Themer active or not).  Then a "Not tested:" line for what wasn't.  If nothing was tried in a browser, say so plainly.
- End with the attribution line the session tells you to use for pull requests, if any.

On an existing PR, push the commits and, if the scope grew, update the body with `gh pr edit --body-file -`.  If the user said yes to a release, add the label with `gh pr edit --add-label Release`.

With the label on, the Release workflow adds a "Version is ready to release" check, which fails if the Version isn't newer than the latest release.

Never merge the PR, and never create a release or tag yourself.

## 6. Hand off

Tell the user, briefly:

- The PR link, and whether merging it will publish a release (and which version).
- What shipped, and any changed files you left alone because they weren't this session's.
- What the review found, one line each: what was wrong and whether it was fixed or left (and why).
- What the checks showed, and what was or wasn't tried on a site.
- To type `/ship` if they want it watched for the Checks workflow, review comments and conflicts.  You can't start /ship or /steward yourself - they only run from a line the user types.  `gh pr checks` shows how the workflow is doing.
