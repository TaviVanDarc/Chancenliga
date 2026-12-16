// Prüft die Web-Push-Verschlüsselung gegen RFC 8291 Anhang A und die VAPID-Signatur. Aufruf: node tests/push/webpush_test.mjs
import { encrypt, vapidAuth, b64u, unb64u } from '../../supabase/functions/push-senden/webpush.js';
const v = {
  plain: 'V2hlbiBJIGdyb3cgdXAsIEkgd2FudCB0byBiZSBhIHdhdGVybWVsb24',
  asPublic: 'BP4z9KsN6nGRTbVYI_c7VJSPQTBtkgcy27mlmlMoZIIgDll6e3vCYLocInmYWAmS6TlzAC8wEqKK6PBru3jl7A8',
  asPrivate: 'yfWPiYE-n46HLnH0KqZOF1fJJU3MYrct3AELtAQ-oRw',
  uaPublic: 'BCVxsr7N_eNgVRqvHtD0zTZsEc6-VV-JvLexhqUzORcxaOzi6-AYWXvTBHm4bjyPjs7Vd8pZGH6SRpkNtoIAiw4',
  salt: 'DGv6ra1nlYgDCS1FRnbzlw', auth: 'BTBZMqHH6r4Tts7J_aSIgg',
  header: 'DGv6ra1nlYgDCS1FRnbzlwAAEABBBP4z9KsN6nGRTbVYI_c7VJSPQTBtkgcy27mlmlMoZIIgDll6e3vCYLocInmYWAmS6TlzAC8wEqKK6PBru3jl7A8',
  ct: '8pfeW0KbunFT06SuDKoJH9Ql87S1QUrdirN6GcG7sFz1y1sqLgVi1VhjVkHsUoEsbI_0LpXMuGvnzQ',
};
const out = await encrypt(unb64u(v.plain), v.uaPublic, v.auth, { asPublic: v.asPublic, asPrivate: v.asPrivate, salt: v.salt });
const ok1 = b64u(out.slice(0, 86)) === v.header, ok2 = b64u(out.slice(86)) === v.ct;
console.log('RFC 8291 Kopf', ok1, 'Chiffrat', ok2);
// VAPID: Signatur mit öffentlichem Schlüssel prüfen
const kp = await crypto.subtle.generateKey({ name: 'ECDSA', namedCurve: 'P-256' }, true, ['sign', 'verify']);
const pub = b64u(await crypto.subtle.exportKey('raw', kp.publicKey)), priv = (await crypto.subtle.exportKey('jwk', kp.privateKey)).d;
const h = await vapidAuth('https://fcm.googleapis.com/fcm/send/abc', 'https://chancenliga.de', pub, priv, 1800000000);
const [, t, k] = h.match(/^vapid t=([^,]+), k=(.+)$/);
const [a, b, s] = t.split('.');
const okSig = await crypto.subtle.verify({ name: 'ECDSA', hash: 'SHA-256' }, kp.publicKey, unb64u(s), new TextEncoder().encode(a + '.' + b));
const claims = JSON.parse(new TextDecoder().decode(unb64u(b)));
console.log('VAPID Signatur', okSig, 'aud', claims.aud, 'k', k === pub, 'sig64', unb64u(s).length === 64);
process.exit(ok1 && ok2 && okSig ? 0 : 1);
