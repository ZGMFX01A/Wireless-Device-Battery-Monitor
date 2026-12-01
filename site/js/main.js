// SPDX-FileCopyrightText: 2026 ZGMFX01A
// SPDX-License-Identifier: LicenseRef-Wireless-Device-Battery-Monitor
// See LICENSE in the repository root for the full terms.
'use strict';
const $ = (selector, root = document) => root.querySelector(selector);
const $$ = (selector, root = document) => [...root.querySelectorAll(selector)];
const root = document.documentElement;
const reducedMotion = matchMedia('(prefers-reduced-motion: reduce)');
const REPO = 'https://github.com/ZGMFX01A/Wireless-Device-Battery-Monitor';
const LANG_NAMES = {zh:'中文', en:'EN', ru:'RU'};
const htmlEscape = value => String(value).replace(/[&<>"']/g, c => ({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[c]));
function storePreference(key, value) { try { localStorage.setItem(key, value); } catch { /* Storage can be blocked in private browsing. */ } }
function readPreference(key) { try { return localStorage.getItem(key); } catch { return null; } }
function icon(name) { return `<svg class="ico i-${name}" viewBox="0 0 24 24" aria-hidden="true" focusable="false"><use href="#icon-${name}"></use></svg>`; }
const initialDevices = () => [
  {id:'mouse',name:'G PRO X SUPERLIGHT',brand:'Logitech',level:72,charging:false,offline:false,pinned:true,category:'mouse'},
  {id:'keyboard',name:'ROG Azoth',brand:'ROG',level:35,charging:true,offline:false,pinned:true,category:'keyboard'},
  {id:'headset',name:'Bluetooth Headset',brand:'Bluetooth',level:64,charging:false,offline:false,pinned:false,category:'bluetooth'}
];
let devices = initialDevices();
let selected = 'mouse';
let trayStyle = 'capsule';
let priority = 'mouse';
let low = 20;
let alertLevels = new Map();
let previewKind = 'flyout';
let comparing = false;
let category = 'all';
let showAllDevices = false;
let toastTimer;
let demoMessageTimer;
const selectedDevice = () => devices.find(d => d.id === selected);
function tone(d) { return d.offline ? 'offline' : d.charging ? 'charging' : d.level < 20 ? 'critical' : d.level < 50 ? 'warning' : 'normal'; }
function status(d) { return appText(d.offline ? 'device.offline' : d.charging ? 'device.charging_short' : 'device.online'); }
function glyph(d, style = trayStyle) {
  const value = d.offline ? '–' : d.level;
  return `<span class="battery-glyph ${style}" style="--level:${d.level}%"><b>${value}</b></span>`;
}
function trayDevice() {
  const online = devices.filter(d => !d.offline);
  if (!online.length) return {...devices[0],offline:true};
  if (priority === 'lowest') return online.reduce((a,b) => a.level <= b.level ? a : b);
  return online.find(d => priority === 'bluetooth' ? d.category === 'bluetooth' : d.id === priority) || online[0];
}
function pinnedContent(items) {
  return items.map(d => `<span class="pinned-device" title="${htmlEscape(d.name)}">${icon(d.id)}<span>${d.offline ? '–' : d.level+'%'}</span></span>`).join('');
}
function tooltipContent() {
  return devices.map(d => `<div class="tip-row"><span>${htmlEscape(d.name)}</span><b>${d.offline ? htmlEscape(appText('device.offline')) : d.level+'%'}</b></div>`).join('');
}
function renderDemo() {
  $('#fly-list').innerHTML = devices.map(d => `<article class="device-card" data-device="${d.id}" data-tone="${tone(d)}">
    <div class="device-top"><span class="device-brand">${htmlEscape(d.brand)}</span><span class="device-status">${htmlEscape(status(d))}</span><button class="device-pin ${d.pinned ? 'is-active' : ''}" data-pin="${d.id}" aria-pressed="${d.pinned}" aria-label="${htmlEscape(t('demo.pin'))}: ${htmlEscape(d.name)}">${icon('pin')}</button></div>
    <div class="device-main"><span class="device-name">${htmlEscape(d.name)}</span><span class="device-value">${d.offline ? '–' : d.level}<small>${d.offline ? '' : '%'}</small></span></div>
    <div class="device-meter"><span style="width:${d.offline ? 0 : d.level}%"></span></div>
    <div class="device-foot"><span>${htmlEscape(appText('device.'+(d.id === 'headset' ? 'bluetooth' : d.id)))}</span><span>${d.offline ? '–' : htmlEscape(appText('device.updated_at').replace('{time}','22:16'))}</span></div></article>`).join('');
  const d = selectedDevice();
  $('#batt-range').value = d.level;
  $('#batt-out').value = d.level+'%';
  $('#charge-btn').setAttribute('aria-pressed', d.charging);
  $('#offline-btn').setAttribute('aria-pressed', d.offline);
  $('#pin-btn').setAttribute('aria-pressed', d.pinned);
  $$('#dev-seg button').forEach(b => { b.classList.toggle('is-active',b.dataset.device === selected); b.setAttribute('aria-pressed',b.dataset.device === selected); });
  $('#tray-icon').innerHTML = glyph(trayDevice());
  $('#tb-widget').innerHTML = pinnedContent(devices.filter(d => d.pinned));
  $('#tray-tip').innerHTML = tooltipContent();
  $('#mb-widget').innerHTML = pinnedContent(devices.slice(0,2));
  $('#mb-tray').innerHTML = glyph(trayDevice());
  $('#mb-tip').innerHTML = tooltipContent();
  $$('#viz-tray .ts').forEach(el => { $('.ts-icon',el).innerHTML = glyph(d,el.dataset.style); el.classList.toggle('is-active',el.dataset.style === trayStyle); el.setAttribute('aria-pressed',el.dataset.style === trayStyle); });
  syncSegments('#style-seg','style',trayStyle);
}
function syncSegments(selector, key, value) {
  $$('button',$(selector)).forEach(b => { const active = b.dataset[key] === String(value); b.classList.toggle('is-active',active); b.setAttribute('aria-pressed',active); });
}
function setFlyout(open) {
  $('#flyout').classList.toggle('is-open',open);
  $('#flyout').inert = !open;
  $('#tray-icon').setAttribute('aria-expanded',open);
  $('#tray-tip').classList.remove('is-open');
  $('#tray-menu').classList.remove('is-open');
}
function demoMessage(key) {
  clearTimeout(demoMessageTimer);
  $('#desk-hint').textContent = t(key);
  demoMessageTimer = setTimeout(() => { $('#desk-hint').textContent = t('demo.hint'); },4500);
}
function notifyLow(d) {
  if (d.offline || d.charging || d.level === 0 || !low) return;
  const old = alertLevels.get(d.id) ?? 101;
  if (d.level > low) { if (old <= low) alertLevels.set(d.id,d.level); return; }
  if (!(old > low || (d.level < old && (d.level <= 5 || old - d.level >= 5)))) return;
  alertLevels.set(d.id,d.level);
  $('#toast-text').textContent = d.name+' · '+d.level+'%';
  $('#toast').classList.add('is-open');
  clearTimeout(toastTimer);
  toastTimer = setTimeout(() => $('#toast').classList.remove('is-open'),3500);
}
function setDemoTheme(theme) {
  $('#desk').dataset.dtheme = theme;
  syncSegments('#dtheme-seg','dtheme',theme);
}
function shotPath(kind, theme) {
  return 'assets/shots/preview-'+(locale === 'zh' ? '' : 'en-')+theme+'-'+kind+(locale === 'zh' ? '.png' : '.jpg');
}
function updateShots() {
  $$('.theme-shot').forEach(img => { img.src = shotPath(img.dataset.shot, root.dataset.theme); img.alt = t('shots.'+img.dataset.shot); });
  $('#ba-light').src = shotPath(previewKind,'light');
  $('#ba-dark').src = shotPath(previewKind,'dark');
  $('#ba-light').alt = appText('settings.theme.light')+' · '+t('pv.tab.'+previewKind);
  $('#ba-dark').alt = appText('settings.theme.dark')+' · '+t('pv.tab.'+previewKind);
  $('#ba').dataset.kind = previewKind;
  $('#ba').classList.toggle('comparing',comparing);
}
function setTheme(theme) {
  root.dataset.theme = theme;
  $('#meta-theme').content = theme === 'dark' ? '#090c0e' : '#f7faf9';
  $('#theme-btn').setAttribute('aria-pressed',theme === 'light');
  setDemoTheme(theme);
  updateShots();
  storePreference('wdbm-theme',theme);
}
function translateAttributes(selector, attr, lookup) {
  $$(selector).forEach(el => el.getAttribute(attr).split(';').forEach(pair => {
    const [name,key] = pair.split(':');
    el.setAttribute(name,lookup(key));
  }));
}
function setLanguage(lang) {
  locale = lang;
  root.lang = {zh:'zh-CN',en:'en',ru:'ru'}[lang];
  $$('[data-i18n]').forEach(el => el.textContent = t(el.dataset.i18n));
  $$('[data-app]').forEach(el => el.textContent = appText(el.dataset.app));
  translateAttributes('[data-i18n-attr]','data-i18n-attr',t);
  translateAttributes('[data-app-attr]','data-app-attr',appText);
  $('#lang-current').textContent = LANG_NAMES[lang];
  $$('[data-lang]').forEach(b => b.setAttribute('aria-current',b.dataset.lang === lang));
  $('#dev-seg').innerHTML = ['mouse','keyboard','headset'].map(id => `<button class="seg-item" aria-pressed="false" data-device="${id}">${icon(id)}<span class="sr-only">${htmlEscape(t('dv.'+id))}</span></button>`).join('');
  const cats = ['all','mouse','keyboard','headset','gamepad','bluetooth'];
  $('#dv-cats').innerHTML = cats.map(id => `<button class="chip ${category === id ? 'is-active' : ''}" aria-pressed="${category === id}" data-category="${id}">${htmlEscape(t('dv.'+id))}</button>`).join('');
  $('#issue-btn').href = REPO+'/issues/new?template=device-support.'+{zh:'zh-CN',en:'en',ru:'ru'}[lang]+'.yml';
  $('#av-toast-text').textContent = appText('settings.low_battery.title')+' · 19%';
  if (!$('#pv-name').dataset.edited) $('#pv-name').value = t('f.pers.sample');
  $$('#pv-icons button').forEach(b => b.setAttribute('aria-label',b.dataset.icon === 'receiver24g' ? t('demo.receiver') : t('dv.'+b.dataset.icon)));
  updateShots();
  renderDevices();
  renderDemo();
  storePreference('wdbm-lang',lang);
  document.title = (lang === 'zh' ? '无线设备电量监控' : 'Wireless Device Battery Monitor')+' · '+t('hero.title.line1')+' '+t('hero.title.line2');
}
function renderDevices() {
  const query = $('#dv-search').value.trim().toLocaleLowerCase();
  const filtered = DEVICES.filter(d => (category === 'all' || d.categories.includes(category)) && [d.brand,d.models,d.protocol,d.aliases,...(d.localized || [])].join(' ').toLocaleLowerCase().includes(query));
  const visible = !showAllDevices && !query && category === 'all' ? filtered.slice(0, 6) : filtered;
  $('#dv-more').hidden = !!query || category !== 'all';
  $('#dv-more').textContent = t(showAllDevices ? 'dv.less' : 'dv.more').replace('{count}',DEVICES.length);
  $('#dv-more').setAttribute('aria-expanded',showAllDevices);
  $('#dv-grid').innerHTML = visible.map(d => `<article class="device-entry"><div class="entry-head">${icon(d.categories[0])}<h3>${htmlEscape(d.brand)}</h3></div><p class="entry-models">${htmlEscape(d.localized ? d.localized[LANG_INDEX[locale]] : d.models)}</p><p class="entry-protocol">${htmlEscape(d.protocol)}</p><p class="entry-note ${d.pending ? 'pending' : ''}">${htmlEscape(t(d.pending ? 'dv.pending' : d.note || 'dv.registered'))}</p></article>`).join('');
  $('#dv-count').textContent = t('dv.count').replace('{count}',filtered.length);
  $('#dv-empty').hidden = filtered.length > 0;
  $('#dv-grid').hidden = filtered.length === 0;
}
function onSegment(selector, dataKey, handler) {
  $(selector).addEventListener('click',e => {
    const b = e.target.closest('button[data-'+dataKey+']');
    if (b) handler(b.dataset[dataKey],b);
  });
}
$('#theme-btn').addEventListener('click',() => setTheme(root.dataset.theme === 'dark' ? 'light' : 'dark'));
function languageMenu(open) { $('#lang-menu').hidden = !open; $('#lang-btn').setAttribute('aria-expanded',open); }
$('#lang-btn').addEventListener('click',() => { const open = $('#lang-menu').hidden; languageMenu(open); if(open) $('[data-lang="'+locale+'"]').focus(); });
$$('[data-lang]').forEach(b => b.addEventListener('click',() => { setLanguage(b.dataset.lang); languageMenu(false); $('#lang-btn').focus(); }));
document.addEventListener('click',e => { if (!e.target.closest('#lang')) languageMenu(false); if (!e.target.closest('#tray-icon,#tray-menu')) $('#tray-menu').classList.remove('is-open'); });
onSegment('.stage-tabs','stage',(value,b) => {
  $$('[data-stage]').forEach(el => { const active=el===b; el.classList.toggle('is-active',active); el.setAttribute('aria-selected',active); el.tabIndex=active?0:-1; });
  $$('[data-pane]').forEach(el => { el.classList.toggle('is-active',el.dataset.pane === value); el.hidden=el.dataset.pane !== value; });
});
onSegment('#dev-seg','device',value => { selected=value; renderDemo(); });
$('#batt-range').addEventListener('input',e => { selectedDevice().level=Number(e.target.value); renderDemo(); notifyLow(selectedDevice()); });
for (const [id,key] of [['charge-btn','charging'],['offline-btn','offline'],['pin-btn','pinned']]) {
  $('#'+id).addEventListener('click',() => {
    const d=selectedDevice(); d[key]=!d[key];
    if (key === 'charging' && d.charging) d.offline=false;
    if (key === 'offline' && d.offline) d.charging=false;
    $('#toast').classList.remove('is-open');
    renderDemo(); notifyLow(d);
  });
}
$('#fly-list').addEventListener('click',e => { const b=e.target.closest('[data-pin]'); if(b){ const d=devices.find(d=>d.id===b.dataset.pin); d.pinned=!d.pinned; renderDemo(); } });
onSegment('#style-seg','style',value=>{trayStyle=value;renderDemo();});
onSegment('#low-seg','low',value=>{low=Number(value);syncSegments('#low-seg','low',low);$('#toast').classList.remove('is-open');notifyLow(selectedDevice());});
onSegment('#dtheme-seg','dtheme',setDemoTheme);
$('#prio-sel').addEventListener('change',e=>{priority=e.target.value;renderDemo();});
$('#glass-range').addEventListener('input',e=>{ const value=Number(e.target.value); $('#glass-out').value=value; $('#desk').style.setProperty('--glass',String(.98-value*.004)); });
$('#tray-icon').setAttribute('aria-controls','flyout');
$('#tray-icon').addEventListener('click',()=>setFlyout(!$('#flyout').classList.contains('is-open')));
$('#tray-icon').addEventListener('mouseenter',()=>$('#tray-tip').classList.add('is-open'));
$('#tray-icon').addEventListener('mouseleave',()=>$('#tray-tip').classList.remove('is-open'));
$('#tray-icon').addEventListener('focus',()=>$('#tray-tip').classList.add('is-open'));
$('#tray-icon').addEventListener('blur',()=>$('#tray-tip').classList.remove('is-open'));
$('#tray-icon').addEventListener('contextmenu',e=>{e.preventDefault();$('#tray-tip').classList.remove('is-open');$('#tray-menu').classList.toggle('is-open');if($('#tray-menu').classList.contains('is-open')) $('#tray-menu button').focus();});
$('#fly-close').addEventListener('click',()=>{setFlyout(false);$('#tray-icon').focus();});
function openDemoSettings(){ $('.demo-details').open=true;demoMessage('demo.settings');$('#style-seg button').focus(); }
$('#fly-settings').addEventListener('click',openDemoSettings);
$('#fly-refresh').addEventListener('click',()=>demoMessage('demo.scan'));
$('#demo-actions').addEventListener('click',e=>{if(e.target.closest('button')) demoMessage(e.target.closest('button')===$('#demo-actions button')?'demo.scan':'demo.add');});
$('#tray-menu').addEventListener('keydown',e=>{
  if(!['ArrowDown','ArrowUp','Home','End'].includes(e.key)) return;
  const items=$$('#tray-menu button');
  const current=items.indexOf(document.activeElement);
  const next=e.key==='Home'?0:e.key==='End'?items.length-1:(current+(e.key==='ArrowDown'?1:-1)+items.length)%items.length;
  e.preventDefault();items[next].focus();
});
$('#tray-menu').addEventListener('click',e=>{ const action=e.target.closest('[data-act]')?.dataset.act; if(!action)return;$('#tray-menu').classList.remove('is-open');if(action==='settings')openDemoSettings();else if(action==='quit'){setFlyout(false);demoMessage('demo.quit');}else demoMessage('demo.scan'); });
$('#demo-reset').addEventListener('click',()=>{
  devices=initialDevices();selected='mouse';trayStyle='capsule';priority='mouse';low=20;alertLevels.clear();
  $('#prio-sel').value='mouse';syncSegments('#low-seg','low',low);setDemoTheme(root.dataset.theme);
  $('#glass-range').value=25;$('#glass-range').dispatchEvent(new Event('input'));$('#toast').classList.remove('is-open');
  renderDemo();setFlyout(true);demoMessage('demo.resetDone');
});
$$('#viz-tray .ts').forEach(el=>{
  el.tabIndex=0;el.setAttribute('role','button');
  const choose=()=>{trayStyle=el.dataset.style;renderDemo();};
  el.addEventListener('click',choose);el.addEventListener('keydown',e=>{if(e.key==='Enter'||e.key===' '){e.preventDefault();choose();}});
});
$$('[data-mb-layout]').forEach(b=>b.addEventListener('click',()=>{
  const layout=b.dataset.mbLayout;$('#mb-widget').dataset.layout=layout;$('#tb-widget').dataset.layout=layout;
  $$('[data-mb-layout]').forEach(el=>{el.classList.toggle('is-active',el===b);el.setAttribute('aria-pressed',el===b);});
}));
$('#mb-tray').addEventListener('click',()=>$('#mb-tip').classList.toggle('is-open'));
$('#mb-tray').addEventListener('keydown',e=>{if(e.key==='Enter'||e.key===' '){e.preventDefault();$('#mb-tip').classList.toggle('is-open');}});
$('#mb-tray').addEventListener('blur',()=>$('#mb-tip').classList.remove('is-open'));
$('#mb-backdrop').addEventListener('click',e=>{const b=e.currentTarget;const on=b.getAttribute('aria-pressed')!=='true';b.setAttribute('aria-pressed',on);$('#mb-widget').dataset.backdrop=on;$('#tb-widget').dataset.backdrop=on;});
$$('#pv-icons button').forEach(b=>b.addEventListener('click',()=>{ $('#pv-icon').innerHTML=icon(b.dataset.icon); $$('#pv-icons button').forEach(el=>{el.classList.toggle('is-active',el===b);el.setAttribute('aria-pressed',el===b);}); }));
$$('#pv-colors button').forEach(b=>b.addEventListener('click',()=>{ $('#pv-icon').style.color=b.dataset.color;$('#pv-hex').textContent=b.dataset.color;$$('#pv-colors button').forEach(el=>{el.classList.toggle('is-active',el===b);el.setAttribute('aria-pressed',el===b);}); }));
onSegment('#pv-tabs','pv',(value,b)=>{
  if(value==='compare') comparing=!comparing;
  else previewKind=value;
  $$('[data-pv]').forEach(el=>{const active=el.dataset.pv==='compare'?comparing:el.dataset.pv===previewKind;el.classList.toggle('is-active',active);el.setAttribute('aria-pressed',active);});
  updateShots();
});
$('#ba-handle').addEventListener('input',e=>$('#ba').style.setProperty('--split',e.target.value+'%'));
$('#dv-search').addEventListener('input',renderDevices);
$('#dv-more').addEventListener('click',() => { showAllDevices = !showAllDevices; renderDevices(); });
$('#pv-name').addEventListener('input',e => { e.target.dataset.edited = 'true'; });
onSegment('#dv-cats','category',value=>{category=value;$$('[data-category]').forEach(el=>{const active=el.dataset.category===value;el.classList.toggle('is-active',active);el.setAttribute('aria-pressed',active);});renderDevices();});
document.addEventListener('keydown',e=>{
  if(e.key==='Escape'){
    const languageOpen = !$('#lang-menu').hidden;
    const trayMenuOpen = $('#tray-menu').classList.contains('is-open');
    const active = document.activeElement;
    const panelFocused = $('#flyout').contains(active);
    const deskFocused = $('#desk').contains(active);
    const typingOutsideDesk = !deskFocused && active && ['INPUT','TEXTAREA','SELECT'].includes(active.tagName);
    languageMenu(false);
    $('#tray-menu').classList.remove('is-open');
    $('#tray-tip').classList.remove('is-open');
    $('#mb-tip').classList.remove('is-open');
    if(languageOpen) $('#lang-btn').focus();
    else if(trayMenuOpen) $('#tray-icon').focus();
    else if(!typingOutsideDesk && (deskFocused || !active || active === document.body)) {
      setFlyout(false);
      if(panelFocused) $('#tray-icon').focus();
    }
  }
  if(e.key==='/' && !e.ctrlKey && !e.metaKey && !['INPUT','TEXTAREA','SELECT'].includes(document.activeElement.tagName)){e.preventDefault();$('#dv-search').focus();}
  const group=e.target.closest('[role=tablist]');
  if(group && ['ArrowLeft','ArrowRight','Home','End'].includes(e.key)){
    const items=$$('button',group);const index=items.indexOf(e.target);let next;
    if(e.key==='Home')next=0;else if(e.key==='End')next=items.length-1;else next=(index+(e.key==='ArrowRight'?1:-1)+items.length)%items.length;
    e.preventDefault();items[next].focus();items[next].click();
  }
});
// Scroll animation remains progressive enhancement: content is visible without JS.
if(!reducedMotion.matches){
  root.classList.add('motion-ready');
  const observer=new IntersectionObserver(entries=>entries.forEach(entry=>{if(entry.isIntersecting){entry.target.classList.add('is-visible');observer.unobserve(entry.target);}}),{threshold:.06});
  $$('.reveal').forEach(el=>observer.observe(el));
  const counts = new IntersectionObserver(entries => entries.forEach(entry => {
    if (!entry.isIntersecting) return;
    counts.unobserve(entry.target);
    const end = Number(entry.target.dataset.to);
    const start = performance.now();
    function tick(now) {
      const progress = Math.min((now - start) / 650, 1);
      entry.target.textContent = Math.round(end * (1 - (1 - progress) ** 3));
      if (progress < 1 && !reducedMotion.matches) requestAnimationFrame(tick);
      else entry.target.textContent = end;
    }
    requestAnimationFrame(tick);
  }), {threshold: .5});
  $$('.count').forEach(el => counts.observe(el));
}
if(matchMedia('(hover: hover) and (pointer: fine)').matches && !reducedMotion.matches){
  $$('.spot').forEach(el=>{
    let frame;el.addEventListener('pointermove',e=>{cancelAnimationFrame(frame);frame=requestAnimationFrame(()=>{const rect=el.getBoundingClientRect();el.style.setProperty('--mx',(e.clientX-rect.left)+'px');el.style.setProperty('--my',(e.clientY-rect.top)+'px');});});
    el.addEventListener('pointerleave',()=>{cancelAnimationFrame(frame);el.style.removeProperty('--mx');el.style.removeProperty('--my');});
  });
}
// Public API is optional. The anchor already points to Releases if the request fails.
async function loadRelease(){
  try{
    const response=await fetch('https://api.github.com/repos/zgmfx01a/wireless-device-battery-monitor/releases/latest',{signal:AbortSignal.timeout(6000),headers:{Accept:'application/vnd.github+json'}});
    if(!response.ok)return;
    const release=await response.json();
    if(!/^v\d+\.\d+\.\d+$/.test(release.tag_name))return;
    $('#version-text').textContent=release.tag_name;
    $('#version-pill').href=REPO+'/releases/tag/'+release.tag_name;
    const asset=release.assets.find(a=>a.name==='WirelessDeviceBatteryMonitor-'+release.tag_name+'.exe');
    if(!asset)return;
    const url=new URL(asset.browser_download_url);
    if(url.protocol!=='https:' || url.hostname!=='github.com' || !url.pathname.toLowerCase().startsWith('/zgmfx01a/wireless-device-battery-monitor/releases/download/'))return;
    $('#download-btn').href=url.href;
    if(asset.size>0)$('#dl-meta').textContent=(asset.size/1024/1024).toFixed(1)+' MB';
  }catch{/* Offline, rate-limited or blocked: the Releases link remains usable. */}
}
const browserLang = (navigator.language || '').toLowerCase();
const preferred=readPreference('wdbm-lang') || (browserLang.startsWith('zh')?'zh':browserLang.startsWith('ru')?'ru':'en');
$('#av-num').textContent='19';$('#av-fill').style.width='19%';
syncSegments('#low-seg','low',low);
setLanguage(['zh','en','ru'].includes(preferred)?preferred:'zh');
setTheme(root.dataset.theme);
setFlyout(true);
loadRelease();
