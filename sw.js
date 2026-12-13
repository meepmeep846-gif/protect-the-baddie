// Network-first service worker: always try for the latest build, fall back to the cache offline.
const CACHE = "polyforge-v2";
// The build's own files carry a hash in their names; only the newest of each kind is kept.
const BUILD_FILE = /polyforge-[0-9a-f]+(_bg\.wasm|\.js)$/;

self.addEventListener("install", (event) => {
  self.skipWaiting();
  event.waitUntil(caches.open(CACHE).then((cache) => cache.addAll(["./", "./index.html"]).catch(() => {})));
});

self.addEventListener("activate", (event) => {
  event.waitUntil(
    caches
      .keys()
      .then((keys) => Promise.all(keys.filter((k) => k !== CACHE).map((k) => caches.delete(k))))
      .then(() => self.clients.claim())
  );
});

// Stores a response, dropping older builds' files of the same kind.
async function remember(request, response) {
  const cache = await caches.open(CACHE);
  const url = new URL(request.url);
  const kind = url.pathname.match(BUILD_FILE);
  if (kind) {
    for (const old of await cache.keys()) {
      const m = new URL(old.url).pathname.match(BUILD_FILE);
      if (m && m[1] === kind[1] && old.url !== request.url) await cache.delete(old);
    }
  }
  await cache.put(request, response);
}

self.addEventListener("fetch", (event) => {
  if (event.request.method !== "GET") return;
  const url = new URL(event.request.url);
  // Update checks always go to the network and are never stored.
  if (url.searchParams.has("update-check")) return;
  event.respondWith(
    fetch(event.request)
      .then((response) => {
        if (response.ok) {
          const copy = response.clone();
          event.waitUntil(remember(event.request, copy));
        }
        return response;
      })
      .catch(() => caches.match(event.request).then((r) => r || caches.match("./index.html")))
  );
});
