# BakeStead

BakeStead is the Farmers' Market brand of the Homestead Network Corporation.

Under the BakeStead table you will find herbs, breads, baked goodies, and other cottage foods — grown and made across our homesteads and sold at local markets.

"BakeStead" is a trademark of the Homestead Network Corporation and available for franchise under license. Unauthorized use is prohibited.

## Astro base (focused production)

This repository holds the Astro v7 static source on `main` and publishes the
built site from the `gh-pages` branch root (with `CNAME=bakestead.com` and an
empty `.nojekyll`). Never commit built output to the `main` root.

### Publishing (every merge to main goes live)

The `publish-gh-pages` job in `.gitlab-ci.yml` runs on each push pipeline of
`main` after lint (check + build), tests, SAST and the licence scan pass. It
builds `dist/` and runs `scripts/publish-gh-pages.sh`, which checks the
publishing contract (`index.html`, `CNAME` = `bakestead.com`, empty
`.nojekyll`) and pushes the site to `gh-pages` as one fast-forward commit with a
`Published-From: <main sha>` trailer. A build whose commit is no longer the tip
of `main` pushes nothing (the newer pipeline publishes), and an unchanged site
pushes nothing. The GitLab push mirror carries `gh-pages` to GitHub, which
serves https://bakestead.com from it. Never push `gh-pages` by hand.

- Credential: the job's own `CI_JOB_TOKEN`; the project setting
  `ci_push_repository_for_job_token_allowed` is declared in
  FocusApiary/infrastructure (`gitlab-ci-baseline`).
- DNS (Cloudflare zone `bakestead.com`) and the GitHub Pages settings belong to
  FocusApiary/infrastructure, not this repository.
- Test: `sh scripts/test-publish-gh-pages.sh` (CI runs it as `TEST_COMMANDS`).

- Stack: Astro `7.3.1` pinned, `output: 'static'`, prerendered, no adapter, no WordPress.
- Composition: `src/pages/index.astro` preserves the approved header, the
  four-cell Herbs / Breads / Goodies / Cottage Foods grid (driven by the strict
  `categories` collection in `src/content.config.ts`), and the trademark footer.
- Source layout: `src/pages`, `src/layouts`, `src/components`,
  `src/content.config.ts` + `src/content/categories`, `src/assets` (four
  original SVG placeholders), `public/` (`CNAME`, `favicon.svg`, `.nojekyll` only).
- Media provenance: `.astro-magazine/media/manifest.json`. Base ships original
  artwork only; any future photographic placeholder must be CC-licensed with
  provenance recorded before use.
- Transition note: the legacy static `index.html` at the `main` root stays in
  place until the `gh-pages` cutover is confirmed live; then it retires in a
  follow-up so there is no gap in serving.

### Verify

```sh
npm ci
npm run check
npm run build
```

Serve `dist/` locally (e.g. `python3 -m http.server -d dist 8000`) and check
`dist/index.html` at 390px and 1440px, keyboard-only, JavaScript disabled, with
no horizontal overflow.
