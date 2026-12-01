// SPDX-FileCopyrightText: 2026 ZGMFX01A
// SPDX-License-Identifier: LicenseRef-Wireless-Device-Battery-Monitor
// See LICENSE in the repository root for the full terms.
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');
const { test } = require('node:test');
const site = path.join(__dirname, '..', 'site');
const html = fs.readFileSync(path.join(site, 'index.html'), 'utf8');
const css = fs.readFileSync(path.join(site, 'css', 'style.css'), 'utf8');
const main = fs.readFileSync(path.join(site, 'js', 'main.js'), 'utf8');
const symbols = new Set([...html.matchAll(/<symbol\b[^>]*\bid="([^"]+)"/g)].map(match => match[1]));

test('every shared icon has a same-document symbol, not an external file mask', () => {
  for (const file of fs.readdirSync(path.join(site, 'assets', 'icons'))) {
    assert.ok(symbols.has('icon-' + path.basename(file, '.svg')), file);
  }
  assert.doesNotMatch(css, /mask\s*:\s*var\(--icon\)/);
  assert.doesNotMatch(main, /const iconSheet\s*=/);
});

test('static icons reference local symbols and retain inherited colors', () => {
  assert.doesNotMatch(html, /<i\b[^>]*class="[^"]*\bico\b/);
  const icons = [...html.matchAll(/<svg\b[^>]*class="[^"]*\bico\b[^>]*>([\s\S]*?)<\/svg>/g)];
  assert.ok(icons.length > 10);
  for (const [, content] of icons) {
    const target = content.match(/<use\b[^>]*href="#([^"]+)"/);
    assert.ok(target && symbols.has(target[1]), content);
  }
  assert.match(css, /\.ico\s*\{[^}]*stroke:\s*currentColor/);
});

test('dynamic taskbar, picker and device icons use the same local symbols', () => {
  const start = main.indexOf('function icon(name)');
  assert.ok(start >= 0, 'icon(name) helper not found');
  const open = main.indexOf('{', start);
  assert.ok(open > start, 'icon(name) body not found');
  let depth = 0;
  let end = -1;
  let quote = null;
  for (let i = open; i < main.length; i += 1) {
    const ch = main[i];
    if (quote) {
      if (ch === '\\') {
        i += 1;
      } else if (ch === quote) {
        quote = null;
      }
      continue;
    }
    if (ch === '`' || ch === '"' || ch === "'") {
      quote = ch;
    } else if (ch === '{') {
      depth += 1;
    } else if (ch === '}') {
      depth -= 1;
      if (depth === 0) {
        end = i;
        break;
      }
    }
  }
  assert.ok(end > open, 'unterminated icon(name) helper');
  const helper = main.slice(start, end + 1);
  const context = vm.createContext({});
  vm.runInContext(helper, context);
  const devicesCtx = vm.createContext({});
  vm.runInContext(
    fs.readFileSync(path.join(site, 'js', 'devices.js'), 'utf8') + '\nthis.DEVICES = DEVICES;',
    devicesCtx,
  );
  const names = new Set(['mouse', 'keyboard', 'headset', 'bluetooth', 'gamepad', 'receiver24g', 'pin']);
  for (const entry of devicesCtx.DEVICES) {
    names.add(entry.categories[0]);
  }
  for (const name of names) {
    const markup = context.icon(name);
    assert.match(markup, /^<svg\b/);
    assert.ok(markup.includes('href="#icon-' + name + '"'));
    assert.ok(symbols.has('icon-' + name), `missing symbol icon-${name}`);
  }
});

test('i18n keys match across zh/en/ru and local relative assets exist with exact casing', () => {
  const i18nCtx = vm.createContext({});
  vm.runInContext(
    fs.readFileSync(path.join(site, 'js', 'i18n.js'), 'utf8') +
      '\nthis.ZH = ZH; this.TRANSLATIONS = TRANSLATIONS;',
    i18nCtx,
  );
  const zhKeys = Object.keys(i18nCtx.ZH).sort();
  const trKeys = Object.keys(i18nCtx.TRANSLATIONS).sort();
  assert.deepEqual(trKeys, zhKeys);
  for (const key of zhKeys) {
    const pair = i18nCtx.TRANSLATIONS[key];
    assert.equal(pair.length, 2, key);
    assert.ok(i18nCtx.ZH[key] && pair[0] && pair[1], key);
  }
  // 校验 HTML 中所有相对路径本地资源（Linux GitHub Pages 区分大小写）。
  for (const [, rel] of html.matchAll(/\b(?:src|href)="(assets\/[^"]+|css\/[^"]+|js\/[^"]+)"/g)) {
    const parts = rel.split('/');
    let cur = site;
    for (const part of parts) {
      const entries = fs.readdirSync(cur);
      assert.ok(entries.includes(part), `missing or case-mismatched asset: ${rel}`);
      cur = path.join(cur, part);
    }
  }
  // 禁止外链遗漏 noreferrer。
  for (const [tag] of html.matchAll(/<a\b[^>]*target="_blank"[^>]*>/g)) {
    assert.match(tag, /\brel="[^"]*\bnoopener\b[^"]*\bnoreferrer\b[^"]*"/);
  }
});
