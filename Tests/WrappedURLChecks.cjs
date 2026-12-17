// Run with node Tests/WrappedURLChecks.cjs. One text node per mock row.
const assert = require('node:assert/strict'), fs = require('node:fs');
const src = fs.readFileSync(__dirname+'/../Resources/wink.js','utf8');
const hit = new Function('NodeFilter',src.slice(src.indexOf('const _urlPattern'),src.indexOf('function _installLinks'))+';return _urlAt')({SHOW_TEXT:4});
function click(lines,x,y,soft=false) {
  const doc = {
    elementFromPoint:()=>rows[y],
    caretRangeFromPoint:()=>({startContainer:rows[y],startOffset:x}),
    createTreeWalker:r=>({nextNode(){const node=r;r=null;return node;}}),
    createRange:()=>({
      setStart(r,i){this.r=r;this.i=i;},setEnd(r,i){this.j=i;},
      getClientRects(){return [{left:this.i,right:this.j,top:this.r.y,bottom:this.r.y+1}];}
    })
  };
  const rows=lines.map((textContent,i)=>({
    textContent,y:i,length:textContent.length,nodeName:'X-ROW',ownerDocument:doc,
    closest(){return this;},contains:n=>n===rows[i],hasAttribute:()=>soft && i<lines.length-1,
    get previousSibling(){return rows[i-1];},get nextSibling(){return rows[i+1];}
  }));
  return hit(doc,x+.25,y+.25)?.url;
}
const lines=['feed │ https://example.org/a↩  ','other│↪bc?foo=1&↩ ','third│↪bar=2#here. next'];
for(const y of [0,1,2]) assert.equal(click(lines,9,y),'https://example.org/abc?foo=1&bar=2#here');
assert.equal(click(lines,2,1),undefined);
assert.equal(click(lines.slice(0,2),9,0),undefined);
assert.equal(click(['https://a.b/foo','bar'],1,1,true),'https://a.b/foobar');
assert.equal(click(['https://a.b/foo','bar'],2,0),'https://a.b/foo');
assert.equal(click([' https:/↩','↪/a.b?q=x'],2,1),'https://a.b?q=x');
