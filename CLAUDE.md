# oracle-db-arch

Interactive Oracle architecture site: one self-contained `index.html`, no build step, no dependencies. Content and tabs are described in `README.md`.

**This repository is public.** No personal, customer or environment details (real host names, passwords) in code, scripts or commits.

## Deploy
GitHub Pages publishes the `gh-pages` branch, not `main`. Pushing only `main` changes nothing on the live site:

```
git push origin main
git push origin main:gh-pages
```

Live: https://burakuysal8.github.io/oracle-db-arch/

## Scripts exist twice: keep both in sync
- `resource-manager/*` (except its README) is embedded in `index.html` as JSON in `<script id="rm-data">`.
- `plsql/bulk_update_commit.sql` is embedded in the Bulk Update view.

The site shows the embedded copy, and the Resource Manager overview links to the files. Change both in the same commit. If a limit or plan value changes, also update the tables in `resource-manager/README.md` and in the `overview()` function.

## Editing
- Each view is a `<section class="view">`, routed by URL hash in `route()`: `#step-N`, `#poster`, `#rm`, `#rm-<id>`, `#bulk`. Keep existing links working. A new view needs its section, a top bar entry, a case in `route()` and a line in `README.md`.
- Page text is Turkish with technical terms in English (consumer group, buffer cache, commit). The Transaction Flow view is in English.
- `index.html` has very long lines: search and read ranges, and make targeted edits instead of rewriting the file.
- Target version is Oracle 19c, compatible with 21c/23ai. Scripts must state where they run (PDB or CDB$ROOT, which user).
- Preview: run `python -m http.server` and open http://localhost:8000. The read-only lock keeps the page hidden when it is opened as a file. Check every view after a change.
