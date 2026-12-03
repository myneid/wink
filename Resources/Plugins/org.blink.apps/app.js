 'use strict';
const $ = id => document.getElementById(id), api = blink.apps;
let apps = [], selected = 0, busy = false;
const button = (label, action) => { const b = document.createElement('button'); b.textContent = label; b.disabled = busy; b.onclick = () => run(action); return b; };
let catalog = [], catalogRequest = 0;
const newer = (a, b) => a.localeCompare(b, 'en', {numeric:true}) > 0;
function drawCatalog() {
  $('official').replaceChildren();
  for (const entry of catalog) {
    const installed = apps.find(app => app.id === entry.id);
    const row = document.createElement('div'); row.className = 'app'; row.setAttribute('role','listitem');
    const info = document.createElement('div'); info.className = 'info';
    info.textContent = entry.name + '  v' + entry.version; row.append(info);
    if (!installed || (installed.official && newer(entry.version, installed.version))) {
      row.append(button(installed ? 'Update → ' + entry.version : 'Install', async () => {
        await api.installOfficial(entry.id); await reloadInstalled();
      }));
    } else {
      const status = document.createElement('small');
      status.textContent = installed.official ? 'Installed' : 'Installed from another source';
      row.append(status);
    }
    $('official').append(row);
  }
}
function draw() {
  drawCatalog();
  $('apps').replaceChildren(); selected = Math.max(0, Math.min(selected, apps.length - 1));
  apps.forEach((app, index) => {
    const row = document.createElement('div'); row.className = 'app' + (selected === index ? ' selected' : ''); row.setAttribute('role','listitem');
    row.onclick = () => { selected = index; document.querySelectorAll('#apps .app').forEach((r,i) => r.classList.toggle('selected',i === index)); };
    const info = document.createElement('div'); info.className = 'info'; info.textContent = `${app.name}  v${app.version}`;
    const source = document.createElement('small'); source.textContent = app.source; info.append(source); row.append(info);
    row.append(button('Open ↵', () => api.open(app.id)));
    const project = app.repositoryURL || (app.official && catalog.find(entry => entry.id === app.id)?.repositoryURL);
    if (project) {
      const link = document.createElement('a'); link.href = project;
      link.textContent = 'Open GitHub ↗'; link.rel = 'noopener noreferrer';
      link.setAttribute('aria-label', `Open ${app.name} project on GitHub`); row.append(link);
    }
    if (app.updateVersion) row.append(button(`Update → ${app.updateVersion}`, async () => { await api.update(app.id); await refresh(); }));
    else { const status = document.createElement('small'); status.textContent = app.official ? 'Official plugin' : 'Installed app'; row.append(status); }
    $('apps').append(row);
  });
  ['install','check','refresh'].forEach(id => $(id).disabled = busy);
}
async function reloadInstalled() { apps = await api.list(); draw(); }
async function reloadCatalog() {
  const request = ++catalogRequest;
  $('catalogStatus').textContent = 'Loading official plugins…';
  try {
    const entries = await api.catalog();
    if (request !== catalogRequest) return;
    catalog = entries;
    $('catalogStatus').textContent = entries.length ? '' : 'No official plugins listed.';
  } catch(e) {
    if (request !== catalogRequest) return;
    catalog = [];
    $('catalogStatus').textContent = 'Catalog unavailable: ' + (e.message || e) + '. Installed apps can still be opened.';
  }
  draw();
}
// Fetching the remote catalog must never block opening a local app.
async function refresh() { await reloadInstalled(); void reloadCatalog(); }
async function run(action) { if (busy) return; busy = true; draw(); $('status').textContent = ''; try { await action(); } catch(e) { $('status').textContent = e.message || String(e); } finally { busy = false; draw(); } }
$('refresh').onclick = () => run(refresh);
$('install').onclick = () => run(async () => { await api.install(); await refresh(); });
$('check').onclick = () => run(async () => {
  const messages = [];
  for (const app of apps.filter(a => a.updatable && !a.official)) { try { const changed = await api.check(app.id); messages.push(`${app.name}: ${changed ? 'update available' : 'up to date'}`); } catch(e) { messages.push(`${app.name}: ${e.message || e}`); } }
  await refresh(); $('status').textContent = messages.join('\n') || 'Official plugin updates appear in the catalog above.';
});
document.addEventListener('keydown', event => {
  if (busy || event.metaKey || event.ctrlKey || event.altKey || ['INPUT','TEXTAREA'].includes(event.target.tagName)) return;
  if (event.key === 'ArrowDown' || event.key === 'ArrowUp') { event.preventDefault(); selected += event.key === 'ArrowDown' ? 1 : -1; draw(); }
  if (event.key === 'Enter' && !['BUTTON','A'].includes(event.target.tagName) && apps[selected]) { event.preventDefault(); run(() => api.open(apps[selected].id)); }
  if (event.key.toLowerCase() === 'c') $('check').click();
  if (event.key.toLowerCase() === 'i') $('install').click();
  if (event.key.toLowerCase() === 'u' && apps[selected]?.updateVersion) run(async () => { await api.update(apps[selected].id); await refresh(); });
});
run(refresh);
