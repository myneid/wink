// Exercise the actual WebView adapter, without a network or shell.
const fs = require('node:fs'), assert = require('node:assert/strict');
const src = fs.readFileSync(__dirname + '/../../Resources/wink.js','utf8');
const method = src.slice(src.indexOf('  moshGraphics(b64)'),src.indexOf('  imageFileData(id, b64)'));
const frames = [], t = {graphics:{command: async body => {await Promise.resolve();frames.push(body)}}};
const js = new Function('t','_ready','return ({'+method+'})')(t,true);
const send = s => js.moshGraphics(Buffer.from(s).toString('base64'));
send('a=t,i=4,m=1;AAAA\n');
send('m=0;BBBB\na=p,U=1,i=4,q=0\nt=f;AAAA\nt=d,t=s;AAAA\na=q,i=6;AAAA\n\x1b[H\n');
t.graphics.moshQueue.then(()=>{
 assert.deepEqual(frames,['a=t,i=4,m=1,q=2;AAAA','m=0,q=2;BBBB','a=p,U=1,i=4,q=2']);
 console.log('PASS ordered direct frames, no file reads or replies');
});
