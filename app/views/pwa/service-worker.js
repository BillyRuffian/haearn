// Haearn Service Worker
// Provides offline support and caching for the PWA

const CACHE_VERSION = 'haearn-v10';
const STATIC_CACHE = `${CACHE_VERSION}-static`;
const WORKOUT_CACHE = `${CACHE_VERSION}-workout`;
const WORKOUT_LEASE = 'X-Haearn-Offline-Workout';
const WORKOUT_ROUTE = /^\/workouts\/[1-9]\d*$/;
const SESSION_CHANGE = /^\/(?:session|registration|passwords|settings\/update_password|admin\/stop_impersonating|admin\/users\/\d+\/impersonate)(?:[/.]|$)/;
const PUBLIC_ICONS = [
  '/favicon.svg',
  '/favicon.ico',
  '/apple-touch-icon.png',
  '/web-app-manifest-192x192.png',
  '/web-app-manifest-512x512.png',
  '/icon.png',
  '/icon.svg'
];
let sessionChanges = 0;
let workoutCacheTask = Promise.resolve();

self.addEventListener('install', (event) => {
  event.waitUntil(
    caches.open(STATIC_CACHE)
      .then(async (cache) => {
        await cache.add('/manifest.json');
        await Promise.allSettled(PUBLIC_ICONS.map((path) => cache.add(path)));
      })
      .then(() => self.skipWaiting())
  );
});

self.addEventListener('activate', (event) => {
  event.waitUntil(
    caches.keys()
      .then((keys) => Promise.all(keys
        .filter((key) => key.startsWith('haearn-') && key !== STATIC_CACHE && key !== WORKOUT_CACHE)
        .map((key) => caches.delete(key))))
      .then(() => self.clients.claim())
      .then(() => refreshNotificationBadge())
  );
});

self.addEventListener('fetch', (event) => {
  const { request } = event;
  const url = new URL(request.url);
  if (url.origin !== location.origin) return;

  if (url.pathname.startsWith('/notifications') || isPrivateImagePath(url.pathname)) {
    event.respondWith(fetch(request, { cache: 'no-store' }));
  } else if (request.method !== 'GET') {
    if (SESSION_CHANGE.test(url.pathname)) event.respondWith(changeSession(request));
  } else if (isStaticAsset(url.pathname)) {
    event.respondWith(cacheFirst(request));
  } else if (isFullPage(request)) {
    event.respondWith(servePage(request, url));
  }
});

function isPrivateImagePath(pathname) {
  return pathname.startsWith('/rails/active_storage/') ||
    /^\/gyms\/[^/]+\/machines\/[^/]+\/photos\/[^/]+\/?$/.test(pathname) ||
    /^\/progress_photos\/[^/]+\/image(?:\.[^/]+)?\/?$/.test(pathname) ||
    /^\/api\/v1\/(?:library\/equipment\/[^/]+\/photos|progress-photos)\/[^/]+\/image(?:\.[^/]+)?\/?$/.test(pathname);
}

function isStaticAsset(pathname) {
  return pathname === '/manifest.json' || PUBLIC_ICONS.includes(pathname) ||
    (pathname.startsWith('/assets/') && /\.(m?js|css|png|jpe?g|gif|svg|webp|woff2?|ttf|eot|ico)$/.test(pathname));
}

function isFullPage(request) {
  const accept = request.headers.get('Accept');
  return !request.headers.has('Turbo-Frame') && !accept?.includes('text/vnd.turbo-stream.html') &&
    (request.mode === 'navigate' || accept?.includes('text/html'));
}

async function cacheFirst(request) {
  try {
    const cache = await caches.open(STATIC_CACHE);
    const cached = await cache.match(request);
    if (cached) return cached;

    const response = await fetch(request);
    if (response.ok && !response.redirected && !response.headers.get('Cache-Control')?.includes('no-store') &&
        !response.headers.get('Content-Type')?.includes('text/html')) {
      await cache.put(request, response.clone()).catch(() => {});
    }
    return response;
  } catch (_) {
    return new Response('Offline', { status: 503 });
  }
}

function updateWorkoutCache(action) {
  workoutCacheTask = workoutCacheTask.catch(() => {}).then(action);
  return workoutCacheTask;
}

