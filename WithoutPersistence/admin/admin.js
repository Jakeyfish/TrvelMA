import {findFactor,enrollOrResume} from './mfa.mjs';
import {escapeHTML as h,effectiveStatus,expiryWarning,grantInput} from './core.mjs';
const URL='https://lbdfqzeiweqbsklklcqr.supabase.co';
const KEY='sb_publishable_d4tmuPirsf8-wUDO0Frd7w_PcXME6rs';
let token=null,user=null,applications=[],app=null,page='users',offset=0,query='',listing={users:[],total:0},detail=null,beanPolicy=null,factor=null,busy=false;
const root=document.querySelector('#app'),dialog=document.querySelector('#detail'),pending=new Map();
const purposes={business:'业务账号',review:'Apple 审核专用',development:'开发测试',ordinary:'普通账号'};
const names={active:'有效',grace:'宽限期',expired:'已到期',revoked:'已暂停',unlicensed:'未授权'};
const date=v=>v?new Date(v).toLocaleString('zh-CN'):'无到期日';
const notify=v=>{document.querySelector('#notice').textContent=v;};
async function request(path,body,method='POST'){
 const r=await fetch(URL+path,{method,headers:{apikey:KEY,'Content-Type':'application/json',...(token?{Authorization:`Bearer ${token}`}:{})},...(body===undefined?{}:{body:JSON.stringify(body)})});
 const data=await r.json().catch(()=>({}));
 if(!r.ok){if(r.status===401||r.status===403){dialog.close();detail=null;listing={users:[],total:0};if(data.message==='ADMIN_RECENT_MFA_REQUIRED')mfaScreen();else{token=null;user=null;applications=[];app=null;pending.clear();login();}}const error=Error(data.message==='FEEDBACK_STALE'?'反馈已更新，请重新打开后再回复。':data.message||data.msg||data.error_description||'操作失败，请重试');error.code=data.code;error.status=r.status;throw error;}return data;
}
async function rpc(name,args={}){return request('/rest/v1/rpc/'+name,args);}
function login(){root.innerHTML=`<section class="panel login"><div class="brand"><b>云</b>统一应用管理</div><h1>管理员登录</h1><p class="muted">仅限已登记管理员。密码验证后还需二次验证。</p><form id="login"><label>邮箱<input type="email" name="email" autocomplete="username" required></label><label>密码<input type="password" name="password" autocomplete="current-password" required></label><button class="primary">登录</button></form><p class="muted">本页面不保存登录凭据，关闭或刷新后需要重新登录。</p></section>`;}
function mfaScreen(resuming=false){root.innerHTML=`<section class="panel login"><h1>二次验证</h1><p class="muted">${resuming?'检测到已创建的验证器，请输入手机中已有条目的六位验证码，继续完成验证。':'输入验证器中的六位验证码。'}</p><form id="mfa"><label>验证码<input name="code" inputmode="numeric" pattern="[0-9]{6}" maxlength="6" autocomplete="one-time-code" required></label><button class="primary">验证</button></form><button data-action="logout">退出</button></section>`;}
function enrollment(){root.innerHTML=`<section class="panel login"><h1>需要配置二次验证</h1><p>此账号尚无已验证的 TOTP 因子。请本人设置验证器；请勿把二维码、密钥或验证码发送到聊天。</p><button data-action="enroll" class="primary">设置验证器</button><div id="enrollment"></div><button data-action="logout">退出</button></section>`;}
async function authenticated(){const context=await rpc('admin_context');applications=context.applications;app=applications[0]||null;if(!app)throw Error('尚未分配可用应用权限，请联系所有者。');await load();}
function shell(content){root.innerHTML=`<div class="shell"><aside><div class="brand"><b>云</b>应用管理</div><p class="application-label">应用</p><nav class="application-list" aria-label="应用列表">${applications.map(a=>`<button data-application="${h(a.id)}" class="application-item ${a.id===app.id?'selected':''}" aria-pressed="${a.id===app.id}">${h(a.name)}</button>`).join('')}</nav><nav class="section-navigation" aria-label="当前应用管理"><button data-page="users" class="${page==='users'?'selected':''}">用户与授权</button><button data-page="beans" class="${page==='beans'?'selected':''}">云豆设置</button><button data-page="feedback" class="${page==='feedback'?'selected':''}">客户反馈</button><button data-page="audit"  class="${page==='audit'?'selected':''}">操作日志</button></nav><p class="muted">后台 0.1 · 中文管理版</p></aside><main><header><div><h1>${page==='users'?'用户与授权':page==='beans'?'云豆设置':page==='feedback'?'客户反馈':'操作日志'}</h1><p class="muted">应用和环境独立授权 · 最小数据可见范围</p></div><div class="actions"><span class="badge warning">${h(app.environment)}</span><span>${h(user.email)}</span><button data-action="reauth">二次验证</button><button data-action="logout">退出</button></div></header>${content}</main></div>`;}
function renderUsers(){shell(`<div class="stats"><section class="panel stat"><span class="muted">账号总数</span><strong>${listing.total}</strong><small>当前应用 · 搜索条件内</small></section><section class="panel stat"><span class="muted">权限范围</span><strong>${app.permission==='write'?'可管理':'只读'}</strong><small>服务端逐请求验证</small></section><section class="panel stat"><span class="muted">账号与环境</span><strong>独立隔离</strong><small>最后活动时间不代表实时在线</small></section></div><section class="panel"><div class="toolbar"><h2>账号列表</h2><form id="search" class="search"><input name="query" value="${h(query)}" maxlength="150" placeholder="按邮箱搜索" aria-label="搜索邮箱"><button>搜索</button></form></div><div class="table-wrap"><table><thead><tr><th>账号 / 注册时间</th><th>版本与状态</th><th>到期时间</th><th>设备占用</th><th></th></tr></thead><tbody>${listing.users.map(u=>`<tr><td>${h(u.email)}<small>${h(purposes[u.purpose]||'普通账号')}</small><small>${h(date(u.created_at))}</small></td><td><span class="badge">${h(u.edition||'未授权')} · ${h(names[u.effective_status]||u.effective_status)}</span>${u.has_trial_history?'<small>含试用记录（非当前授权来源判定）</small>':''}</td><td>${h(date(u.expires_at))}<small class="warning">${h(expiryWarning(u.expires_at))}</small></td><td>${u.active_devices} / ${u.max_devices??'—'}</td><td><button data-owner="${h(u.id)}">详细信息</button></td></tr>`).join('')||'<tr><td colspan="5" class="empty">没有匹配账号</td></tr>'}</tbody></table></div><div class="actions"><button data-action="previous" ${offset===0?'disabled':''}>上一页</button><span>${offset+1}–${Math.min(offset+25,listing.total)} / ${listing.total}</span><button data-action="next" ${offset+25>=listing.total?'disabled':''}>下一页</button></div></section>`);}
async function loadBeanPolicy(){
 beanPolicy=await rpc('admin_flight_bean_policy',{p_app:app.id});
 const editable=app.permission==='write';
 shell(`<section class="panel"><h2>航班查询扣豆</h2><p>手动刷新与接机自动排程共用余额，实际查到结果才扣豆。</p>
 <p>当前每次扣 ${h(beanPolicy.cost)} 豆</p>
 ${editable?`<form id="bean-policy"><label>每次扣豆<input name="cost" type="number" min="1" max="100" step="1" value="${h(beanPolicy.cost)}" required></label>
 <label>调整原因<input name="reason" minlength="4" maxlength="500" required></label><button class="primary">保存</button></form>`:''}</section>`);
}
async function load(){dialog.close();if(page==='feedback')return loadFeedback();if(page==='beans'){await loadBeanPolicy();return;}if(page==='users'){listing=await rpc('admin_users',{p_app:app.id,p_search:query,p_offset:offset});renderUsers();}else{const logs=await rpc('admin_audit',{p_app:app.id,p_offset:offset});shell(`<section class="panel"><h2>操作记录</h2><div class="table-wrap"><table><thead><tr><th>时间</th><th>操作</th><th>目标 / 操作者</th><th>原因及变更</th></tr></thead><tbody>${logs.map(l=>`<tr><td>${h(date(l.occurred_at))}</td><td>${h(l.action)}</td><td>${h(l.target||'—')}<small>${h(l.actor)}</small></td><td>${h(l.reason||'—')}<details><summary>前后值</summary><pre>${h(JSON.stringify({before:l.before_value,after:l.after_value},null,2))}</pre></details></td></tr>`).join('')||'<tr><td colspan="4" class="empty">暂无记录</td></tr>'}</tbody></table></div><div class="actions"><button data-action="previous" ${offset===0?'disabled':''}>上一页</button><button data-action="next" ${logs.length<25?'disabled':''}>下一页</button></div></section>`);}}
async function showDetail(id){const account=listing.users.find(u=>u.id===id);if(!account)return;detail={account,...await rpc('admin_user_detail',{p_app:app.id,p_owner:id})};const e=detail.entitlement;dialog.innerHTML=`<div class="detail-header"><div><h2>${h(account.email)}</h2><span class="badge">${h(app.name)} · ${h(app.environment)}</span></div><button data-action="close">关闭</button></div><div class="columns"><section><h2>当前授权</h2><p>${h(names[effectiveStatus(e)])} · ${h(e?.edition||'未授权')} · ${h(date(e?.expires_at))}</p><p class="muted">手工授权与 Apple 交易分开管理，不修改购买记录。</p>${app.permission==='write'?`<form id="grant" class="form-grid"><label>版本<select name="edition">${['local','cloud','sync'].map(v=>`<option ${v===e?.edition?'selected':''}>${v}</option>`).join('')}</select></label><label>状态<select name="status">${Object.entries(names).filter(([v])=>v!=='unlicensed').map(([v,n])=>`<option value="${v}" ${v===e?.status?'selected':''}>${n}</option>`).join('')}</select></label><label>到期时间（UTC）<input type="datetime-local" name="expiry" value="${e?.expires_at?new Date(e.expires_at).toISOString().slice(0,16):''}"><small>留空为无到期日</small></label><label>设备额度<input type="number" min="1" max="100" name="devices" value="${e?.max_devices||4}" required></label><label class="span-all">操作原因<input name="reason" minlength="4" maxlength="500" required></label><button class="primary span-all">确认调整授权</button></form>`:'<p>当前管理员为只读权限。</p>'}</section><section><h2>已验证 Apple 交易</h2><p class="muted">最多显示最近 50 条；Sandbox 不代表正式付费。</p>${detail.transactions.map(t=>`<p><span class="badge">${h(t.environment)}</span> ${h(t.product_id)}<br><small>到期 ${h(date(t.expires_at))}${t.revoked_at?' · 已撤销':''}</small></p>`).join('')||'<p class="muted">暂无已验签交易。</p>'}</section></div><h2>设备登记</h2><p class="muted">释放仅解除设备登记占用，不等于强制退出 Auth 会话；旧客户端再次登录可能重新登记。最多显示最近 100 条。</p><div class="table-wrap"><table><thead><tr><th>设备 / 标识</th><th>最后活动</th><th>状态</th><th></th></tr></thead><tbody>${detail.devices.map(d=>`<tr><td>${h(d.device_type)}<small>${h(d.device_id)}</small></td><td>${h(date(d.last_seen_at))}</td><td>${d.revoked_at?'已释放':'占用中'}</td><td>${!d.revoked_at&&app.permission==='write'?`<button class="danger" data-release="${h(d.device_id)}">释放占用</button>`:''}</td></tr>`).join('')||'<tr><td colspan="4">无设备记录</td></tr>'}</tbody></table></div>`;dialog.showModal();}
function confirmAction(title,message,needReason=false){return new Promise(resolve=>{const box=document.createElement('dialog');box.innerHTML=`<form><h2>${h(title)}</h2><p class="confirm-copy">${h(message)}</p>${needReason?'<label>操作原因<input name="reason" minlength="4" maxlength="500" required autofocus></label>':''}<div class="actions"><button type="button" data-cancel>取消</button><button class="primary" type="submit">确认执行</button></div></form>`;const finish=value=>{box.close();box.remove();resolve(value);};box.addEventListener('click',e=>{e.stopPropagation();if(e.target.closest('[data-cancel]'))finish(null);});box.addEventListener('cancel',e=>{e.preventDefault();finish(null);});box.querySelector('form').addEventListener('submit',e=>{e.preventDefault();e.stopPropagation();const reason=needReason?new FormData(e.target).get('reason').trim():true;if(needReason&&reason.length<4)return;finish(reason);});document.body.append(box);box.showModal();});}
async function write(name,args){const key=JSON.stringify({name,args});if(!pending.has(key))pending.set(key,crypto.randomUUID());const result=await rpc(name,{...args,p_request:pending.get(key)});pending.delete(key);return result;}
async function logout(){try{if(token)await request('/auth/v1/logout?scope=local',{});}finally{token=null;user=null;factor=null;applications=[];app=null;listing={users:[],total:0};detail=null;pending.clear();dialog.close();login();}}
async function guarded(task){if(busy)return;busy=true;const buttons=[...document.querySelectorAll('button')].map(b=>[b,b.disabled]);buttons.forEach(([b])=>b.disabled=true);try{notify('');await task();}catch(e){notify(e.message);}finally{busy=false;buttons.forEach(([b,disabled])=>{if(b.isConnected)b.disabled=disabled;});}}
document.addEventListener('submit',ev=>{ev.preventDefault();const f=ev.target;guarded(async()=>{
 if(f.id==='feedback-reply'){
  await rpc('admin_feedback',{p_app:app.id,p_id:f.dataset.id,p_revision:Number(f.dataset.revision),
   p_category:f.elements.category.value,p_status:f.elements.status.value,p_reply:f.elements.reply.value});
  return load();
 }
 if(f.id==='login'){const values=new FormData(f);const result=await request('/auth/v1/token?grant_type=password',{email:values.get('email'),password:values.get('password')});f.reset();token=result.access_token;user=result.user;const existing=await findFactor(request);factor=existing?.id||null;if(factor)mfaScreen(existing.status==='unverified');else enrollment();}
 if(f.id==='mfa'){const challenge=await request(`/auth/v1/factors/${factor}/challenge`,{});const result=await request(`/auth/v1/factors/${factor}/verify`,{challenge_id:challenge.id,code:new FormData(f).get('code')});token=result.access_token;f.reset();await authenticated();}
 if(f.id==='search'){query=new FormData(f).get('query').trim();offset=0;await load();}
 if(f.id==='bean-policy'){
  const values=new FormData(f),cost=Number(values.get('cost')),reason=values.get('reason').trim();
  if(!Number.isInteger(cost)||cost<1||cost>100||reason.length<4||reason.length>500)throw Error('请输入 1 到 100 的整数和调整原因。');
  if(cost===beanPolicy.cost)return;
  if(!await confirmAction('确认调整扣豆',`${app.name} / ${app.environment}：每次从 ${beanPolicy.cost} 豆改为 ${cost} 豆。`))return;
  try{
   await write('admin_set_flight_bean_policy',{p_app:app.id,p_cost:cost,p_expected:beanPolicy.updated_at,p_reason:reason});
  }catch(error){
   if(error.message!=='FLIGHT_BEAN_POLICY_CHANGED_REFRESH')throw error;
   await loadBeanPolicy();notify('扣豆规则已更新，请核对后重新修改。');return;
  }
  await loadBeanPolicy();notify('已保存扣豆规则。');
 }
 if(f.id==='grant'){const values=grantInput(new FormData(f));if(!await confirmAction('确认调整授权',`${app.name} / ${app.environment}\n账号：${detail.account.email}\n版本 ${values.p_edition}，状态 ${names[values.p_status]}\n到期 ${date(values.p_expiry)}，设备 ${values.p_devices}\n原因：${values.p_reason}`))return;await write('admin_set_entitlement',{p_app:app.id,p_owner:detail.account.id,p_expected:detail.entitlement?.updated_at??null,...values});await load();notify('授权已更新并记录审计。');}
 });});
