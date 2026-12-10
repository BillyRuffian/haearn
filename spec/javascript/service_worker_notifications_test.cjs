const { test } = require('node:test')
const assert = require('node:assert/strict')
const { readFileSync } = require('node:fs')
const { resolve } = require('node:path')
const vm = require('node:vm')

function worker({ badgeSupported = true, cachedPaths = [] } = {}) {
  const handlers = {}, badges = [], shown = [], requests = [], messages = [], opened = []
  const state = { count: 2, user: 1, offline: false, unauthorized: false, failure: false }
  const fetch = async (request, options = {}) => {
    const url = typeof request === 'string' ? request : request.url
    requests.push({ url, options })
    if (state.offline) throw new Error('Offline')
    if (state.page && !new URL(url, 'https://haearn.test').pathname.startsWith('/notifications')) {
      return state.page(request)
    }
    if (url.endsWith('/read') && options.method === 'PATCH') state.count--
    return {
      ok: !state.unauthorized && !state.failure,
      status: state.unauthorized ? 401 : state.failure ? 500 : 200,
      redirected: false,
      json: async () => ({ unread_count: state.count, user_id: state.user, csrf_token: 'csrf-test' })
    }
  }
  const client = { url: 'https://haearn.test/', postMessage: data => messages.push(data), focus: async () => {} }
  const self = {
    location: { origin: 'https://haearn.test' },
    cookieStore: { get: async () => state.scope ? { value: state.scope } : null },
    navigator: badgeSupported ? {
      setAppBadge: async count => badges.push(['set', count]),
      clearAppBadge: async () => badges.push(['clear'])
    } : {},
    addEventListener: (name, callback) => { handlers[name] = callback },
    clients: {
      claim: async () => {}, matchAll: async () => [client],
      openWindow: async url => { opened.push(url) }
    },
    registration: {
      showNotification: async (title, options) => shown.push({ title, options }),
      getNotifications: async () => []
    }
  }
  const cacheURL = request => new URL(request.url || request, self.location.origin).href
  const stores = new Map([
    ['haearn-v9-dynamic', new Map(cachedPaths.map(path => [cacheURL(path), new Response('old private content')]))]
  ])
  const caches = {
    keys: async () => [...stores.keys()],
    delete: async name => stores.delete(name),
    open: async name => {
      if (!stores.has(name)) stores.set(name, new Map())
      const cache = stores.get(name)
      return {
        keys: async () => [...cache.keys()].map(url => ({ url })),
        delete: async request => cache.delete(cacheURL(request)),
        put: async (request, response) => cache.set(cacheURL(request), response),
        match: async request => cache.get(cacheURL(request))?.clone()
      }
    }
  }
  const context = vm.createContext({ self, location: self.location, URL, Headers, Response, fetch, console, caches })
  vm.runInContext(readFileSync(resolve(__dirname, '../../app/views/pwa/service-worker.js'), 'utf8'), context)
  async function emit(name, data = {}) {
    const pending = []
    handlers[name]({ ...data, waitUntil: promise => pending.push(promise), respondWith: promise => pending.push(promise) })
    if (name !== 'fetch') assert.equal(pending.length, 1, 'event lifetime must be extended synchronously')
    const [response] = await Promise.all(pending)
    return response
  }
  const navigate = (path, options = {}) => emit('fetch', { request: {
    url: cacheURL(path), method: 'GET', mode: 'navigate', headers: new Headers({ Accept: 'text/html' }), ...options
  } })
  return { state, badges, shown, requests, messages, opened, emit, client, self, stores, navigate }
}

test('a push displays a notification and sets the current server count instead of stale payload data', async () => {
  const w = worker()
  w.state.count = 3
  await w.emit('push', { data: { json: () => ({ title: 'Review ready', options: { data: { kind: 'workout_analysis' } }, unread_count: 99 }) } })
  assert.equal(w.shown[0].title, 'Review ready')
  assert.deepEqual(w.badges, [['set', 3]])
  assert.equal(w.requests[0].options.cache, 'no-store')
  assert.equal(w.requests[0].options.credentials, 'same-origin')
  assert.equal(w.messages[0].type, 'NOTIFICATIONS_CHANGED')
})

test('offline push uses the supplied count, then resume fetches and clears a read badge', async () => {
  const w = worker()
  w.state.offline = true
  await w.emit('push', { data: { json: () => ({ title: 'Review ready', unread_count: 4 }) } })
  assert.deepEqual(w.badges, [['set', 4]])
  w.state.offline = false
  w.state.count = 0
  await w.emit('message', { data: { type: 'REFRESH_NOTIFICATION_BADGE' } })
  assert.deepEqual(w.badges.at(-1), ['clear'])
})

