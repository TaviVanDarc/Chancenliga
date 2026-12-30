// Web Push (RFC 8291, aes128gcm) und VAPID (RFC 8292) nur mit Web Crypto.
// Läuft in Deno (Supabase Edge Functions) und in Node 20+ (Tests).
const te = new TextEncoder();
const subtle = globalThis.crypto.subtle;

export function b64u(buf) {
  const b = buf instanceof Uint8Array ? buf : new Uint8Array(buf);
  let s = '';
  for (const x of b) s += String.fromCharCode(x);
  return btoa(s).replace(/\+/g, '-').replace(/\//g, '_').replace(/=+$/, '');
}
export function unb64u(str) {
  const s = str.replace(/-/g, '+').replace(/_/g, '/') + '==='.slice((str.length + 3) % 4);
  return Uint8Array.from(atob(s), c => c.charCodeAt(0));
}
const cat = (...a) => { const r = new Uint8Array(a.reduce((n, x) => n + x.length, 0)); let o = 0; for (const x of a) { r.set(x, o); o += x.length; } return r; };

async function hmac(key, data) {
  const k = await subtle.importKey('raw', key, { name: 'HMAC', hash: 'SHA-256' }, false, ['sign']);
  return new Uint8Array(await subtle.sign('HMAC', k, data));
}
// HKDF mit genau einem Expand-Block (reicht für <= 32 Byte)
const hkdf = async (salt, ikm, info, len) => (await hmac(await hmac(salt, ikm), cat(info, new Uint8Array([1])))).slice(0, len);

function jwkFrom(pub, priv) {
  const p = unb64u(pub);
  const j = { kty: 'EC', crv: 'P-256', x: b64u(p.slice(1, 33)), y: b64u(p.slice(33, 65)), ext: true };
  if (priv) j.d = priv;
  return j;
}

// Verschlüsselt mit vorgegebenem Server-Schlüsselpaar und Salt (für Tests); sonst zufällig.
export async function encrypt(payload, p256dh, auth, fixed) {
  const uaPub = unb64u(p256dh), authSecret = unb64u(auth);
  let asPriv, asPub, salt;
  if (fixed) {
    asPriv = await subtle.importKey('jwk', jwkFrom(fixed.asPublic, fixed.asPrivate), { name: 'ECDH', namedCurve: 'P-256' }, false, ['deriveBits']);
    asPub = unb64u(fixed.asPublic); salt = unb64u(fixed.salt);
  } else {
    const kp = await subtle.generateKey({ name: 'ECDH', namedCurve: 'P-256' }, true, ['deriveBits']);
    asPriv = kp.privateKey; asPub = new Uint8Array(await subtle.exportKey('raw', kp.publicKey));
    salt = globalThis.crypto.getRandomValues(new Uint8Array(16));
  }
  const uaKey = await subtle.importKey('raw', uaPub, { name: 'ECDH', namedCurve: 'P-256' }, false, []);
  const ecdh = new Uint8Array(await subtle.deriveBits({ name: 'ECDH', public: uaKey }, asPriv, 256));
  const ikm = await hkdf(authSecret, ecdh, cat(te.encode('WebPush: info\0'), uaPub, asPub), 32);
  const cek = await hkdf(salt, ikm, te.encode('Content-Encoding: aes128gcm\0'), 16);
  const nonce = await hkdf(salt, ikm, te.encode('Content-Encoding: nonce\0'), 12);
  const data = typeof payload === 'string' ? te.encode(payload) : payload;
  const k = await subtle.importKey('raw', cek, 'AES-GCM', false, ['encrypt']);
  const ct = new Uint8Array(await subtle.encrypt({ name: 'AES-GCM', iv: nonce }, k, cat(data, new Uint8Array([2]))));
  const rs = new Uint8Array([0, 0, 16, 0]); // 4096
  return cat(salt, rs, new Uint8Array([asPub.length]), asPub, ct);
}

// VAPID-Kopfzeile (JWT ES256), gültig 12 Stunden
export async function vapidAuth(endpoint, subject, publicKey, privateKey, now = Math.floor(Date.now() / 1000)) {
  const head = b64u(te.encode(JSON.stringify({ typ: 'JWT', alg: 'ES256' })));
  const body = b64u(te.encode(JSON.stringify({ aud: new URL(endpoint).origin, exp: now + 12 * 3600, sub: subject })));
  const key = await subtle.importKey('jwk', jwkFrom(publicKey, privateKey), { name: 'ECDSA', namedCurve: 'P-256' }, false, ['sign']);
  const sig = new Uint8Array(await subtle.sign({ name: 'ECDSA', hash: 'SHA-256' }, key, te.encode(head + '.' + body)));
  return `vapid t=${head}.${body}.${b64u(sig)}, k=${publicKey}`;
}

// Eine Nachricht an ein Abo schicken; liefert den HTTP-Status (0 bei Netzwerkfehler)
export async function sendPush(sub, payload, vapid, fetchFn = fetch, urgency = 'normal') {
  try {
    const body = await encrypt(JSON.stringify(payload), sub.p256dh, sub.auth);
    const res = await fetchFn(sub.endpoint, {
      method: 'POST',
      headers: {
        Authorization: await vapidAuth(sub.endpoint, vapid.subject, vapid.publicKey, vapid.privateKey),
        'Content-Encoding': 'aes128gcm',
        'Content-Type': 'application/octet-stream',
        TTL: '86400',
        Urgency: urgency,
      },
      body,
    });
    return res.status;
  } catch (_e) {
    return 0;
  }
}
