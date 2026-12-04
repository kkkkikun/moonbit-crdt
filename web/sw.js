// Offline cache for the v0.2 board demo.
//
// The page and the compiled MoonBit bundle are cached at install time; a
// navigation that fails (offline) falls back to the cached index.  Bump the
// cache name whenever the build output changes.
const CACHE = "moonbit-crdt-web-v3";
const ASSETS = ["./", "./index.html", "./app.js", "./host.js"];

self.addEventListener("install", function (event) {
  event.waitUntil(
    caches.open(CACHE).then(function (cache) {
      return cache.addAll(ASSETS);
    }).then(function () {
      return self.skipWaiting();
    })
  );
});

self.addEventListener("activate", function (event) {
  event.waitUntil(self.clients.claim());
});

self.addEventListener("fetch", function (event) {
  if (event.request.method !== "GET") return;
  event.respondWith(
    caches.match(event.request).then(function (hit) {
      if (hit) return hit;
      return fetch(event.request).then(function (response) {
        const copy = response.clone();
        caches.open(CACHE).then(function (cache) {
          cache.put(event.request, copy);
        });
        return response;
      }).catch(function () {
        return caches.match("./index.html");
      });
    })
  );
});
