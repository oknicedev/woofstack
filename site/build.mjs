// Prepares site/ for deployment: copies the installer from install.sh in the repo root
// (the one source of truth, also linked from the DMG read-me) so
// https://woofstack.oknice.dev/install.sh always matches it, and sanity-checks the page.
// index.html is hand-written and needs no build.
//   node site/build.mjs
import { copyFileSync, readFileSync } from "node:fs";
import { gzipSync } from "node:zlib";
import { fileURLToPath } from "node:url";
import { dirname, join } from "node:path";

const here = dirname(fileURLToPath(import.meta.url));
copyFileSync(join(here, "../install.sh"), join(here, "install.sh"));
const html = readFileSync(join(here, "index.html"), "utf8");
for (const needle of ["https://woofstack.oknice.dev/install.sh", "oknice<span>.</span>dev", "Urbanist OKN", "Atkinson OKN"]) {
  if (!html.includes(needle)) throw new Error(`index.html is missing ${needle}`);
}
if (/<(script|img|iframe)[^>]+src="https?:|<link[^>]+rel="(stylesheet|preload|icon)"[^>]+href="https?:|url\(["']?https?:|fetch\(/.test(html)) throw new Error("index.html loads something from another site");
const kb = n => (n / 1024).toFixed(1);
console.log(`site ready: index.html (${kb(Buffer.byteLength(html))} KB, ${kb(gzipSync(html).length)} KB gzipped), og.jpg, install.sh`);
