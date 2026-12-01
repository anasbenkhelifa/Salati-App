# AI agent testers (mobile-agent-testers)

[mobile-agent-testers](https://github.com/pierridotite/mobile-agent-testers)
runs Claude agents on Android emulators in GitHub Actions. Each one plays a
persona (Arabic RTL, 200% text, tablet, small phone, dark mode, flaky network,
colour-blindness filter…), goes through the app and writes a bug report with
screenshots. The brief in [salati-agent-brief.md](salati-agent-brief.md)
walks every Salati feature.

## One-time setup (5 minutes, works from a phone browser)
1. On https://github.com/pierridotite/mobile-agent-testers tap **Use this
   template → Create a new repository**, name it `salati-testers`.
   **Public** is free (GitHub's runners cost nothing for public repos); the
   reports are encrypted either way.
2. In the new repo: **Settings → Secrets and variables → Actions → New
   repository secret**, add:
   - `ARTIFACT_PASSPHRASE`: any long random text;
   - `CLAUDE_CODE_OAUTH_TOKEN` (Claude Pro/Max: run `claude setup-token` on a
     computer) **or** `ANTHROPIC_API_KEY` (pay per use).
3. Give the Claude GitHub app access to `salati-testers` (GitHub → Settings →
   Applications → Claude → Repository access), then ask Claude Code to "run
   the agent testers": it adds this brief and its results key to the repo,
   starts the run and fixes what the testers find.

## Running it yourself
Copy `salati-agent-brief.md` to `briefs/salati.md` in the testers repo, run
`./setup.sh` once on a computer (creates your results key), then:

```bash
gh workflow run agent-testers.yml -f source_repo=anasbenkhelifa/salati-app \
  -f ref=<branch> -f app_id=app.salati.prayer -f brief=briefs/salati.md \
  -f android_personas=all -f ios_personas=none
bash scripts/collect.sh <run id>    # decrypts the reports into runs/<id>/
```

A free first look with no model: `-f map=robot -f android_personas=malik`
maps every screen it can reach (`python3 scripts/dashboard.py runs/<id>`).
Cost with a model: about $0.15–0.55 per phone; ten Android phones take about
20–40 minutes.
