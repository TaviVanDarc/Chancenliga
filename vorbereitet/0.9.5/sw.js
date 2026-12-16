// Chancenliga: Hintergrund-Helfer für die Web-App.
// Seiten kommen immer frisch aus dem Netz; nur ohne Verbindung hilft der Zwischenspeicher aus.
const CACHE = 'chancenliga-v1';
const SHELL = ['./', './index.html', './manifest.webmanifest', './icons/icon-192.png', './icons/apple-touch-icon.png'];

self.addEventListener('install', ev => {
  ev.waitUntil(caches.open(CACHE).then(c => c.addAll(SHELL)).catch(() => {}));
  self.skipWaiting();
});

self.addEventListener('activate', ev => {
  ev.waitUntil(caches.keys().then(keys => Promise.all(keys.filter(k => k !== CACHE).map(k => caches.delete(k)))).then(() => self.clients.claim()));
});

self.addEventListener('fetch', ev => {
  const req = ev.request;
  const url = new URL(req.url);
  // Nur eigene Dateien; Datenbank, Schriften und Bibliotheken laufen direkt übers Netz.
  if (req.method !== 'GET' || url.origin !== self.location.origin) return;
  ev.respondWith(
    fetch(req).then(res => {
      if (res.ok) { const copy = res.clone(); caches.open(CACHE).then(c => c.put(req, copy)); }
      return res;
    }).catch(() => caches.match(req).then(hit => hit || caches.match('./index.html')))
  );
});
