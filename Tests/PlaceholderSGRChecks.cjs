const assert = require('node:assert/strict');
const fs = require('node:fs');
const vm = require('node:vm');
const src = fs.readFileSync(require.resolve('../Resources/hterm_all.js'), 'utf8');
const handler = src.match(/hterm\.VT\.CSI\['m'\] = (function[\s\S]*?\n});/)[1];
const sgr = vm.runInNewContext('(' + handler + ')');
for (const color of [[58,2,0,0,1], [58,5,0]]) {
  const attrs = {reset(){this.foregroundSource = 'default'}, setDefaults(){}};
  const terminal = {getTextAttributes:()=>attrs,getForegroundColor(){},getBackgroundColor(){}};
  for (const args of [[38,2,0,0,42], [...color,4]]) {
    sgr.call({terminal}, {args,iarg:(i,d)=>args[i] ?? d});
  }
  assert.equal(attrs.foregroundSource, 'rgb(0 ,0 ,42)');
  assert.equal(attrs.underline, true);
  assert.equal(attrs.bold, undefined);
}
console.log('PASS: underline color preserves the image ID and subsequent attributes');
