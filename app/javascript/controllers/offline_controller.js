import { Controller } from "@hotwired/stimulus"
import { confirmsWorkoutReplay, replayWorkoutId, workoutOwnerId } from "workout_replay"

// Offline detection and sync controller
// Monitors network status and manages offline workout queue
//
// Usage:
//   <div data-controller="offline" data-offline-show-class="d-block">
//     <div data-offline-target="indicator" class="d-none">
//       You're offline
//     </div>
//   </div>
//
export default class extends Controller {
  static targets = ["indicator", "confidence", "dot", "status", "queueCount", "lastSynced", "syncButton"]
  static classes = ["show"]
  static values = {
    syncUrl: { type: String, default: "/api/sync" }
  }

  connect() {
    this.pendingCount = 0
    this.isSyncing = false
    this.syncError = null
    this.ownerId = workoutOwnerId(document)
    this.lastSyncedAt = this.readLastSyncedAt()

    this.onlineHandler = this.handleOnline.bind(this)
    this.offlineHandler = this.handleOffline.bind(this)
    this.serviceWorkerMessageHandler = this.handleServiceWorkerMessage.bind(this)
    this.queuedHandler = this.handleQueued.bind(this)
    this.visibilityHandler = this.handleVisibilityChange.bind(this)

    this.updateStatus()
    this.refreshQueueCount()

    window.addEventListener("online", this.onlineHandler)
    window.addEventListener("offline", this.offlineHandler)
    window.addEventListener("pageshow", this.onlineHandler)
    document.addEventListener("visibilitychange", this.visibilityHandler)

    // Listen for sync messages from service worker
    navigator.serviceWorker?.addEventListener("message", this.serviceWorkerMessageHandler)

    // Listen for newly queued offline form submissions
    this.element.addEventListener("offline-form:queued", this.queuedHandler)
    this.registerServiceWorker()
    if (this.isOnline) this.syncPendingData()
  }

  disconnect() {
    window.removeEventListener("online", this.onlineHandler)
    window.removeEventListener("offline", this.offlineHandler)
    window.removeEventListener("pageshow", this.onlineHandler)
    document.removeEventListener("visibilitychange", this.visibilityHandler)
    navigator.serviceWorker?.removeEventListener("message", this.serviceWorkerMessageHandler)
    this.element.removeEventListener("offline-form:queued", this.queuedHandler)
  }

  get isOnline() {
    return navigator.onLine
  }

  updateStatus() {
    if (this.hasIndicatorTarget) {
      if (this.isOnline) {
        this.indicatorTarget.classList.remove(this.showClass || "d-block")
        this.indicatorTarget.classList.add("d-none")
      } else {
        this.indicatorTarget.classList.add(this.showClass || "d-block")
        this.indicatorTarget.classList.remove("d-none")
      }
    }

    if (this.hasSyncButtonTarget) {
      this.syncButtonTarget.disabled = !this.isOnline || this.isSyncing || this.pendingCount === 0
    }

    this.renderConfidence()

    // Dispatch event for other controllers
    this.dispatch(this.isOnline ? "online" : "offline")
  }

  handleOnline() {
    console.log("[Offline] Back online")
    this.syncError = null
    this.updateStatus()
    this.syncPendingData()
  }

  handleOffline() {
    console.log("[Offline] Gone offline")
    this.updateStatus()
  }

  handleVisibilityChange() {
    if (document.visibilityState === "visible" && this.isOnline) this.syncPendingData()
  }

  handleQueued() {
    this.syncError = null
    this.refreshQueueCount()
  }

  handleServiceWorkerMessage(event) {
    if (event.data?.type === "SYNC_WORKOUTS") {
      this.syncPendingData()
    }
  }

