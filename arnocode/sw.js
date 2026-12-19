// Tiene una copia di ARNOCODE sul telefono, per aprirla senza internet.
const COPIA='arnocode-b5d8a8d3', FILE=['./','index.html','manifest.webmanifest','icona-180.png','icona-512.png'];
self.addEventListener('install',e=>e.waitUntil(caches.open(COPIA).then(c=>c.addAll(FILE)).then(()=>self.skipWaiting())));
self.addEventListener('activate',e=>e.waitUntil(caches.keys().then(k=>Promise.all(k.filter(n=>n.startsWith('arnocode-')&&n!=COPIA).map(n=>caches.delete(n)))).then(()=>self.clients.claim())));
self.addEventListener('fetch',e=>{
  const u=new URL(e.request.url);
  if(e.request.method!='GET'||u.origin!=location.origin)return;
  const pagina=e.request.mode=='navigate';
  const trovato=caches.open(COPIA).then(c=>c.match(pagina?'index.html':e.request,{ignoreSearch:true}));
  e.respondWith(trovato.then(r=>r||fetch(e.request)));
  // Se la copia è stata cancellata, alla prima apertura con la rete la ricrea.
  if(pagina)e.waitUntil(trovato.then(r=>r||caches.open(COPIA).then(c=>c.addAll(FILE))).catch(()=>{}));
});
