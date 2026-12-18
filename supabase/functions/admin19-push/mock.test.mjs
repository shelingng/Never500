import {generateKeyPairSync} from 'node:crypto';
import assert from 'node:assert/strict';
const vars={SUPABASE_SERVICE_ROLE_KEY:'test',SUPABASE_URL:'https://mock.supabase.co'};
let handler;
globalThis.Deno={env:{get:n=>vars[n]},serve:h=>handler=h};
const done=[];
globalThis.fetch=async(url,{body})=>{
 if(url.endsWith('authorize'))return Response.json(JSON.parse(body).nonce==='a'.repeat(64));
 if(url.endsWith('claim'))return Response.json(['ok','gone','retry'].map(t=>({a:t,t,k:t==='ok'?'refund_cancelled':'report'})));
 if(url.endsWith('finish')){done.push(JSON.parse(body));return new Response();}
 if(url.includes('oauth2.'))return Response.json({access_token:'fake'});
 const {message}=JSON.parse(body);
 if(message.token==='ok'){assert.match(message.notification.body,/refund request will be processed as soon as possible/);assert.equal(message.data.kind,'refund_cancelled');}
 if(message.token==='gone')return Response.json({error:{details:[{errorCode:'UNREGISTERED'}]}},{status:404});
 return new Response(null,{status:message.token==='retry'?503:200});
};
await import('./index.js');
const run=async t=>(await handler(new Request('https://mock.local',{method:'POST',headers:{'x-krp-dispatch':t.repeat(64)}}))).status;
assert.equal(await run('b'),403);assert.equal(await run('a'),503);
vars.KRP_FCM_SERVICE_ACCOUNT=JSON.stringify({project_id:'krp-play',client_email:'test@example.invalid',private_key:generateKeyPairSync('rsa',{modulusLength:2048}).privateKey.export({format:'pem',type:'pkcs8'})});
assert.equal(await run('a'),200);assert.equal(done.length,2);assert.ok(done.some(x=>x.t==='gone'&&x.expired));console.log('PASS');
