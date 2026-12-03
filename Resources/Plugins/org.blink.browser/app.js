'use strict';
const el = id => document.getElementById(id);
const history = []; let cursor = 0, draft = '';
function line(type, text) {
  const output = el('output'), node = document.createElement('div');
  node.className = 'line ' + type; node.textContent = String(text).slice(0,8192);
  const bottom = output.scrollHeight - output.clientHeight - output.scrollTop < 24;
  if (output.childElementCount >= 500) output.firstElementChild.remove();
  output.append(node); if (bottom) output.scrollTop = output.scrollHeight;
}
window.browserEvent = event => {
  if (!event || !['log','result','error','navigation'].includes(event.type)) return;
  if (event.type === 'navigation') {
    el('url').value = event.text;
    if (!el('preserve').checked) el('output').replaceChildren();
  }
  line(event.type,event.text);
};
function send(action,value='') {
  try { window.webkit.messageHandlers.browser.postMessage({action,value}); }
  catch { line('error','This host does not provide the browser-console bridge.'); }
}
document.querySelectorAll('[data-action]').forEach(b => b.onclick = () => send(b.dataset.action));
el('clear').onclick = () => el('output').replaceChildren();
el('nav').onsubmit = e => {
  e.preventDefault(); let url = el('url').value.trim(); if (!url) return;
  if (!/^[a-z][a-z0-9+.-]*:/i.test(url) || /^[^/:]+:\d+(?:\/|$)/.test(url)) url='https://'+url;
  try { const u=new URL(url); if (!['https:','http:'].includes(u.protocol) || !u.hostname || u.username || u.password) throw 0; send('go',u.href); }
  catch { line('error','Enter an HTTP or HTTPS address without embedded credentials.'); }
};
el('command').onsubmit = e => {
  e.preventDefault(); const input=el('code'), code=input.value.trim(); if (!code) return;
  if(history.at(-1)!==code) history.push(code); if(history.length>100) history.shift();
  cursor=history.length; draft=''; line('command','› '+code); send('eval',code); input.value=''; input.focus();
};
el('code').onkeydown = e => {
  if (!history.length || !['ArrowUp','ArrowDown'].includes(e.key)) return;
  e.preventDefault(); if(cursor===history.length) draft=e.target.value;
  cursor=Math.max(0,Math.min(history.length,cursor+(e.key==='ArrowUp'?-1:1)));
  e.target.value=cursor===history.length?draft:history[cursor];
};
