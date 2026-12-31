#!/usr/bin/env node
import fs from 'node:fs';
import readline from 'node:readline';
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

async function handleWithBrowser(browser, req) {
  const { action, parameters = {} } = req;
  const url = parameters.url;
  if (!url) {
    return { ok: false, error: 'Missing url parameter' };
  }

  const context = await browser.newContext();
  try {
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
      return {
        ok: true,
        summary: `Loaded '${title}' with ${elements.length} accessible elements via Playwright DOM.`,
        output: { title, url, element_count: String(elements.length), elements_json: JSON.stringify(elements) },
      };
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
      return {
        ok: true,
        summary: `Filled ${Object.keys(fields).length} form field(s) via Playwright ARIA labels: ${statusText}`,
        output: { title, status: String(statusText || ''), fields_filled: String(Object.keys(fields).length) },
      };
    }

    return { ok: false, error: `Unsupported browser action: ${action}` };
  } finally {
    await context.close();
  }
}

function handleLocalFallback(req) {
  const { parameters = {} } = req;
  const url = parameters.url || '';
  if (url.startsWith('file://')) {
    const filePath = url.replace('file://', '');
    if (!fs.existsSync(filePath)) {
      return { ok: false, error: `Local file not found: ${filePath}` };
    }
    const html = fs.readFileSync(filePath, 'utf8');
    const titleMatch = html.match(/<title>(.*?)<\/title>/i);
    const title = titleMatch ? titleMatch[1] : 'Local Page';
    const inputCount = (html.match(/<(input|select|button|textarea)\b/gi) || []).length;
    return {
      ok: true,
      summary: `Parsed local DOM '${title}' (${inputCount} controls; install playwright-core for live Chromium).`,
      output: { title, url, element_count: String(inputCount), engine: 'local_dom_fallback' },
    };
  }
  return { ok: false, error: 'Playwright runtime not installed. Run: cd services/browser && npm install' };
}

async function runPersistentWorker() {
  const pw = loadPlaywright();
  let browser = null;

  async function ensureBrowser() {
    if (!pw) return null;
    if (!browser || !browser.isConnected()) {
      const executablePath = findChromiumExecutable();
      browser = await pw.chromium.launch({
        headless: true,
        executablePath,
        args: ['--no-sandbox', '--disable-dev-shm-usage'],
      });
    }
    return browser;
  }

  const rl = readline.createInterface({ input: process.stdin, crlfDelay: Infinity });
  for await (const line of rl) {
    const trimmed = line.trim();
    if (!trimmed) continue;
    let req;
    try {
      req = JSON.parse(trimmed);
    } catch (e) {
      process.stdout.write(JSON.stringify({ ok: false, error: `Invalid JSON: ${e.message}` }) + '\n');
      continue;
    }
    if (req.action === 'worker.shutdown') {
      process.stdout.write(JSON.stringify({ ok: true, summary: 'Shutting down warm browser worker.' }) + '\n');
      break;
    }
    try {
      const activeBrowser = await ensureBrowser();
      const resp = activeBrowser ? await handleWithBrowser(activeBrowser, req) : handleLocalFallback(req);
      process.stdout.write(JSON.stringify(resp) + '\n');
    } catch (err) {
      process.stdout.write(JSON.stringify({ ok: false, error: String(err?.message || err) }) + '\n');
    }
  }

  if (browser) {
    await browser.close().catch(() => {});
  }
}

async function runOneShot() {
  const chunks = [];
  for await (const chunk of process.stdin) chunks.push(chunk);
  const raw = Buffer.concat(chunks).toString('utf8').trim();
  if (!raw) {
    process.stdout.write(JSON.stringify({ ok: false, error: 'Empty IPC request' }) + '\n');
    return;
  }
  const req = JSON.parse(raw);
  const pw = loadPlaywright();
  if (!pw) {
    process.stdout.write(JSON.stringify(handleLocalFallback(req)) + '\n');
    return;
  }
  const browser = await pw.chromium.launch({
    headless: true,
    executablePath: findChromiumExecutable(),
    args: ['--no-sandbox', '--disable-dev-shm-usage'],
  });
  try {
    const resp = await handleWithBrowser(browser, req);
    process.stdout.write(JSON.stringify(resp) + '\n');
  } finally {
    await browser.close();
  }
}

const isWorkerMode = process.argv.includes('--worker');
(isWorkerMode ? runPersistentWorker() : runOneShot()).catch((err) => {
  process.stdout.write(JSON.stringify({ ok: false, error: String(err?.message || err) }) + '\n');
  process.exit(1);
});
