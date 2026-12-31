// Checks the OSC 7501 program status block (parser, records, handlers).
// The block is shared verbatim with Blink's Resources/term.js, so this can
// check either copy:  node Tests/ProgramStatusChecks.cjs [path/to/file.js]
const fs = require('fs'), vm = require('vm'), assert = require('assert'), path = require('path');
const file = process.argv[2] || path.join(__dirname, '..', 'Resources', 'wink.js');
const text = fs.readFileSync(file, 'utf8');
const start = text.indexOf('// ---- OSC 7501 Program Status');
const end = text.indexOf('// ---- end OSC 7501');
assert(start >= 0 && end > start, 'no OSC 7501 block in ' + file);
const block = text.slice(start, end);
const sent = [], posts = [];
const ctx = {atob, TextDecoder, Uint8Array, Object, Map, Number, console,
  hterm: {VT: {OSC: {}}, Terminal: {prototype: {reset() {}}}}};
vm.createContext(ctx);
vm.runInContext(block + '\nthis.PS = ProgramStatus;', ctx);
const PS = ctx.PS;
const b64 = (s) => Buffer.from(s).toString('base64');
// parse
assert.deepStrictEqual({...PS.parse('state=working:progress=40:app=claude')}, {id: '', state: 'working', progress: 40, app: 'claude'});
assert.strictEqual(PS.parse('state=bogus'), null);
assert.strictEqual(PS.parse('kind=permission'), null);
assert.strictEqual(PS.parse('state=done:progress=50').progress, undefined);
assert.strictEqual(PS.parse('state=blocked:kind=nope').kind, undefined);
assert.strictEqual(PS.parse(' state = blocked : kind = permission ').kind, 'permission');
assert.strictEqual(PS.parse('state=idle:state=done').state, 'done');
assert.strictEqual(PS.parse('state=done:app=bad app!').app, undefined);
assert.strictEqual(PS.parse('state=done:id=a//b'), null);
assert.strictEqual(PS.parse('state=done:id=build/test').id, 'build/test');
assert.strictEqual(PS.parse('state=done:msg=' + b64('héllo')).msg, 'héllo');
assert.strictEqual(PS.parse('state=done:msg=' + b64('hi').replace(/=+$/, '')).msg, 'hi');
assert.strictEqual(PS.parse('state=done:msg=' + b64('a\nb')), null);
assert.strictEqual(PS.parse('state=done:msg=' + b64('a‮b')).msg, 'ab');
assert.strictEqual(PS.parse('state=done:title=' + b64('x'.repeat(193))), null);
assert.strictEqual(PS.parse('state=done:msg=@@@').msg, undefined); assert.strictEqual(PS.parse('state=done:msg=abcde'), null);
assert.strictEqual(PS.parse('state=done:junk:msg;x=1').state, 'done');
// records
const r = new PS.Records();
assert.strictEqual(r.apply(PS.parse('state=working:app=claude')), false);
assert.strictEqual(r.apply(PS.parse('state=blocked:kind=permission')), true);
assert.strictEqual(r.apply(PS.parse('state=blocked:kind=permission')), false);
assert.strictEqual(r.apply(PS.parse('state=blocked:kind=question')), true);
r.apply(PS.parse('state=done:id=build/test'));
assert.strictEqual(r.summary().state, 'blocked');
r.apply(PS.parse('state=working:id=build:app=make'));
assert.strictEqual(r.app('build/test'), 'make');
assert.strictEqual(r.prompt(), true);
assert.strictEqual(r.summary().state, 'done');
assert.strictEqual(r.summary().app, undefined); // build record (app=make) was cleared by the prompt
r.apply(PS.parse('state=error:id=build'));
r.apply(PS.parse('state=clear:id=build'));
assert.strictEqual(r.size, 0);
for (let i = 0; i < 300; i++) r.apply(PS.parse('state=idle:id=n' + i));
assert.strictEqual(r.size, 256);
r.apply(PS.parse('state=clear'));
assert.strictEqual(r.size, 0);
// install / handlers
PS.install((s, n) => posts.push([s && s.state, n]));
const term = {io: {sendString: (s) => sent.push(s)}, reset: ctx.hterm.Terminal.prototype.reset};
const vt = {terminal: term};
ctx.hterm.VT.OSC['7501'].call(vt, {args: ['?']});
assert.strictEqual(sent[0], '\x1b]7501;?:states=idle,working,done,blocked,error:kinds=permission,question,auth\x1b\\');
ctx.hterm.VT.OSC['7501'].call(vt, {args: ['state=clear']}); // nothing to clear: no post
ctx.hterm.VT.OSC['7501'].call(vt, {args: ['state=blocked:kind=auth']});
ctx.hterm.VT.OSC['133'].call(vt, {args: ['B']});
ctx.hterm.VT.OSC['133'].call(vt, {args: ['A;cl=m']});
ctx.hterm.VT.OSC['7501'].call(vt, {args: ['state=done']});
ctx.hterm.Terminal.prototype.reset.call(term);
assert.deepStrictEqual(posts, [['blocked', true], [null, false], ['done', true], [null, false]]);
console.log('OSC 7501 checks passed: ' + path.basename(file));

if (!process.argv[2]) {
  const previews = [];
  PS.install(() => assert.fail('preview changed status records'), r => previews.push(r));
  const packet = 'state=done:app=ClawChat:id=clawchat/42/7:title='+b64('Release')+':msg='+b64('Done ✓');
  for (let n=0; n<2; n++) ctx.hterm.VT.OSC['7501'].call(vt, {args:[packet]});
  assert.strictEqual(previews.length, 2);
  assert.strictEqual(previews[0].title, 'Release');
  assert.strictEqual(previews[1].msg, 'Done ✓');
  assert.strictEqual(previews[1].id, 'clawchat/42/7');
}

if (!process.argv[2]) {
  const key = 'A'.repeat(26);
  const mail = 'state=done:id=elitemail:app=EliteMail:msg='+b64('Test')+':actions=archive,delete:reply='+key;
  const notices = [];
  PS.install(() => assert.fail('mail replaced status'), r => notices.push(r));
  ctx.hterm.VT.OSC['7501'].call(vt, {args:[mail]});
  assert.strictEqual(notices[0].mailReply, key);
  for (const bad of [mail+'/', mail.replace('EliteMail','Other'), mail.replace('archive,delete','delete')])
    assert.strictEqual(PS.parse(bad).mailReply, undefined);
}
