#!/usr/bin/env node
import fs from 'node:fs';
import { createRequire } from 'node:module';

const require = createRequire(import.meta.url);

function loadPlaywright() {
  const candidates = [
    'playwright',
    'playwright-core',
    '/opt/nvm/current/lib/node_modules/playwright',
    '/opt/nvm/current/lib/node_modules/playwright-core',
    '/usr/lib/node_modules/playwright',
  ];
  for (const mod of candidates) {
    try {
      return require(mod);
    } catch {}
  }
  return null;
}

function findChromiumExecutable() {
  const candidates = [
    process.env.GLIDE_CHROMIUM_PATH,
    '/opt/chrome/chrome',
    '/usr/bin/chromium',
    '/usr/bin/chromium-browser',
    '/usr/bin/google-chrome',
  ].filter(Boolean);
  for (const p of candidates) {
    if (fs.existsSync(p)) return p;
  }
  // Scan /opt/ms-playwright for bundled chromium
  const pwRoot = '/opt/ms-playwright';
  if (fs.existsSync(pwRoot)) {
    for (const dir of fs.readdirSync(pwRoot)) {
      if (dir.startsWith('chromium')) {
        const chromeLinux = `${pwRoot}/${dir}/chrome-linux/chrome`;
        const headlessLinux = `${pwRoot}/${dir}/chrome-linux/headless_shell`;
        if (fs.existsSync(chromeLinux)) return chromeLinux;
        if (fs.existsSync(headlessLinux)) return headlessLinux;
      }
    }
  }
  return undefined;
}

async function readStdin() {
  const chunks = [];
  for await (const chunk of process.stdin) chunks.push(chunk);
  return Buffer.concat(chunks).toString('utf8').trim();
}

async function main() {
  const raw = await readStdin();
  if (!raw) {
    process.stdout.write(JSON.stringify({ ok: false, error: 'Empty IPC request' }));
    return;
  }
  const req = JSON.parse(raw);
  const { action, parameters = {} } = req;
  const url = parameters.url;
  if (!url) {
    process.stdout.write(JSON.stringify({ ok: false, error: 'Missing url parameter' }));
    return;
  }

  const pw = loadPlaywright();
  if (pw) {
    const executablePath = findChromiumExecutable();
    const browser = await pw.chromium.launch({
      headless: true,
      executablePath,
      args: ['--no-sandbox', '--disable-dev-shm-usage'],
    });
    try {
      const context = await browser.newContext();
      const page = await context.newPage();
      await page.goto(url, { waitUntil: 'domcontentloaded', timeout: 15000 });
      const title = await page.title();

      if (action === 'browser.open_url' || action === 'browser.inspect_dom') {
        const elements = await page.evaluate(() => {
          return Array.from(document.querySelectorAll('a,button,input,select,textarea,[role]')).slice(0, 50).map((el, i) => ({
            id: el.id || `dom_${i}`,
            role: el.getAttribute('role') || el.tagName.toLowerCase(),
            label: el.getAttribute('aria-label') || el.textContent?.trim().slice(0, 60) || el.getAttribute('name') || '',
            enabled: !el.hasAttribute('disabled'),
          }));
        });
        process.stdout.write(JSON.stringify({
          ok: true,
          summary: `Loaded '${title}' with ${elements.length} accessible elements via Playwright DOM.`,
          output: { title, url, element_count: String(elements.length), elements_json: JSON.stringify(elements) },
        }));
        return;
      }

      if (action === 'browser.fill_form') {
        const fields = JSON.parse(parameters.fields_json || '{}');
        for (const [label, value] of Object.entries(fields)) {
          const locator = page.getByLabel(label, { exact: false }).first();
          const tag = await locator.evaluate((el) => el.tagName.toLowerCase());
          if (tag === 'select') {
            await locator.selectOption(String(value));
          } else {
            await locator.fill(String(value));
          }
        }
        const submitBtn = page.getByRole('button', { name: /save|submit/i }).first();
        if (await submitBtn.count() > 0) {
          await submitBtn.click();
        }
        const statusText = await page.locator('#status').textContent().catch(() => 'Filled');
        process.stdout.write(JSON.stringify({
          ok: true,
          summary: `Filled ${Object.keys(fields).length} form field(s) via Playwright ARIA labels: ${statusText}`,
          output: { title, status: String(statusText || ''), fields_filled: String(Object.keys(fields).length) },
        }));
        return;
      }

      process.stdout.write(JSON.stringify({ ok: false, error: `Unsupported browser action: ${action}` }));
    } finally {
      await browser.close();
    }
    return;
  }

  // Fallback for local file:// fixture DOM inspection when playwright npm package is not yet installed in node_modules
  if (url.startsWith('file://')) {
    const filePath = url.replace('file://', '');
    if (!fs.existsSync(filePath)) {
      process.stdout.write(JSON.stringify({ ok: false, error: `Local file not found: ${filePath}` }));
      return;
    }
    const html = fs.readFileSync(filePath, 'utf8');
    const titleMatch = html.match(/<title>(.*?)<\/title>/i);
    const title = titleMatch ? titleMatch[1] : 'Local Page';
    const inputCount = (html.match(/<(input|select|button|textarea)\b/gi) || []).length;
    process.stdout.write(JSON.stringify({
      ok: true,
      summary: `Parsed local DOM '${title}' (${inputCount} controls; install playwright-core for live Chromium).`,
      output: { title, url, element_count: String(inputCount), engine: 'local_dom_fallback' },
    }));
    return;
  }

  process.stdout.write(JSON.stringify({ ok: false, error: 'Playwright runtime not installed. Run: cd services/browser && npm install' }));
}

main().catch((err) => {
  process.stdout.write(JSON.stringify({ ok: false, error: String(err?.message || err) }));
  process.exit(1);
});
