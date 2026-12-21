"""Offline browser smoke test. Only serves temporary copies with fake data and blocked external connections."""
from pathlib import Path
from http.server import SimpleHTTPRequestHandler,ThreadingHTTPServer
from threading import Thread
from tempfile import TemporaryDirectory
import shutil,subprocess,functools
root=Path(__file__).resolve().parents[1]
chrome=shutil.which('chromium') or shutil.which('google-chrome') or '/Applications/Google Chrome.app/Contents/MacOS/Google Chrome'
with TemporaryDirectory() as tmp:
 base=Path(tmp)/'site'
 for folder,script in [('web','app.js'),('admin','admin.js')]:
  dest=base/folder
  dest.mkdir(parents=True)
  for path in (root/folder).iterdir():
   if path.suffix in ['.js','.mjs','.css'] or path.name=='index.html':shutil.copy(path,dest)
  html=dest/'index.html'
  html.write_text(html.read_text().replace("UTF-8","utf-8").replace("utf-8\" />","utf-8\">").replace('<meta charset="utf-8">','<meta charset="utf-8"><meta http-equiv="Content-Security-Policy" content="connect-src \'none\'; img-src \'self\' data:"><script>window.fetch=parent.fake</script>'))
  if folder=='admin':
   with (dest/script).open('a') as f:f.write("""
app={id:'trvelma-production',permission:'write'};applications=[app];user={email:'test@example.invalid'};page='feedback';await load();
""")
 (base/'index.html').write_text("""<body><pre id="result">PENDING</pre><script>
let ticket,key;
window.fake=async(url,options)=>{
 const p=JSON.parse(options.body);
 if(url.endsWith('/delete_own_feedback')){
  if(!key||p.p_receipt!==key||p.p_id!==ticket.id||options.headers.Authorization)throw Error('identity');
  ticket=null;return Response.json(true);
 }
 if(url.endsWith('/customer_feedback')){
  if(p.p_id){
   if(!p.p_receipt||options.headers.Authorization) throw Error('wrong guest identity');
   key=p.p_receipt;
   ticket={id:p.p_id,body:p.p_body,device:p.p_device,status:'open',category:p.p_category,created:'2026-11-30',replies:[],revision:0};
  }
  return Response.json(p.p_receipt===key?[ticket]:[]);
 }
 if(!url.endsWith('/admin_feedback'))throw Error('unexpected request');
 if(p.p_revision===0){ticket.status=p.p_status;ticket.replies.push({created:'2026-11-30',body:p.p_reply});}
 return Response.json([ticket]);
};
async function frame(src){
 const f=document.createElement('iframe');
 await new Promise(resolve=>{f.onload=resolve;f.src=src;document.body.appendChild(f)});
 return s=>f.contentDocument.querySelector(s);
}
const wait=()=>new Promise(r=>setTimeout(r,60));
(async()=>{
 const c=await frame('/web/');
 c('[data-action=customer-feedback]').click();
 c('textarea').value='<img src=x> test';
 c('[data-send]').click();await wait();
 if(!key||c('[data-code]').value!==key)throw Error('receipt');
 const a=await frame('/admin/');
 await wait();if(!a('[data-ticket]')) throw Error(a('body').innerText); a('[data-ticket]').click();await wait();
 if(a('#feedback-reply img'))throw Error('unsafe ticket');
 a('[name=status]').value='resolved';a('textarea').value='<b>reply</b>';
 a('#feedback-reply').requestSubmit();await wait();
 c('[data-read]').click();await wait();
 if(ticket.status!=='resolved'||!c('[data-results]').textContent.includes('<b>reply</b>')||c('[data-results] img')) throw Error('reply');
 const win=c('body').ownerDocument.defaultView;
 win.confirm=()=>false;
 c('article button').click();await wait();
 if(!ticket)throw Error('cancel delete');
 win.confirm=()=>true;
 c('article button').click();await wait();
 if(ticket||c('article')||c('[data-code]').value) throw Error('delete');
 result.innerText='PASSED';
})().catch(e=>result.innerText=e.stack);
</script></body>""")
 server=ThreadingHTTPServer(('127.0.0.1',0),functools.partial(SimpleHTTPRequestHandler,directory=str(base)))
 Thread(target=server.serve_forever,daemon=True).start()
 try:
  data=subprocess.check_output([chrome,'--headless','--no-first-run','--disable-background-networking','--disable-sync','--user-data-dir='+tmp+'/profile','--virtual-time-budget=5000','--dump-dom',f'http://127.0.0.1:{server.server_port}/'],text=True,timeout=25)
  result=data.split('<pre id="result">')[-1].split('</pre>')[0]
  print(result[:400])
  assert result=='PASSED'
 finally:server.shutdown()