async function changeSession(request) {
  sessionChanges += 1;
  try {
    await updateWorkoutCache(() => caches.delete(WORKOUT_CACHE)).catch(() => {});
    return await fetch(request, { cache: 'no-store' });
  } finally {
    sessionChanges -= 1;
  }
}

async function browserWorkoutScope() {
  if (sessionChanges) return null;
  try {
    const cookie = await self.cookieStore?.get('haearn_workout_scope');
    return !sessionChanges && /^[a-f0-9]{64}$/.test(cookie?.value) ? cookie.value : null;
  } catch (_) {
    return null;
  }
}

function hasWorkoutLease(response, scope) {
  const lease = /^([a-f0-9]{64}):([0-9]{1,14})$/.exec(response?.headers.get(WORKOUT_LEASE) || '');
  return lease && lease[1] === scope && Number(lease[2]) * 1000 > Date.now();
}

async function rememberWorkout(request, response, scope) {
  if (scope !== await browserWorkoutScope() || sessionChanges) return;

  const cache = await caches.open(WORKOUT_CACHE);
  if (!response.ok || response.redirected || !hasWorkoutLease(response, scope)) {
    await cache.delete(request, { ignoreVary: true });
    return;
  }

  // The cached page never participates in setting browser authentication cookies.
  const headers = new Headers(response.headers);
  ['Set-Cookie', 'Content-Length', 'Content-Encoding', 'Vary'].forEach((name) => headers.delete(name));
  await cache.put(request, new Response(response.clone().body, { headers }));
  const requests = await cache.keys();
  await Promise.all(requests.filter((saved) => saved.url !== request.url).map((saved) => cache.delete(saved)));
}

async function offlineWorkout() {
  const scope = await browserWorkoutScope();
  if (!scope) return null;

  return updateWorkoutCache(async () => {
    const cache = await caches.open(WORKOUT_CACHE);
    const [saved] = await cache.keys();
    if (!saved) return null;
    const url = new URL(saved.url);
    const response = await cache.match(saved);
    if (url.origin !== location.origin || url.search || !WORKOUT_ROUTE.test(url.pathname) ||
        !hasWorkoutLease(response, scope)) {
      await cache.delete(saved);
      return null;
    }
    return scope === await browserWorkoutScope() ? { url, response, scope } : null;
  });
}

async function servePage(request, url) {
  const canSave = WORKOUT_ROUTE.test(url.pathname) && !url.search;
  const scope = canSave ? await browserWorkoutScope() : null;
  let response;
  try {
    response = await fetch(request, { cache: 'no-store' });
  } catch (_) {
    const saved = await offlineWorkout().catch(() => null);
    const workout = saved && saved.scope === await browserWorkoutScope() ? saved : null;
    if (workout && workout.url.href === url.href) return workout.response;
    return offlinePage(workout?.url.pathname);
  }

  if (scope) await updateWorkoutCache(() => rememberWorkout(request, response, scope)).catch(() => {});
  return response;
}

function offlinePage(workoutPath) {
  const resume = workoutPath ? `<p><a href="${workoutPath}">Resume cached workout</a></p>` : '';
  return new Response(`<!doctype html><html lang="en"><meta charset="utf-8">
    <meta name="viewport" content="width=device-width, initial-scale=1">
    <title>Haearn is offline</title><body><main><h1>Haearn is offline</h1>
    <p>Reconnect to load this page.</p>${resume}</main></body></html>`, {
    status: 503, headers: { 'Content-Type': 'text/html; charset=utf-8', 'Cache-Control': 'no-store' }
  });
}

// Background sync for offline workouts
self.addEventListener('sync', (event) => {
  if (event.tag === 'sync-workouts') {
    event.waitUntil(Promise.all([syncOfflineWorkouts(), refreshNotificationBadge()]));
  }
});

async function syncOfflineWorkouts() {
  // This will be called when the app comes back online
  // The actual sync logic is handled by the Stimulus controller
  const clients = await self.clients.matchAll();
  clients.forEach((client) => {
    client.postMessage({ type: 'SYNC_WORKOUTS' });
  });
}