test('network/server failures keep the previous badge rather than interpreting them as zero', async () => {
  const w = worker()
  w.state.failure = true
  await w.emit('message', { data: { type: 'REFRESH_NOTIFICATION_BADGE' } })
  w.state.offline = true
  await w.emit('message', { data: { type: 'REFRESH_NOTIFICATION_BADGE' } })
  assert.deepEqual(w.badges, [])
})

test('sign-out clears the badge even if a late push contains an old count', async () => {
  const w = worker()
  w.state.unauthorized = true
  await w.emit('push', { data: { json: () => ({ title: 'Review ready', unread_count: 9 }) } })
  assert.deepEqual(w.badges, [['clear']])
})

test('banner cleanup failures cannot restore a stale badge after sign-out', async () => {
  const w = worker()
  w.state.unauthorized = true
  w.self.registration.getNotifications = async () => { throw new Error('Unavailable') }
  await w.emit('push', { data: { json: () => ({ title: 'Review ready', unread_count: 9 }) } })
  assert.deepEqual(w.badges, [['clear']])
})

test('notification clicks open the exact review, authenticate the read, and reconcile remaining unread count', async () => {
  const w = worker()
  let closed = false
  await w.emit('notificationclick', { notification: { close: () => { closed = true }, data: {
    kind: 'workout_analysis', notification_id: 7, user_id: 1, path: '/workouts/4?analysis_id=5#ai-coaching'
  } } })
  assert.equal(closed, true)
  assert.equal(w.opened[0], 'https://haearn.test/workouts/4?analysis_id=5#ai-coaching')
  assert.equal(w.requests.find(row => row.options.method === 'PATCH').options.headers['X-CSRF-Token'], 'csrf-test')
  assert.deepEqual(w.badges.at(-1), ['set', 1])
})

test('a last-review click clears the badge and focuses an already open matching window', async () => {
  const w = worker()
  w.state.count = 1
  w.client.url = 'https://haearn.test/workouts/4?analysis_id=5#ai-coaching'
  let focused = false
  w.client.focus = async () => { focused = true }
  await w.emit('notificationclick', { notification: { close: () => {}, data: {
    kind: 'workout_analysis', notification_id: 7, user_id: 1, path: '/workouts/4?analysis_id=5#ai-coaching'
  } } })
  assert.equal(focused, true)
  assert.deepEqual(w.badges.at(-1), ['clear'])
})

test('clicks cannot read another signed-in account notification or navigate off-origin', async () => {
  const w = worker()
  w.client.url = 'https://haearn.test/settings'
  await w.emit('notificationclick', { notification: { close: () => {}, data: {
    kind: 'workout_analysis', notification_id: 7, user_id: 2, path: 'https://other.test/private'
  } } })
  assert.equal(w.requests.some(row => row.options.method === 'PATCH'), false)
  assert.equal(w.opened[0], 'https://haearn.test/')
})

test('dismissal refreshes status without marking a review read', async () => {
  const w = worker()
  await w.emit('notificationclose')
  assert.equal(w.requests.some(row => row.options.method === 'PATCH'), false)
  assert.deepEqual(w.badges, [['set', 2]])
})

test('activation and background sync reconcile badges while preserving workout sync messages', async () => {
  const w = worker()
  w.state.count = 0
  await w.emit('activate')
  await w.emit('sync', { tag: 'sync-workouts' })
  assert.deepEqual(w.badges, [['clear'], ['clear']])
  assert.equal(w.messages[0].type, 'SYNC_WORKOUTS')
})

test('private images bypass the response cache and activation removes older private responses', async () => {
  const photoPaths = [
    '/gyms/1/machines/2/photos/3?size=thumbnail',
    '/progress_photos/3/image.jpg',
    '/api/v1/library/equipment/2/photos/3/image',
    '/api/v1/progress-photos/3/image',
    '/rails/active_storage/representations/fixture/equipment.jpg'
  ]
  const workoutPath = '/workouts/4'
  const w = worker({ cachedPaths: [...photoPaths, workoutPath] })
  for (const path of photoPaths) {
    const url = new URL(path, w.self.location.origin).href
    await w.emit('fetch', { request: { url, method: 'GET', headers: { get: () => 'image/jpeg' } } })
    assert.equal(w.requests.at(-1).url, url)
    assert.equal(w.requests.at(-1).options.cache, 'no-store')
  }
  await w.emit('activate')
  assert.equal(w.stores.size, 0)
})

const scopeA = 'a'.repeat(64)
const scopeB = 'b'.repeat(64)

