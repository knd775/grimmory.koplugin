import test from 'node:test';
import assert from 'node:assert/strict';
import {randomBytes} from 'node:crypto';
import {companion} from './server.mjs';
const books = 'https://books.example.org';
const rand = () => randomBytes(32).toString('base64url');
async function setup(t) {
  let time = Date.now();
  const app=companion({BOOKS_ORIGIN:books,POCKET_ID_ORIGIN:'https://id.example.org',OIDC_CLIENT_ID:'myclient'},()=>time);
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
  return {get,post,session,approve,poll,params,advance:ms=>time+=ms};
}
test('phone approval binds state and browser, single-use delivery to reader',async t=>{
  const {get,post,poll,session,approve,params}=await setup(t);
  assert.equal((await post('start',params)).status,409);
  const html=await (await get('scan?id='+session.id)).text();
  assert.match(html,/Continue with Pocket ID/);
  assert(!html.includes(session.secret));
  assert.equal((await poll(session.id)).status,410);
  assert.equal((await poll()).status,202);
  assert.equal((await approve('000000')).status,403);
  assert.equal((await approve(session.pin,'https://other.example')).status,403);
  const r=await approve();
  assert.equal(r.status,303);
  const u=new URL(r.headers.get('location'));
  assert.equal(u.origin,'https://id.example.org');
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
