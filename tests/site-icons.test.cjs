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
  const helper = main.match(/function icon\(name\)\s*\{[^\n]+\}/)[0];
  const context = vm.createContext({});
  vm.runInContext(helper, context);
  for (const name of ['mouse', 'keyboard', 'headset', 'bluetooth', 'gamepad', 'receiver24g', 'pin']) {
    const markup = context.icon(name);
    assert.match(markup, /^<svg\b/);
    assert.ok(markup.includes('href="#icon-' + name + '"'));
    assert.ok(symbols.has('icon-' + name));
  }
});
