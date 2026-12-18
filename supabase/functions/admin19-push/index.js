import {sign} from 'node:crypto';
import {Buffer} from 'node:buffer';
const url=Deno.env.get('SUPABASE_URL');
const key=Deno.env.get('SUPABASE_SERVICE_ROLE_KEY');
let sa;
const enc=o=>Buffer.from(JSON.stringify(o)).toString('base64url');
let bearer,until=0;
async function oauth(){
 const now=Math.floor(Date.now()/1000);
 if(now<until)return bearer;
 const aud='https://oauth2.googleapis.com/token';
 const data=enc({alg:'RS256',typ:'JWT'})+'.'+enc({iss:sa.client_email,scope:'https://www.googleapis.com/auth/firebase.messaging',aud,iat:now,exp:now+3600});
 const assertion=data+'.'+sign('RSA-SHA256',Buffer.from(data),sa.private_key).toString('base64url');
 const r=await fetch(aud,{method:'POST',signal:AbortSignal.timeout(10000),body:new URLSearchParams({grant_type:'urn:ietf:params:oauth:grant-type:jwt-bearer',assertion})});
 if(!r.ok)throw Error('OAuth');
 bearer=(await r.json()).access_token;until=now+3300;return bearer;
}
async function rpc(name,params={}){
 const r=await fetch(url+'/rest/v1/rpc/admin19_'+name,{method:'POST',headers:{apikey:key,Authorization:'Bearer '+key,'Content-Type':'application/json'},body:JSON.stringify(params),signal:AbortSignal.timeout(10000)});
 if(!r.ok)throw Error('RPC '+name);
 if(name==='claim'||name==='authorize')return r.json();
}
async function send({a,t,k},auth){
 const notification=k==='refund_cancelled'
   ? {title:'KRP PLAY · Reserved session cancelled',body:'Management cancelled a reserved session. Your refund request will be processed as soon as possible. Check Booking Records for updates.'}
   : {title:'KRP PLAY',body:k==='report'?'New student report. Open the admin inbox.':'Booking confirmed. Open the admin inbox.'};
 const message={token:t,notification,data:{admin19:a,kind:k},
 android:{notification:{tag:a}},webpush:{notification:{tag:a}},apns:{headers:{'apns-collapse-id':a}}};
 const r=await fetch('https://fcm.googleapis.com/v1/projects/krp-play/messages:send',{method:'POST',headers:{Authorization:'Bearer '+auth,'Content-Type':'application/json'},body:JSON.stringify({message}),signal:AbortSignal.timeout(10000)});
 const expired=r.status===404 && (await r.json()).error?.details?.some(d=>d.errorCode==='UNREGISTERED');
 if(r.ok||expired)await rpc('finish',{a,t,expired:!!expired});
 else console.warn('FCM retry',r.status);
}

Deno.serve(async req=>{
 if(req.method!=='POST')return new Response(null,{status:405});
 const nonce=req.headers.get('x-krp-dispatch')||'';
 if(!/^[a-f0-9]{64}$/.test(nonce))return new Response(null,{status:401});
 try{
   if(!await rpc('authorize',{nonce}))return new Response(null,{status:403});
   const configured=Deno.env.get('KRP_FCM_SERVICE_ACCOUNT');
   if(!configured)return new Response('FCM credentials missing',{status:503});
   sa=JSON.parse(configured);
   if(sa.project_id!=='krp-play'||!sa.client_email||!sa.private_key)return new Response('Check Firebase project',{status:503});
   const auth=await oauth();
   const jobs=await rpc('claim');
   await Promise.all(jobs.map(j=>send(j,auth)));
   return Response.json({processed:jobs.length});
 }catch{return new Response('Dispatch unavailable',{status:503});}
});
