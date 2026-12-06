// Runs tests/test_art_slow_line.gd against a local art server that imitates a bad line:
// /slow/data/art/<id>.bin at 8 KB/s, /stall/... sends 1 KB and then nothing, /fast/... at once.
// The test writes its pictures into the temporary folder the server reads from.
import {createServer} from 'node:http';
import {mkdtemp,rm,readFile,access} from 'node:fs/promises';
import {tmpdir} from 'node:os';
import {join,basename} from 'node:path';
import {fileURLToPath} from 'node:url';
import {spawn} from 'node:child_process';
const root=fileURLToPath(new URL('..',import.meta.url)),dir=await mkdtemp(join(tmpdir(),'chao-art-line-'));
const open=new Set();
const server=createServer(async(req,res)=>{
 const [,mode,...rest]=req.url.split('/');const file=join(dir,basename(rest.join('/')));
 try{await access(file);}catch{res.writeHead(404).end();return;}
 const data=await readFile(file);
 res.writeHead(200,{'content-type':'application/octet-stream','content-length':data.length});
 if(mode==='fast')return res.end(data);
 open.add(res);res.on('close',()=>open.delete(res));
 if(mode==='stall'){res.write(data.subarray(0,1024));return;}
 let at=0;const timer=setInterval(()=>{
  if(res.destroyed)return clearInterval(timer);
  res.write(data.subarray(at,at+1024));at+=1024;
  if(at>=data.length){clearInterval(timer);res.end();}
 },125);
});
await new Promise(done=>server.listen(0,'127.0.0.1',done));
let code=1;
try{
 const child=spawn(process.env.GODOT_BIN||'D:/工程/GT/Godot_v4.7-stable_win64.exe',['--headless','--path',root,'--script','res://tests/test_art_slow_line.gd'],{windowsHide:true,stdio:'inherit',env:{...process.env,ART_TEST_SERVER:`http://127.0.0.1:${server.address().port}`,ART_TEST_FILES:dir}});
 code=await new Promise(done=>child.on('exit',value=>done(value??1)));
}finally{
 for(const res of open)res.destroy();
 server.close();await rm(dir,{recursive:true,force:true});
}
process.exit(code);
