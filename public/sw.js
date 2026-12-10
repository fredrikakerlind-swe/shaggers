// Shaggers service worker.
// Step 1: only makes the app installable. Push notifications are added in step 4.
self.addEventListener("install", () => self.skipWaiting());
self.addEventListener("activate", (event) => event.waitUntil(self.clients.claim()));
self.addEventListener("fetch", () => {
  // Network only: always show fresh sign-ups and scores.
});
