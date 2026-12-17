// @ts-nocheck
// ---- Web Push (RFC 8291 aes128gcm + VAPID RFC 8292) só com Web Crypto ----
const te = new TextEncoder();
const b64u = {
  enc(buf) { let s = ''; const b = new Uint8Array(buf); for (let i = 0; i < b.length; i++) s += String.fromCharCode(b[i]); return btoa(s).replace(/\+/g, '-').replace(/\//g, '_').replace(/=+$/, ''); },
  dec(str) { const s = atob(str.replace(/-/g, '+').replace(/_/g, '/') + '==='.slice((str.length + 3) % 4)); const b = new Uint8Array(s.length); for (let i = 0; i < s.length; i++) b[i] = s.charCodeAt(i); return b; }
};
const junta = (...partes) => { const n = partes.reduce((t, p) => t + p.length, 0); const o = new Uint8Array(n); let k = 0; for (const p of partes) { o.set(p, k); k += p.length; } return o; };
async function hkdf(salt, ikm, info, len) {
  const k = await crypto.subtle.importKey('raw', ikm, 'HKDF', false, ['deriveBits']);
  return new Uint8Array(await crypto.subtle.deriveBits({ name: 'HKDF', hash: 'SHA-256', salt, info }, k, len * 8));
}
async function gerarVapid() {
  const par = await crypto.subtle.generateKey({ name: 'ECDSA', namedCurve: 'P-256' }, true, ['sign', 'verify']);
  const privada = await crypto.subtle.exportKey('jwk', par.privateKey);
  const publica = b64u.enc(await crypto.subtle.exportKey('raw', par.publicKey));
  return { privada, publica };
}
async function jwtVapid(endpoint, privadaJwk, assunto) {
  const aud = new URL(endpoint).origin;
  const cab = b64u.enc(te.encode(JSON.stringify({ typ: 'JWT', alg: 'ES256' })));
  const corpo = b64u.enc(te.encode(JSON.stringify({ aud, exp: Math.floor(Date.now() / 1000) + 12 * 3600, sub: assunto })));
  const chave = await crypto.subtle.importKey('jwk', privadaJwk, { name: 'ECDSA', namedCurve: 'P-256' }, false, ['sign']);
  const ass = await crypto.subtle.sign({ name: 'ECDSA', hash: 'SHA-256' }, chave, te.encode(`${cab}.${corpo}`));
  return `${cab}.${corpo}.${b64u.enc(ass)}`;
}
async function criptografar(texto, p256dh, auth) {
  const uaPub = b64u.dec(p256dh), segredo = b64u.dec(auth);
  const par = await crypto.subtle.generateKey({ name: 'ECDH', namedCurve: 'P-256' }, true, ['deriveBits']);
  const asPub = new Uint8Array(await crypto.subtle.exportKey('raw', par.publicKey));
  const uaChave = await crypto.subtle.importKey('raw', uaPub, { name: 'ECDH', namedCurve: 'P-256' }, false, []);
  const compartilhado = new Uint8Array(await crypto.subtle.deriveBits({ name: 'ECDH', public: uaChave }, par.privateKey, 256));
  const ikm = await hkdf(segredo, compartilhado, junta(te.encode('WebPush: info\0'), uaPub, asPub), 32);
  const sal = crypto.getRandomValues(new Uint8Array(16));
  const cek = await hkdf(sal, ikm, te.encode('Content-Encoding: aes128gcm\0'), 16);
  const nonce = await hkdf(sal, ikm, te.encode('Content-Encoding: nonce\0'), 12);
  const k = await crypto.subtle.importKey('raw', cek, 'AES-GCM', false, ['encrypt']);
  const cifra = new Uint8Array(await crypto.subtle.encrypt({ name: 'AES-GCM', iv: nonce }, k, junta(te.encode(texto), new Uint8Array([2]))));
  const rs = new Uint8Array([0, 0, 16, 0]); // 4096
  return junta(sal, rs, new Uint8Array([asPub.length]), asPub, cifra);
}
// Envia; devolve o status HTTP do serviço de push (201 = ok; 404/410 = inscrição vencida)
async function enviarPush(insc, dados, vapid, assunto = 'mailto:flavia.mayumy@gmail.com') {
  const corpo = await criptografar(JSON.stringify(dados), insc.p256dh, insc.auth);
  const jwt = await jwtVapid(insc.endpoint, vapid.privada, assunto);
  const r = await fetch(insc.endpoint, {
    method: 'POST',
    headers: { TTL: '86400', Urgency: 'high', 'Content-Encoding': 'aes128gcm', 'Content-Type': 'application/octet-stream',
      Authorization: `vapid t=${jwt}, k=${vapid.publica}` },
    body: corpo
  });
  return r.status;
}

// ---- Função "notificar": avisa a treinadora quando um aluno finaliza o treino ----
const SB = Deno.env.get('SUPABASE_URL')!;
const SR = Deno.env.get('SUPABASE_SERVICE_ROLE_KEY')!;
const ANON = Deno.env.get('SUPABASE_ANON_KEY')!;
const CORS = { 'Access-Control-Allow-Origin': '*', 'Access-Control-Allow-Headers': 'authorization, apikey, content-type, x-client-info', 'Access-Control-Allow-Methods': 'GET, POST, OPTIONS' };
const json = (d: unknown, s = 200) => new Response(JSON.stringify(d), { status: s, headers: { ...CORS, 'Content-Type': 'application/json' } });

async function rest(caminho: string, opc: RequestInit = {}) {
  const r = await fetch(`${SB}/rest/v1/${caminho}`, { ...opc, headers: { apikey: SR, Authorization: `Bearer ${SR}`, 'Content-Type': 'application/json', Prefer: 'return=representation', ...(opc.headers || {}) } });
  const t = await r.text();
  if (!r.ok) throw new Error(`${r.status} ${t}`);
  return t ? JSON.parse(t) : null;
}

async function obterVapid() {
  let l = await rest('push_config?id=eq.1&select=publica,privada');
  if (!l.length) {
    const v = await gerarVapid();
    await rest('push_config?on_conflict=id', { method: 'POST', headers: { Prefer: 'resolution=ignore-duplicates,return=minimal' }, body: JSON.stringify({ id: 1, publica: v.publica, privada: v.privada }) });
    l = await rest('push_config?id=eq.1&select=publica,privada');
  }
  return l[0];
}

async function enviarPara(userIds: string[], dados: Record<string, unknown>) {
  if (!userIds.length) return { enviados: 0 };
  const vapid = await obterVapid();
  const subs = await rest(`push_inscricoes?user_id=in.(${userIds.join(',')})&select=id,endpoint,p256dh,auth`);
  let enviados = 0;
  for (const s of subs) {
    try {
      const st = await enviarPush(s, dados, vapid);
      if (st === 404 || st === 410) await rest(`push_inscricoes?id=eq.${s.id}`, { method: 'DELETE' });
      else if (st >= 200 && st < 300) enviados++;
      else console.log('push status', st, s.endpoint.slice(0, 60));
    } catch (e) { console.log('push erro', String(e)); }
  }
  return { enviados, inscricoes: subs.length };
}

const primeiroNome = (p: any) => String(p?.nome_social || p?.nome || (p?.email || '').split('@')[0] || 'Aluno').trim().split(/\s+/)[0];

Deno.serve(async (req) => {
  if (req.method === 'OPTIONS') return new Response('ok', { headers: CORS });
  try {
    const url = new URL(req.url);
    const corpo = req.method === 'POST' ? await req.json().catch(() => ({})) : {};
    const acao = url.searchParams.get('acao') || corpo.acao;

    if (acao === 'chave') return json({ chave: (await obterVapid()).publica });

    if (acao === 'teste') {
      const tok = (req.headers.get('authorization') || '').replace(/^Bearer\s+/i, '');
      const u = await fetch(`${SB}/auth/v1/user`, { headers: { apikey: ANON, Authorization: `Bearer ${tok}` } });
      if (!u.ok) return json({ erro: 'não autenticado' }, 401);
      const user = await u.json();
      const r = await enviarPara([user.id], { title: 'Notificações ativadas ✅', body: 'É assim que você vai saber quando um aluno finalizar o treino.', url: '#/', tag: 'teste' });
      return json(r);
    }

    if (corpo.checkin_id) {
      // marca como notificado (só uma vez e só check-ins recentes)
      const desde = new Date(Date.now() - 10 * 60 * 1000).toISOString();
      const marc = await rest(`checkins?id=eq.${encodeURIComponent(corpo.checkin_id)}&notificado_em=is.null&created_at=gte.${desde}&select=id,aluno_id,nota,treino_nome`,
        { method: 'PATCH', body: JSON.stringify({ notificado_em: new Date().toISOString() }) });
      if (!marc.length) return json({ ignorado: true });
      const c = marc[0];
      const [aluno] = await rest(`profiles?id=eq.${c.aluno_id}&select=nome,nome_social,email,papel`);
      if (!aluno || aluno.papel === 'treinadora') return json({ ignorado: true });
      const nome = primeiroNome(aluno);
      const nota = String(c.nota || '').trim().slice(0, 180);
      const treinadoras = (await rest('profiles?papel=eq.treinadora&select=id')).map((p: any) => p.id);
      const r = await enviarPara(treinadoras, {
        title: 'Treino finalizado',
        body: nota ? `${nome}: ${nota}` : `${nome} finalizou o treino!`,
        url: `#/aluno/${c.aluno_id}/checkin`, tag: `checkin-${c.id}`
      });
      return json(r);
    }
    return json({ erro: 'pedido inválido' }, 400);
  } catch (e) {
    console.log('erro', String(e));
    return json({ erro: String(e) }, 500);
  }
});