// Workers sleep between events. Reconcile with the server whenever the platform
// wakes us; never use a timer or a silent push to keep the worker alive.
let badgeRefresh = Promise.resolve();

async function notificationStatus() {
  const response = await fetch('/notifications/status', {
    credentials: 'same-origin', cache: 'no-store', headers: { Accept: 'application/json' }
  });
  if (response.status === 401) return { unread_count: 0, user_id: null };
  if (!response.ok || response.redirected) throw new Error('Notification status unavailable');
  const status = await response.json();
  if (!Number.isSafeInteger(status.unread_count) || status.unread_count < 0) throw new Error('Invalid unread count');
  return status;
}

async function applyNotificationBadge(count) {
  if (!Number.isSafeInteger(count) || count < 0) return;
  try {
    if (count === 0 && self.navigator.clearAppBadge) await self.navigator.clearAppBadge();
    else if (self.navigator.setAppBadge) await self.navigator.setAppBadge(count);
  } catch (_) { /* The browser or OS may disable icon badges. */ }
}

function refreshNotificationBadge(fallbackCount) {
  // Serialize updates so a slow earlier response cannot replace a newer count.
  badgeRefresh = badgeRefresh.catch(() => {}).then(async () => {
    let status;
    try {
      status = await notificationStatus();
    } catch (_) {
      // Offline is unknown, not zero. A received push can supply an initial count.
      await applyNotificationBadge(fallbackCount);
      return null;
    }
    await applyNotificationBadge(status.unread_count);
    if (status.unread_count === 0) {
      try {
        const displayed = await self.registration.getNotifications();
        displayed.filter(item => item.data?.kind === 'workout_analysis').forEach(item => item.close());
      } catch (_) { /* Banner cleanup must not overwrite an authoritative badge. */ }
    }
    return status;
  });
  return badgeRefresh;
}

async function refreshNotificationClients() {
  const windows = await self.clients.matchAll({ type: 'window', includeUncontrolled: true });
  windows.forEach(client => client.postMessage({ type: 'NOTIFICATIONS_CHANGED' }));
}

self.addEventListener('message', event => {
  if (event.data?.type === 'REFRESH_NOTIFICATION_BADGE') event.waitUntil(refreshNotificationBadge());
});

// Every received push must display a visible notification, especially on iOS.
// Foreground suppression happens on the server before it sends the push.
self.addEventListener('push', event => {
  event.waitUntil((async () => {
    let payload;
    try { payload = event.data?.json(); } catch (_) { /* Use a safe visible fallback. */ }
    const title = payload?.title || 'Haearn notification';
    const options = payload?.options || { body: 'Open Haearn for your latest update.', data: { path: '/' } };
    await self.registration.showNotification(title, options);
    await refreshNotificationBadge(payload?.unread_count);
    await refreshNotificationClients();
  })());
});

self.addEventListener('notificationclick', event => {
  event.notification.close();
  event.waitUntil((async () => {
    const data = event.notification.data || {};
    let target = new URL(data.path || '/', self.location.origin);
    if (target.origin !== self.location.origin) target = new URL('/', self.location.origin);
    // Open/focus promptly while the notification-click gesture is still active.
    const windows = await self.clients.matchAll({ type: 'window', includeUncontrolled: true });
    const existing = windows.find(client => client.url === target.href);
    const opened = existing ? existing.focus() : self.clients.openWindow(target.href);
    try {
      const status = await notificationStatus();
      if (data.kind === 'workout_analysis' && Number.isSafeInteger(data.notification_id) &&
          status.user_id && (!data.user_id || status.user_id === data.user_id)) {
        await fetch(`/notifications/${data.notification_id}/read`, {
          method: 'PATCH', credentials: 'same-origin', cache: 'no-store',
          headers: { 'X-CSRF-Token': status.csrf_token, Accept: 'application/json' }
        });
      }
    } catch (_) { /* Opening the app still works offline; the review acknowledges on resume. */ }
    await opened;
    await refreshNotificationBadge();
    await refreshNotificationClients();
  })());
});

self.addEventListener('notificationclose', event => {
  // Dismissing a banner does not mean its review was read.
  event.waitUntil(refreshNotificationBadge());
});