  // Sync any pending offline data
  async syncPendingData() {
    if (!this.ownerId || !this.isOnline || this.isSyncing) return

    try {
      this.isSyncing = true
      this.syncError = null
      this.updateStatus()

      const pendingData = await this.getPendingWorkouts({ verifyLegacy: true })
      this.pendingCount = pendingData.length

      if (pendingData.length === 0) {
        console.log("[Offline] No pending data to sync")
        this.isSyncing = false
        this.updateStatus()
        return
      }

      console.log(`[Offline] Syncing ${pendingData.length} pending items`)

      let destination = null
      for (const item of pendingData.sort((a, b) => (a.createdAt || a.timestamp || 0) - (b.createdAt || b.timestamp || 0))) {
        destination = await this.syncItem(item) || destination
      }

      this.lastSyncedAt = Date.now()
      this.persistLastSyncedAt(this.lastSyncedAt)
      this.dispatch("synced", { detail: { count: pendingData.length } })
      if (destination && this.element.isConnected && workoutOwnerId(document) === this.ownerId) {
        window.Turbo?.visit(destination, { action: "replace" })
      }
    } catch (error) {
      console.error("[Offline] Sync failed:", error)
      this.syncError = error
      this.dispatch("syncFailed", { detail: { error } })
    } finally {
      this.isSyncing = false
      await this.refreshQueueCount()
      this.updateStatus()
    }
  }

  async syncItem(item) {
    const workoutId = replayWorkoutId(item, location.origin)
    if (!workoutId || workoutOwnerId(document) !== this.ownerId || (item.ownerId != null && item.ownerId !== this.ownerId)) {
      throw new Error("Sign in again to sync")
    }

    const entries = item.entries || Object.entries(item.data || {})
    const body = new URLSearchParams(entries.filter(([name]) => name !== "authenticity_token"))
    if (new URL(item.url, location.origin).pathname.endsWith("/exercise_sets") &&
        !body.get("exercise_set[client_request_id]") && item.requestId) {
      body.set("exercise_set[client_request_id]", item.requestId)
    }
    const response = await fetch(item.url, {
      method: item.method,
      headers: {
        "Content-Type": "application/x-www-form-urlencoded;charset=UTF-8",
        "Accept": "application/json",
        "X-CSRF-Token": this.csrfToken,
        "X-Haearn-Offline-Replay": "1",
        "X-Haearn-Workout-Owner": this.ownerId
      },
      credentials: "same-origin",
      redirect: "manual",
      body
    })

    if (await confirmsWorkoutReplay(response, workoutId)) {
      await this.removePendingItem(item.id)
      return `/workouts/${workoutId}`
    } else {
      const authenticationRequired = response.type === "opaqueredirect" || [401, 403].includes(response.status)
      const error = new Error(authenticationRequired ? "Sign in again to sync" : "The server did not confirm the workout change")
      error.status = response.status
      throw error
    }
  }

  get csrfToken() {
    return document.querySelector('meta[name="csrf-token"]')?.content
  }

  // IndexedDB helpers
  async openDatabase() {
    return new Promise((resolve, reject) => {
      const request = indexedDB.open("haearn-offline", 2)

      request.onerror = () => reject(request.error)
      request.onsuccess = () => resolve(request.result)

      request.onupgradeneeded = (event) => {
        const db = event.target.result

        // Store for pending workout data
        if (!db.objectStoreNames.contains("pending")) {
          const pending = db.createObjectStore("pending", { keyPath: "id", autoIncrement: true })
          pending.createIndex("requestId", "requestId", { unique: true })
        } else {
          const pending = event.target.transaction.objectStore("pending")
          if (!pending.indexNames.contains("requestId")) pending.createIndex("requestId", "requestId", { unique: true })
        }

        // Store for cached exercises
        if (!db.objectStoreNames.contains("exercises")) {
          db.createObjectStore("exercises", { keyPath: "id" })
        }
      }
    })
  }

  async registerServiceWorker() {
    if (!("serviceWorker" in navigator)) return

    try {
      const registration = await navigator.serviceWorker.register("/service-worker", { updateViaCache: "none" })
      await registration.update()
    } catch (error) {
      console.warn("[Offline] Service worker registration failed", error)
    }
  }

