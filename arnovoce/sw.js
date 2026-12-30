// Tiene l'app sul telefono: si apre anche senza internet.
const VERSIONE = 'arnovoce-1.4.0';
const MOTORE = 'arnovoce-motore-4.4.0';
// La libreria pubblica del riconoscimento, a versione fissa.
const LIBRERIA = 'https://cdn.jsdelivr.net/npm/@huggingface/transformers@4.4.0/dist/transformers.min.js';
const PAGINA = ['./', 'index.html', 'testo.js', 'lavoro.js', 'manifest.webmanifest', 'icona-180.png', 'icona-192.png'];

self.addEventListener('install', e => {
  e.waitUntil(caches.open(VERSIONE)
    .then(c => c.addAll(PAGINA.map(u => new Request(u, { cache: 'reload' }))))
    .then(() => self.skipWaiting()));
});
self.addEventListener('activate', e => {
  // Solo le cache di ArnoVoce: le altre app dello stesso sito non si toccano.
  e.waitUntil(caches.keys()
    .then(k => Promise.all(k.filter(n => n.startsWith('arnovoce-') && n !== VERSIONE && n !== MOTORE).map(n => caches.delete(n))))
    .then(() => self.clients.claim()));
});
self.addEventListener('fetch', e => {
  const u = new URL(e.request.url);
  if (e.request.method !== 'GET' || (u.href !== LIBRERIA && !u.href.startsWith(self.registration.scope))) return;
  const motore = u.href === LIBRERIA || u.pathname.includes('/motore/');
  e.respondWith((async () => {
    const c = await caches.open(motore ? MOTORE : VERSIONE);
    const salvata = await c.match(e.request, { ignoreSearch: true });
    if (motore && salvata) return salvata;
    // Pagina: prima la versione nuova da internet, altrimenti quella salvata.
    try {
      const r = await fetch(e.request, motore ? {} : { cache: 'no-cache', signal: AbortSignal.timeout(salvata ? 4000 : 60000) });
      if (r.ok) { try { await c.put(e.request, r.clone()); } catch {} }
      return r;
    } catch (err) {
      if (salvata) return salvata;
      throw err;
    }
  })());
});
self.addEventListener('notificationclick', e => {
  e.notification.close();
  e.waitUntil(self.clients.matchAll({ type: 'window' }).then(c => {
    const qui = c.find(x => x.url.startsWith(self.registration.scope));
    return qui ? qui.focus() : self.clients.openWindow('./');
  }));
});
