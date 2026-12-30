import { createServer } from 'node:http';
import { randomBytes, randomInt } from 'node:crypto';
import { pathToFileURL } from 'node:url';

const token = () => randomBytes(32).toString('base64url');
const valid = value => typeof value === 'string' && /^[\w-]{43}$/.test(value);
const lifetime = 240000;

function origin(value) {
  const url = new URL(value);
  if (url.protocol !== 'https:' || url.origin !== value) throw Error('Expected an HTTPS origin without trailing slash');
  return url.origin;
}

function httpsUrl(value) {
  const url = new URL(value);
  if (url.protocol !== 'https:' || url.username || url.password || url.hash) throw Error('Expected HTTPS URL');
  return url;
}

export async function discover(env, request = fetch) {
  async function read(url) {
    const response = await request(url, {redirect:'error', signal:AbortSignal.timeout(4000)});
    if (!response.ok) throw Error('Discovery failed');
    return response.json();
  }
  const pinned = env.OIDC_ISSUER || env.POCKET_ID_ORIGIN;
  let issuer = pinned, client = env.OIDC_CLIENT_ID, scope = env.OIDC_SCOPE;
  if (!client || !issuer) {
    const {oidcEnabled, oidcProviderDetails:p} = await read(env.GRIMMORY_INTERNAL + '/api/v1/public-settings');
    if (!oidcEnabled || !p?.clientId || !p.issuerUri) throw Error('Enable OIDC in Grimmory');
    if (pinned && pinned.replace(/\/$/, '') !== p.issuerUri.replace(/\/$/, '')) throw Error('Unexpected issuer');
    issuer = p.issuerUri;
    client ||= p.clientId;
    scope ||= p.scopes?.trim();
  }
  if (httpsUrl(issuer).search) throw Error('Invalid issuer');
  const doc = await read(issuer.replace(/\/+$/, '') + '/.well-known/openid-configuration');
  if (doc.issuer !== issuer) throw Error('Issuer mismatch');
  return {client, scope:scope || 'openid profile email groups offline_access',
    endpoint:httpsUrl(doc.authorization_endpoint).href};
}

