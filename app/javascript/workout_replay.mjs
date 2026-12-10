export function workoutOwnerId(document) {
  const id = document.querySelector('meta[name="haearn-workout-owner"]')?.content
  return /^[1-9][0-9]*$/.test(id || "") ? id : null
}

export function replayWorkoutId(item, origin) {
  if (typeof item.url !== "string") return null

  try {
    const url = new URL(item.url, origin)
    if (url.origin !== origin) return null

    if (item.method === "POST") {
      const set = /^\/workouts\/([1-9][0-9]*)\/workout_exercises\/[1-9][0-9]*\/exercise_sets$/.exec(url.pathname)
      if (set) return set[1]
    }
    if (item.method === "POST" || item.method === "PATCH") {
      return /^\/workouts\/([1-9][0-9]*)\/finish$/.exec(url.pathname)?.[1] ?? null
    }
  } catch (_) { /* Ignore unrecognized legacy records. */ }
  return null
}

export async function confirmsWorkoutReplay(response, workoutId) {
  if (!response.ok || response.redirected || !response.headers.get("Content-Type")?.includes("application/json")) return false

  try {
    const confirmation = await response.json()
    return confirmation?.workout_id === workoutId
  } catch (_) {
    return false
  }
}