  async getPendingWorkouts({ verifyLegacy = false } = {}) {
    if (!this.ownerId) return []

    const db = await this.openDatabase()
    const items = await new Promise((resolve, reject) => {
      const transaction = db.transaction(["pending"], "readonly")
      const store = transaction.objectStore("pending")
      const request = store.getAll()

      request.onerror = () => reject(request.error)
      request.onsuccess = () => resolve(request.result || [])
    })
    const owned = items.filter(item => item.ownerId === this.ownerId)
    const checked = new Map()
    for (const item of items) {
      if (item.ownerId != null) continue

      const workoutId = replayWorkoutId(item, location.origin)
      if (!workoutId) continue

      if (verifyLegacy && !checked.has(workoutId)) {
        checked.set(workoutId, await this.verifyLegacyWorkout(workoutId))
      }
      if (verifyLegacy ? checked.get(workoutId) : location.pathname === `/workouts/${workoutId}`) owned.push(item)
    }
    return owned
  }

  async verifyLegacyWorkout(workoutId) {
    const response = await fetch(`/workouts/${workoutId}`, {
      method: "HEAD",
      credentials: "same-origin",
      cache: "no-store",
      redirect: "manual",
      headers: { "X-Haearn-Offline-Replay": "1", "X-Haearn-Workout-Owner": this.ownerId }
    })
    return response.ok && response.headers.get("X-Haearn-Workout-Owner") === this.ownerId
  }

  async removePendingItem(id) {
    const db = await this.openDatabase()
    return new Promise((resolve, reject) => {
      const transaction = db.transaction(["pending"], "readwrite")
      const store = transaction.objectStore("pending")
      const request = store.delete(id)

      request.onerror = () => reject(request.error)
      request.onsuccess = () => resolve()
    })
  }

  // Manual sync trigger
  sync(event) {
    event?.preventDefault()
    this.syncPendingData()
  }

  async refreshQueueCount() {
    try {
      const pending = await this.getPendingWorkouts()
      this.pendingCount = pending.length
    } catch (error) {
      console.warn("[Offline] Unable to read pending queue", error)
      this.pendingCount = 0
    }

    this.updateStatus()
  }

  renderConfidence() {
    if (!this.hasConfidenceTarget) return

    const shouldShow = !this.isOnline || this.isSyncing || this.syncError || this.pendingCount > 0
    this.confidenceTarget.classList.toggle("d-none", !shouldShow)
    if (!shouldShow) return

    if (this.hasStatusTarget) {
      this.statusTarget.textContent = this.statusText()
    }

    if (this.hasQueueCountTarget) {
      this.queueCountTarget.textContent = String(this.pendingCount)
      this.queueCountTarget.classList.toggle("d-none", this.pendingCount === 0)
    }

    if (this.hasLastSyncedTarget) {
      this.lastSyncedTarget.textContent = this.lastSyncedText()
      this.lastSyncedTarget.classList.toggle("d-none", !this.lastSyncedAt)
    }

    if (this.hasDotTarget) {
      this.dotTarget.className = `offline-confidence-dot ${this.dotStateClass()}`
    }

    if (this.hasSyncButtonTarget) {
      this.syncButtonTarget.textContent = this.syncError ? "Retry" : "Sync now"
      this.syncButtonTarget.classList.toggle("d-none", !this.isOnline || (this.pendingCount === 0 && !this.syncError))
    }
  }

  statusText() {
    if (!this.isOnline) return "Offline"
    if (this.isSyncing) return "Syncing..."
    if (this.syncError) return "Sync failed"
    if (this.pendingCount > 0) return "Queued"
    return "Synced"
  }

  lastSyncedText() {
    if (!this.lastSyncedAt) return "Last synced: --"
    return `Last synced: ${new Date(this.lastSyncedAt).toLocaleTimeString([], { hour: "2-digit", minute: "2-digit" })}`
  }

  dotStateClass() {
    if (!this.isOnline) return "offline-confidence-dot-offline"
    if (this.syncError) return "offline-confidence-dot-error"
    if (this.isSyncing) return "offline-confidence-dot-syncing"
    return "offline-confidence-dot-online"
  }

  persistLastSyncedAt(value) {
    try {
      if (this.ownerId) window.localStorage.setItem(`haearn:last-synced-at:${this.ownerId}`, String(value))
    } catch (_error) {
      // Ignore localStorage failures in private/sandboxed contexts
    }
  }

  readLastSyncedAt() {
    try {
      const value = this.ownerId && window.localStorage.getItem(`haearn:last-synced-at:${this.ownerId}`)
      return value ? Number(value) : null
    } catch (_error) {
      return null
    }
  }
}
