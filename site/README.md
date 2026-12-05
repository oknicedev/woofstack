# WoofStack landing page

One self-contained page (`index.html`, no outside requests) with a playable mini version of the app.

| File | What it is |
|---|---|
| `index.html` | The page. Hand-written HTML, CSS and JS; the oknice.dev footer fonts are inlined subsets. |
| `og.jpg` | Social preview (1200×630), drawn by `swift scripts/assets/draw.swift og`. |
| `install.sh` | Copy of `install.sh` in the repo root, served at `https://woofstack.oknice.dev/install.sh`. |
| `build.mjs` | Refreshes the `install.sh` copy and sanity-checks the page (footer mark, installer URL, no outside requests). |

Preview: `python3 -m http.server 4176 --directory site`, then open http://localhost:4176.

Deploy: pushing to `main` deploys through Cloudflare Workers Builds (config in `wrangler.jsonc`,
build command `node site/build.mjs`). `site/.assetsignore` keeps everything except `index.html`,
`og.jpg` and `install.sh` off the site. Check afterwards:
`curl -fsSL https://woofstack.oknice.dev/install.sh | head -3`.

Keep the root `install.sh`: the v1.0 and v1.1 DMG read-mes and release notes fetch it from
`raw.githubusercontent.com/oknicedev/woofstack/main/install.sh`.

## The demo

- The screenshots are drawn in SVG and made up; app names are only examples. Nothing leaves the browser.
- The search understands, in miniature, what the app's search does: kinds (and words like “receipts”), `app:`, `kind:`,
  `#tag`, `has:link`, `is:fav`, `"phrases"` and dates (`today`, `yesterday`, `this week`, `last week`, `this month`).
- **S** takes a screenshot, **Space** previews, arrow keys move the selection, **/** focuses search.