document.addEventListener('click',ev=>{const b=ev.target.closest('button');if(!b||b.type==='submit'&&b.closest('form'))return;guarded(async()=>{
 if(b.dataset.ticket)return showTicket(b.dataset.ticket);
 if(b.hasAttribute('data-filter-feedback')){feedbackStatus=b.dataset.filterFeedback;offset=0;return load();}
 if(b.dataset.application){const selected=applications.find(a=>a.id===b.dataset.application);if(!selected||selected.id===app.id)return;app=selected;offset=0;query='';await load();}
 if(b.dataset.page){page=b.dataset.page;offset=0;await load();}if(b.dataset.owner)await showDetail(b.dataset.owner);
 if(b.dataset.release){const d=detail.devices.find(d=>d.device_id===b.dataset.release);const reason=await confirmAction('释放设备占用',`${app.name} / ${app.environment}\n${detail.account.email}\n${d.device_type} ${d.device_id}\n仅释放登记，不强制退出 Auth 会话。`,true);if(!reason)return;await write('admin_release_device',{p_app:app.id,p_owner:detail.account.id,p_device:d.device_id,p_last_seen:d.last_seen_at,p_reason:reason.trim()});await load();notify('设备占用已释放并记录审计。');}
 if(b.dataset.action==='close')dialog.close();if(b.dataset.action==='logout')await logout();if(b.dataset.action==='reauth')mfaScreen();if(b.dataset.action==='previous'){offset=Math.max(0,offset-25);await load();}if(b.dataset.action==='next'){offset+=25;await load();}
 if(b.dataset.action==='enroll'){const result=await enrollOrResume(request);factor=result.factor.id;if(result.resumed){mfaScreen(result.factor.status==='unverified');return;}const area=document.querySelector('#enrollment');area.innerHTML='<p>请本人将以下设置密钥加入验证器，再完成验证。密钥不会保存到浏览器。</p><input id="totp-secret" readonly aria-label="验证器设置密钥"><button data-action="enrolled">已添加到验证器</button>';area.querySelector('input').value=result.secret;b.remove();}
 if(b.dataset.action==='enrolled')mfaScreen();
 });});
