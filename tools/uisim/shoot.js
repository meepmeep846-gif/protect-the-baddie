// Screenshot uisim HTML renders with headless Chromium: node shoot.js <out-dir> <file.html>...
// Each html file is shot at the size of its #vp element.
const path = require("path");
let chromium;
try {
  ({ chromium } = require("playwright"));
} catch {
  ({ chromium } = require("/opt/node22/lib/node_modules/playwright"));
}
(async () => {
  const [outDir, ...files] = process.argv.slice(2);
  const browser = await chromium.launch({ executablePath: process.env.CHROMIUM || "/opt/pw-browsers/chromium-1194/chrome-linux/chrome" });
  const page = await browser.newPage();
  for (const f of files) {
    await page.goto("file://" + path.resolve(f));
    await page.evaluate(() => document.fonts.ready);
    const box = await page.$eval("#vp", (el) => ({ w: el.offsetWidth, h: el.offsetHeight }));
    await page.setViewportSize({ width: box.w, height: box.h });
    const out = path.join(outDir, path.basename(f, ".html") + ".png");
    await page.screenshot({ path: out });
    console.log(out);
  }
  await browser.close();
})();
