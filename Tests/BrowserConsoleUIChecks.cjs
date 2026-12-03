const {strict:assert}=require('node:assert'),fs=require('node:fs'),vm=require('node:vm'),path=require('node:path');
const controls=new Map(), messages=[];
class Element {
  constructor(){this.value='';this.children=[];this.scrollHeight=this.scrollTop=this.clientHeight=0;}
  append(n){this.children.push(n)} replaceChildren(){this.children=[]} focus(){}
  get childElementCount(){return this.children.length} get firstElementChild(){return {remove:()=>this.children.shift()}}
}
const get=id=>{if(!controls.has(id)) controls.set(id,new Element()); return controls.get(id)};
const window={webkit:{messageHandlers:{browser:{postMessage:v=>messages.push(v)}}}};
const document={getElementById:get,createElement:()=>new Element(),querySelectorAll:()=>[]};
vm.runInNewContext(fs.readFileSync(path.join(__dirname,'../Resources/Plugins/org.blink.browser/app.js'),'utf8'),{document,window,URL});
const event={preventDefault(){}};
get('url').value='example.org'; get('nav').onsubmit(event); assert.equal(messages.pop().value,'https://example.org/');
get('url').value='file:///tmp/x'; get('nav').onsubmit(event); assert.equal(messages.length,0);
get('code').value='document.title';get('command').onsubmit(event);assert.equal(messages.pop().action,'eval');
get('code').onkeydown({...event,key:'ArrowUp',target:get('code')});assert.equal(get('code').value,'document.title');
window.browserEvent({type:'navigation',text:'https://example.org/'});assert.equal(get('output').childElementCount,1);
get('preserve').checked=true;window.browserEvent({type:'log',text:'<b>literal</b>'});window.browserEvent({type:'navigation',text:'https://example.org/again'});assert.equal(get('output').children[1].textContent,'<b>literal</b>');assert.equal(get('output').childElementCount,3);
for(let i=0;i<501;i++)window.browserEvent({type:'log',text:i});assert.equal(get('output').childElementCount,500);
get('clear').onclick();assert.equal(get('output').childElementCount,0);console.log('PASS: URL controls, command history, preserve log, literal output, bounded buffer and clear');