login();

const feedbackStatuses={open:'待处理',processing:'处理中',resolved:'已解决'};
const feedbackKinds={bug:'功能异常',account:'账号登录',billing:'购买与订阅',idea:'功能建议',other:'其他'};
let feedbackStatus='';
async function loadFeedback(){
 const rows=await rpc('admin_feedback',{p_app:app.id,p_offset:offset,p_status:feedbackStatus||null});
 const filters=Object.entries({'':'全部',...feedbackStatuses}).map(([key,title])=>
  `<button data-filter-feedback="${key}" class="${feedbackStatus===key?'primary':''}">${title}</button>`).join('');
 shell(`<section class="panel"><div class="actions">${filters}</div>
 ${rows.map(t=>`<p><button data-ticket="${h(t.id)}">${h(t.created.slice(0,10))} · ${feedbackKinds[t.category]} · ${feedbackStatuses[t.status]} ${t.attached?'📎':''}　${h(t.body.slice(0,80))}</button></p>`).join('')||'<p>暂无反馈</p>'}
 <button data-action="previous" ${offset?'':'disabled'}>上一页</button>
 <button data-action="next" ${rows.length===25?'':'disabled'}>下一页</button></section>`);
}
async function showTicket(id){
 const [t]=await rpc('admin_feedback',{p_app:app.id,p_id:id});
 if(!t)throw Error('反馈已不存在');
 const options=(choices,value)=>Object.entries(choices).map(([key,name])=>`<option value="${key}" ${key===value?'selected':''}>${name}</option>`).join('');
 dialog.innerHTML=`<form id="feedback-reply" data-id="${h(id)}" data-revision="${Number(t.revision)}">
 <h2>${feedbackKinds[t.category]} · ${feedbackStatuses[t.status]}</h2><small>${h(t.created)} · ${h(t.device)}</small>
 <p>${h(t.body)}</p>${t.photo?`<img src="data:image/jpeg;base64,${h(t.photo)}" alt="客户截图">`:''}
 ${t.replies.map(r=>`<p>回复 · ${h(r.created.slice(0,10))}<br>${h(r.body)}</p>`).join('')}
 ${app.permission==='write'?`<label>分类<select name="category">${options(feedbackKinds,t.category)}</select></label>
 <label>状态<select name="status">${options(feedbackStatuses,t.status)}</select></label>
 <label>回复客户（可选）<textarea name="reply" rows="5" maxlength="2000"></textarea></label>
 <button class="primary" type="submit">保存并发布回复</button>`:''}
 <button type="button" data-action="close">关闭</button></form>`;
 dialog.showModal();
}
