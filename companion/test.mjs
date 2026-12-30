import test from 'node:test';
import assert from 'node:assert/strict';
import {randomBytes} from 'node:crypto';
import {companion, discover} from './server.mjs';
const books = 'https://books.example.org';
const rand = () => randomBytes(32).toString('base64url');
async function setup(t) {
  let time = Date.now();
  const issuer='https://id.example.org/realms/library';
  const app=companion({BOOKS_ORIGIN:books,SHELFMARK_ORIGIN:'https://shelf.example.org',GRIMMORY_INTERNAL:'http://grimmory:6060'},()=>time,async url=>{
    if (url==='http://grimmory:6060/api/v1/public-settings') return Response.json({oidcEnabled:true,
      oidcProviderDetails:{issuerUri:issuer,clientId:'myclient',scopes:'openid profile'}});
    assert.equal(url,issuer+'/.well-known/openid-configuration');
    return Response.json({issuer,authorization_endpoint:issuer+'/protocol/openid-connect/auth?tenant=books'});
  });
  await new Promise(resolve=>app.listen(0,'127.0.0.1',resolve));
  t.after(()=>app.close());
  const url='http://127.0.0.1:'+app.address().port+'/pair/';
  const get=(path,headers={})=>fetch(url+path,{redirect:'manual',headers});
  const post=(path,data)=>fetch(url+path,{method:'POST',headers:{'Content-Type':'application/json'},body:JSON.stringify(data)});
  const params={state:rand(),nonce:rand(),challenge:rand()};
  const session=await (await post('start',params)).json();
  const approve=(pin=session.pin,origin=books)=>fetch(url+'approve',{redirect:'manual',method:'POST',
    headers:{origin},body:new URLSearchParams({id:session.id,pin})});
  const poll=(secret=session.secret)=>post('poll',{secret});
  return {url,get,post,session,approve,poll,params,advance:ms=>time+=ms};
}
test('phone approval binds state and browser, single-use delivery to reader',async t=>{
  const {get,post,poll,session,approve,params}=await setup(t);
  assert.equal((await post('start',params)).status,409);
  const html=await (await get('scan?id='+session.id)).text();
  assert.match(html,/Continue to sign in/);
  assert(!html.includes(session.secret));
  assert.equal((await poll(session.id)).status,410);
  assert.equal((await poll()).status,202);
  assert.equal((await approve('000000')).status,403);
  assert.equal((await approve(session.pin,'https://other.example')).status,403);
  const r=await approve();
  assert.equal(r.status,303);
  const u=new URL(r.headers.get('location'));
  assert.equal(u.origin,'https://id.example.org');
  assert.equal(u.pathname,'/realms/library/protocol/openid-connect/auth');
  assert.equal(u.searchParams.get('tenant'),'books');
  assert.equal(u.searchParams.get('scope'),'openid profile');
  for (const [name,val] of Object.entries({code_challenge:params.challenge,state:params.state,nonce:params.nonce,
     redirect_uri:books+'/pair/oauth2-callback',code_challenge_method:'S256',client_id:'myclient'})) assert.equal(u.searchParams.get(name),val);
  const cookie=r.headers.get('set-cookie').split(';')[0];
  const path='oauth2-callback?code=ok&state='+params.state;
  assert.equal((await get(path)).status,410);
  assert.equal((await get(path+'x',{cookie})).status,410);
  assert.equal((await get(path,{cookie})).status,303);
  assert.equal((await get(path,{cookie})).status,410);
  assert.deepEqual(await (await poll()).json(),{code:'ok'});
  assert.equal((await poll()).status,410);
});
test('expired and locked sessions cannot be used',async t=>{
  const a=await setup(t);
  a.advance(240001);
  assert.equal((await a.approve()).status,410);
  const b=await setup(t);
  for(let i=0;i<5;i++) await b.approve('0');
  assert.equal((await b.approve()).status,410);
});
test('cancelled authorization ends polling',async t=>{
  const {get,approve,params,poll}=await setup(t);
  const cookie=(await approve()).headers.get('set-cookie').split(';')[0];
  await get('oauth2-callback?error=access_denied&state='+params.state,{cookie});
  assert.equal((await poll()).status,410);
});
test('discovery validates issuer and authorization URL, including legacy configuration', async ()=>{
  const issuer='https://id.example.org';
  const env={POCKET_ID_ORIGIN:issuer,OIDC_CLIENT_ID:'client'};
  const read=(id,url)=>discover(env,async()=>Response.json({issuer:id,authorization_endpoint:url}));
  assert.equal((await read(issuer,issuer+'/authorize')).endpoint,issuer+'/authorize');
  await assert.rejects(read(issuer+'/other',issuer+'/authorize'),/Issuer mismatch/);
  await assert.rejects(read(issuer,'http://id.example.org/login'),/HTTPS/);
});

test('reader form retains same-origin request provenance and displays origin errors', async t=>{
  const {get,session,approve}=await setup(t);
  const r=await get('scan?id='+session.id);
  assert.equal(r.headers.get('referrer-policy'),'same-origin');
  const rejected=await approve(session.pin,'null');
  assert.equal(rejected.status,403);
  assert.match(await rejected.text(),/Sign-in blocked/);
});

test('Shelfmark browser redirect is origin-bound, single-use and separate from device pairing', async t=>{
  const {url,get,post,poll}=await setup(t);
  const params={state:rand(),nonce:rand(),challenge:rand()};
  const begin=origin=>fetch(url+'shelfmark',{method:'POST',redirect:'manual',headers:{origin},body:new URLSearchParams(params)});
  assert.equal((await begin('https://other.example')).status,403);
  const r=await begin('https://shelf.example.org');
  assert.equal(r.status,303);
  const redirect=new URL(r.headers.get('location'));
  assert.equal(redirect.searchParams.get('code_challenge'),params.challenge);
  assert.equal(redirect.searchParams.get('redirect_uri'),books+'/pair/oauth2-callback');
  const cookie=r.headers.get('set-cookie').split(';')[0];
  const path='oauth2-callback?code=secretcode&state='+params.state;
  assert.equal((await get(path)).status,410);
  const back=await get(path,{cookie});
  const target=new URL(back.headers.get('location'));
  assert.equal(target.origin+target.pathname,'https://shelf.example.org/api/grimmory/oauth2-callback');
  assert.ok(!target.href.includes('secretcode'));
  const ticket=target.searchParams.get('ticket');
  assert.equal((await get(path,{cookie})).status,410);
  assert.equal((await poll(ticket)).status,410);
  assert.equal((await post('shelfmark/exchange',{ticket,state:rand()})).status,410);
  const redeem=()=>post('shelfmark/exchange',{ticket,state:params.state});
  assert.deepEqual(await (await redeem()).json(),{code:'secretcode'});
  assert.equal((await redeem()).status,410);
});
