// Hash Cannabis Lounge background helper: opens the app without signal, and shows alerts.
const CACHE = 'shiftpos-v5'

self.addEventListener('install', e => {
  self.skipWaiting()
  e.waitUntil((async () => {
    const c = await caches.open(CACHE)
    const res = await fetch('/', { cache: 'no-cache' })
    const html = await res.clone().text()
    await c.put('/', res)
    const assets = [...new Set(html.match(/\/assets\/[^"']+/g) || [])]
    await c.addAll(['/manifest.webmanifest', '/icon-192.png', ...assets])
  })())
})

self.addEventListener('activate', e => {
  e.waitUntil((async () => {
    for (const k of await caches.keys()) if (k !== CACHE) await caches.delete(k)
    await self.clients.claim()
  })())
})

self.addEventListener('fetch', e => {
  const url = new URL(e.request.url)
  if (e.request.method !== 'GET' || url.origin !== location.origin) return
  if (e.request.mode === 'navigate') {
    // Newest page when online; the saved one when not.
    // A weak signal can hang a request for minutes, which looked like "the app won't open". After 4 seconds use the saved page.
    e.respondWith((async () => {
      const net = fetch(e.request).then(r => { if (r.ok) { const copy = r.clone(); caches.open(CACHE).then(c => c.put('/', copy)) } return r })
      const saved = await caches.match('/')
      if (!saved) return net
      const late = new Promise(res => setTimeout(() => res(null), 4000))
      const r = await Promise.race([net.catch(() => null), late])
      return r && r.ok ? r : saved
    })())
    return
  }
  if (url.pathname.startsWith('/assets/') || url.pathname.endsWith('.png')) {
    e.respondWith(caches.match(e.request).then(hit => hit || fetch(e.request).then(r => {
      const copy = r.clone(); caches.open(CACHE).then(c => c.put(e.request, copy)); return r
    })))
  }
})

self.addEventListener('push', e => {
  let d = { title: 'Hash Lounge', body: '', tag: 'shiftpos' }
  try { d = { ...d, ...e.data.json() } } catch { /* plain message */ }
  const urgent = String(d.tag).startsWith('out-')
  e.waitUntil(Promise.all([
    self.registration.showNotification(d.title, {
      body: d.body, tag: d.tag, renotify: true, icon: '/alert-192.png', badge: '/badge-96.png',
      // Stock out waiting: three long buzzes. Everything else: two short ones.
      vibrate: urgent ? [400, 150, 400, 150, 400] : [180, 100, 180], requireInteraction: urgent,
    }),
    // If the app is open, it also slides the alert down on screen.
    self.clients.matchAll({ type: 'window' }).then(ws => ws.forEach(w => w.postMessage({ type: 'alert', title: d.title, body: d.body }))),
  ]))
})

self.addEventListener('notificationclick', e => {
  e.notification.close()
  e.waitUntil(self.clients.matchAll({ type: 'window', includeUncontrolled: true }).then(ws => {
    for (const w of ws) if ('focus' in w) return w.focus()
    return self.clients.openWindow('/')
  }))
})