function workoutPage(scope = scopeA, expires = Math.floor(Date.now() / 1000) + 3600) {
  return new Response('My workout details', { headers: {
    'Content-Type': 'text/html',
    'X-Haearn-Offline-Workout': `${scope}:${expires}`,
    'Set-Cookie': 'session_id=fixture'
  } })
}

test('only the exact active workout reopens and only in the browser session that loaded it', async () => {
  const w = worker()
  w.state.scope = scopeA
  w.state.page = () => workoutPage()
  await w.navigate('/workouts/4')
  w.state.offline = true

  const cached = await w.navigate('/workouts/4')
  assert.equal(await cached.text(), 'My workout details')
  assert.equal(cached.headers.get('Set-Cookie'), null)
  const landing = await w.navigate('/')
  assert.equal(landing.status, 503)
  assert.match(await landing.text(), /href="\/workouts\/4">Resume cached workout/)
  assert.equal((await w.navigate('/workouts/4?analysis_id=1')).status, 503)

  delete w.state.scope
  assert.doesNotMatch(await (await w.navigate('/workouts/4')).text(), /My workout details|Resume cached workout/)
  w.state.scope = scopeB
  assert.doesNotMatch(await (await w.navigate('/')).text(), /\/workouts\/4|Resume cached workout/)
})

test('only the latest active workout is retained, and a fresh response without a lease removes it', async () => {
  const w = worker()
  w.state.scope = scopeA
  w.state.page = () => workoutPage()
  await w.navigate('/workouts/4')
  await w.navigate('/workouts/5')
  w.state.offline = true
  assert.equal((await w.navigate('/workouts/4')).status, 503)
  assert.equal(await (await w.navigate('/workouts/5')).text(), 'My workout details')
  w.state.offline = false
  w.state.page = () => new Response('Completed workout')
  await w.navigate('/workouts/5')
  w.state.offline = true
  assert.doesNotMatch(await (await w.navigate('/')).text(), /Resume cached workout/)
})

test('dashboard, history and partial responses are never saved; a stale or unavailable lease cannot reopen a workout', async () => {
  const w = worker()
  w.state.scope = scopeA
  w.state.page = () => workoutPage()
  await w.navigate('/')
  await w.navigate('/workouts')
  await w.navigate('/workouts/4', { headers: new Headers({ 'Turbo-Frame': 'sets' }) })
  assert.equal(w.stores.size, 1) // The mock contains the legacy cache until activation.
  w.state.page = () => workoutPage(scopeA, Math.floor(Date.now() / 1000) - 1)
  await w.navigate('/workouts/4')
  w.state.offline = true
  assert.doesNotMatch(await (await w.navigate('/')).text(), /Resume cached workout/)

  w.state.offline = false
  w.state.page = () => workoutPage()
  await w.navigate('/workouts/4')
  delete w.self.cookieStore
  w.state.offline = true
  assert.equal((await w.navigate('/workouts/4')).status, 503)
})

test('sign-out invalidates the workout before dispatch and a late response from the old session cannot be stored', async () => {
  const w = worker()
  w.state.scope = scopeA
  w.state.page = () => workoutPage()
  await w.navigate('/workouts/4')
  let finishLoad
  let markStarted
  const started = new Promise(resolve => { markStarted = resolve })
  w.state.page = (request) => {
    if (request.method === 'DELETE') {
      assert.equal([...w.stores.keys()].some(name => name.endsWith('-workout')), false)
      w.state.scope = scopeB
      return new Response('Signed out')
    }
    markStarted()
    return new Promise(resolve => { finishLoad = resolve })
  }
  const oldLoad = w.navigate('/workouts/4')
  await started
  await w.navigate('/session', { method: 'DELETE' })
  finishLoad(workoutPage())
  await oldLoad
  assert.equal([...w.stores.keys()].some(name => name.endsWith('-workout')), false)
  w.state.offline = true
  assert.equal((await w.navigate('/workouts/4')).status, 503)
})

test('badge support is optional and malformed push payloads still produce visible notifications', async () => {
  const w = worker({ badgeSupported: false })
  await w.emit('push', { data: { json: () => { throw new Error('Invalid JSON') } } })
  assert.equal(w.shown.length, 1)
  assert.deepEqual(w.badges, [])
})

test('notification status/feed fetches bypass all service-worker caches', async () => {
  const w = worker()
  for (const path of ['/notifications/status', '/notifications/feed']) {
    await w.emit('fetch', { request: { url: `https://haearn.test${path}`, method: 'GET' } })
  }
  assert.equal(w.requests.length, 2)
})
