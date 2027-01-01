// node borders.cjs <page folder with the patched index.html> <three folder> out.json
// The borders of the standing figure, front and back, as the page traces them.
const {chromium}=require('playwright'),http=require('http'),fs=require('fs'),path=require('path');
const [R,T,out]=process.argv.slice(2);
const s=http.createServer((q,r)=>{const f=path.join(R,path.basename(q.url.split('?')[0])||'index.html');if(!fs.existsSync(f)){r.writeHead(404);return r.end()}r.writeHead(200,{'content-type':f.endsWith('html')?'text/html':f.endsWith('.js')?'text/javascript':'application/octet-stream'});fs.createReadStream(f).pipe(r)}).listen(0,async()=>{
const b=await chromium.launch({args:['--use-gl=swiftshader','--enable-unsafe-swiftshader']});const p=await b.newPage({viewport:{width:1300,height:900}});
await p.route('https://cdn.jsdelivr.net/npm/three@0.187.0/**',r=>r.fulfill({path:path.join(T,r.request().url().split('three@0.187.0/')[1]),contentType:'text/javascript'}));
await p.goto(`http://localhost:${s.address().port}/`);await p.waitForFunction(()=>window.__t?.length>=2,{timeout:60000});
fs.writeFileSync(out,JSON.stringify((await p.evaluate(()=>window.__t)).slice(0,2)));await b.close();s.close()});