export function companion(env, now = Date.now, request = fetch) {
  const books = origin(env.BOOKS_ORIGIN);
  const shelfmark = env.SHELFMARK_ORIGIN && origin(env.SHELFMARK_ORIGIN);
  let provider;
  const sessions = new Map();
  const sweep = () => {
    for (const [id, session] of sessions) if (session.until <= now()) sessions.delete(id);
  };
  const server = createServer(async (req, res) => {
    res.setHeader('Cache-Control', 'no-store');
    res.setHeader('Referrer-Policy', 'no-referrer');
    res.setHeader('X-Content-Type-Options', 'nosniff');
    res.setHeader('Content-Security-Policy', "default-src 'none'; style-src 'unsafe-inline'; frame-ancestors 'none'; base-uri 'none'");
    const json = (status, data) => res.writeHead(status, {'Content-Type':'application/json'}).end(JSON.stringify(data));
    const page = (status, title, body) => res.writeHead(status, {'Content-Type':'text/html; charset=utf-8'}).end(`<!doctype html>
      <html lang="en"><meta name="viewport" content="width=device-width,initial-scale=1">
      <title>${title}</title><style>body{font:17px/1.5 system-ui;margin:12vh auto;padding:0 22px;max-width:28rem;color:#222}
      h1{font-size:1.6rem}input,button{display:block;box-sizing:border-box;width:100%;padding:.7rem;font:inherit;margin:.6rem 0;border:1px solid #aaa;border-radius:6px}
      button{background:#222;color:white}input{letter-spacing:.35rem;text-align:center;font-size:1.5rem}</style>
      <main><h1>${title}</h1>${body}</main></html>`);
    const authorize = s => {
        s.browser = token();
        const target = new URL(s.config.endpoint);
        const params = {client_id:s.config.client,response_type:'code',scope:s.config.scope,
          redirect_uri:books+'/pair/oauth2-callback',state:s.state,nonce:s.nonce,code_challenge:s.challenge,code_challenge_method:'S256'};
        for (const [key,value] of Object.entries(params)) target.searchParams.set(key,value);
        return res.writeHead(303,{Location:target.href,
          'Set-Cookie':'__Host-pair='+s.browser+'; Path=/; HttpOnly; Secure; SameSite=Lax; Max-Age=240'}).end();
    };
    const expired = () => page(410,'Sign-in expired','Start again from the app where you requested access.');
    try {
      sweep();
      const {pathname, searchParams: q} = new URL(req.url, books);
      const route = req.method + ' ' + pathname;
      if (route === 'GET /pair/health') return json(200,{ok:true});
      const webStart = route === 'POST /pair/shelfmark' && shelfmark;
      if (req.method === 'POST' && (webStart ? req.headers.origin !== shelfmark : req.headers.origin && req.headers.origin !== books)) {
        return page(403,'Sign-in blocked','Open the sign-in page again from the app that requested access.');
      }
      let body = '';
      if (req.method === 'POST') {
        req.setEncoding('utf8');
        for await (const chunk of req) {
          body += chunk;
          if (body.length > 4096) return json(413,{});
        }
      }
      if (webStart) {
        const form = new URLSearchParams(body);
        const [state, nonce, challenge] = ['state','nonce','challenge'].map(key => form.get(key));
        if (![state,nonce,challenge].every(valid)) return page(400,'Invalid sign-in','Start again in Shelfmark.');
        provider ||= discover(env, request).catch(() => { provider = undefined; });
        const config = await provider;
        if (!config) return page(503,'Grimmory sign-in unavailable','Check the OIDC configuration and retry from Shelfmark.');
        if (sessions.size >= 128 || [...sessions.values()].some(s => s.state === state)) {
          return page(409,'Sign-in unavailable','Start a new sign-in in Shelfmark.');
        }
        const s = {config,state,nonce,challenge,web:true,until:now()+lifetime};
        sessions.set(token(),s);
        return authorize(s);
      }
      if (route === 'POST /pair/shelfmark/exchange' && shelfmark) {
        const {ticket,state} = JSON.parse(body);
        const s = valid(ticket) && sessions.get(ticket);
        if (!s?.web || !s.code || s.state !== state) return json(410,{error:'Expired Shelfmark sign-in'});
        sessions.delete(ticket);
        return json(200,{code:s.code});
      }
      if (route === 'POST /pair/start' || route === 'POST /pair/poll') {
        if (!req.headers['content-type']?.startsWith('application/json')) return json(415,{});
        const {state, nonce, challenge, secret} = JSON.parse(body);
        if (route === 'POST /pair/start') {
          if (![state, nonce, challenge].every(valid)) return json(400,{});
          provider ||= discover(env, request).catch(() => { provider = undefined; });
          const config = await provider;
          if (!config) return json(503,{});
          if (sessions.size >= 128) return json(429,{});
          if ([...sessions.values()].some(s => s.state === state)) return json(409,{});
          const id = token(), pin = String(randomInt(100000,1000000)), key = token();
          sessions.set(id,{config,state, nonce, challenge, pin, key, tries:0, until:now()+lifetime});
          return json(201,{id,pin,secret:key});
        }
        if (!valid(secret)) return json(400,{});
        for (const [id,s] of sessions) {
          if (secret !== s.key) continue;
          if (!s.code) return json(202,{pending:true});
          sessions.delete(id);
          return json(200,{code:s.code});
        }
        return json(410,{});
      }
      if (route === 'GET /pair/scan') {
        const id = q.get('id'), s = sessions.get(id);
        if (!s || s.web || s.browser) return expired();
        res.setHeader('Referrer-Policy','same-origin');
        return page(200,'Connect your KOReader',`<p>Only continue if you started this on your own reader. It will have access to your Grimmory account.</p>
          <form method="post" action="/pair/approve"><input type="hidden" name="id" value="${id}">
          <label>Six digits shown on your reader<input required name="pin" inputmode="numeric" pattern="[0-9]{6}" maxlength="6" autocomplete="off"></label>
          <button>Continue to sign in</button></form>`);
      }
      if (route === 'POST /pair/approve') {
        if (req.headers.origin !== books) return page(403,'Sign-in blocked','Scan the code again in your browser.');
        const form = new URLSearchParams(body), id = form.get('id'), s = sessions.get(id);
        if (!s || s.web || s.browser) return expired();
        if (form.get('pin') !== s.pin) {
          if (++s.tries >= 5) sessions.delete(id);
          return page(403,'Incorrect code','Scan again and enter the code displayed on your reader.');
        }
        return authorize(s);
      }
      if (route === 'GET /pair/oauth2-callback') {
        const cookie = req.headers.cookie?.match(/(?:^|;\s*)__Host-pair=([\w-]{43})(?:;|$)/)?.[1];
        const match = [...sessions].find(([,s]) => cookie && s.browser === cookie && s.state === q.get('state'));
        if (!match || match[1].code) return expired();
        res.setHeader('Set-Cookie','__Host-pair=; Path=/; HttpOnly; Secure; SameSite=Lax; Max-Age=0');
        if (match[1].web) {
          sessions.delete(match[0]);
          const target = new URL('/api/grimmory/oauth2-callback', shelfmark);
          if (q.get('code') && !q.has('error')) {
            const ticket = token();
            sessions.set(ticket,{web:true,state:match[1].state,code:q.get('code'),until:now()+45000});
            target.searchParams.set('ticket',ticket);
          } else {
            target.searchParams.set('error','cancelled');
          }
          return res.writeHead(303,{Location:target.href}).end();
        }
        if (!q.get('code') || q.has('error')) { sessions.delete(match[0]); return expired(); }
        match[1].code = q.get('code');
        match[1].until = Math.min(match[1].until, now()+45000);
        return res.writeHead(303,{Location:'/pair/done'}).end();
      }
      if (route === 'GET /pair/done') return page(200,'Return to your reader','Check the pairing result on KOReader. You can close this tab.');
      json(404,{});
    } catch { if (!res.headersSent) page(400,'Sign-in failed','Please start again from the app where you requested access.'); }
  });
  const timer = setInterval(sweep, 10000).unref();
  server.on('close', () => clearInterval(timer));
  return server;
}
if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) companion(process.env).listen(8080);
