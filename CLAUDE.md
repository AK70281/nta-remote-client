# NTA Remote client apps

NTA's fork of RustDesk: NTA Remote Host, Quick Support, Viewer and Host Setup.
What differs from RustDesk: NTA-MODIFICATIONS.md. RustDesk's coding rules, which also apply here:

@AGENTS.md

## How we work (same in every NTA repo)
1. GitHub is the source of truth. Work in the clone under `~/Dev/<repo>`, never in a copy or zip.
2. Before starting: `git status`, then pull the latest `nta`. Don't discard changes you didn't make.
3. One branch per change (`fix/...`, `feature/...`, `chore/...`), then a pull request. Don't push to `nta`.
4. GitHub Actions does the builds and tests. The change is ready only when its run passes.
5. The owner approves every merge and every release.
6. Downloads for users come from GitHub Releases. Build artifacts are short-lived test builds.
7. Never commit passwords, tokens, customer credentials, or CSVs containing them. Use placeholder data in examples.
8. Say plainly what was tested and what was not.
9. Record lasting decisions here so the next chat has them.

## This project
- **This repo and its build logs are public.** Never add private details: customer or host names, IDs, passwords,
  keys or internal addresses.
- `nta` is our branch. `master` mirrors RustDesk, so don't put NTA work there.
- Open pull requests in this fork against `nta`, never against `rustdesk/rustdesk`. With `gh`, always pass
  `--repo AK70281/nta-remote-client --base nta`, because it can default to the parent repo.
- Merging code to `nta` starts the NTA build. Changes to only Markdown or `docs/` don't.
- Record every change from RustDesk in NTA-MODIFICATIONS.md, and keep the source public (AGPL-3.0).
