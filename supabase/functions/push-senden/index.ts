// Edge Function „push-senden“: verschickt Web-Push-Nachrichten.
// Wird nur von der Datenbank aufgerufen (pg_net), geschützt durch ein gemeinsames Geheimnis.
// Erwartet: POST {messages: [{id, endpoint, p256dh, auth, payload}]}
// Antwort:  {results: [{id, status}]}  (status = HTTP-Status des Push-Dienstes, 0 = Netzwerkfehler)
// Secrets (Supabase → Edge Functions → Secrets): PUSH_SECRET, VAPID_PUBLIC_KEY, VAPID_PRIVATE_KEY
import { sendPush } from './webpush.js';

const vapid = {
  subject: 'https://chancenliga.de',
  publicKey: Deno.env.get('VAPID_PUBLIC_KEY') ?? '',
  privateKey: Deno.env.get('VAPID_PRIVATE_KEY') ?? '',
};
const secret = Deno.env.get('PUSH_SECRET') ?? '';

Deno.serve(async (req) => {
  if (req.method !== 'POST' || !secret || req.headers.get('x-push-secret') !== secret) {
    return new Response('nicht erlaubt', { status: 403 });
  }
  let messages: Array<{ id: number; endpoint: string; p256dh: string; auth: string; payload: unknown }> = [];
  try {
    messages = (await req.json()).messages ?? [];
  } catch {
    return new Response('ungültige Anfrage', { status: 400 });
  }
  const results: Array<{ id: number; status: number }> = [];
  for (let i = 0; i < messages.length; i += 10) {
    const chunk = messages.slice(i, i + 10);
    // Abgabe-Erinnerungen sofort zustellen (Handys halten „normal“ im Stromsparmodus zurück), alles andere normal
    const st = await Promise.all(chunk.map(m => {
      const tag = String((m.payload as { tag?: string })?.tag ?? '');
      return sendPush(m, m.payload, vapid, fetch, tag.startsWith('erinnerung') ? 'high' : 'normal');
    }));
    chunk.forEach((m, j) => results.push({ id: m.id, status: st[j] }));
  }
  return new Response(JSON.stringify({ results }), { headers: { 'content-type': 'application/json' } });
});
