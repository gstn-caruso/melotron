const offlineCache = "melotron-offline-v2";
const offlinePages = { es: "/sin-conexion?idioma=es", en: "/sin-conexion?idioma=en" };

self.addEventListener("install", (event) => {
  event.waitUntil(caches.open(offlineCache).then((cache) => cache.addAll(Object.values(offlinePages))));
  self.skipWaiting();
});

self.addEventListener("activate", (event) => {
  event.waitUntil(caches.keys().then((keys) => Promise.all(
    keys.filter((key) => key.startsWith("melotron-offline-") && key !== offlineCache).map((key) => caches.delete(key))
  )).then(() => self.clients.claim()));
});

self.addEventListener("fetch", (event) => {
  if (event.request.mode === "navigate" && event.request.method === "GET") {
    const language = navigator.languages.map((entry) => entry.split("-")[0]).find((entry) => entry in offlinePages);
    event.respondWith(fetch(event.request).catch(() => caches.match(offlinePages[language || "es"])));
  }
});
