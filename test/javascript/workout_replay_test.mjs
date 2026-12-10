import assert from "node:assert/strict"
import { test } from "node:test"
import { confirmsWorkoutReplay, replayWorkoutId, workoutOwnerId } from "../../app/javascript/workout_replay.mjs"

const origin = "https://haearn.test"
const setPath = "/workouts/123/workout_exercises/456/exercise_sets"

test("reads the account from a signed-in page and rejects an absent owner", () => {
  assert.equal(workoutOwnerId({ querySelector: () => ({ content: "123" }) }), "123")
  assert.equal(workoutOwnerId({ querySelector: () => null }), null)
})

test("checks the target and HTTP method for replayable workout changes", () => {
  assert.equal(replayWorkoutId({ method: "POST", url: setPath }, origin), "123")
  assert.equal(replayWorkoutId({ method: "POST", url: `${origin}/workouts/34/finish` }, origin), "34")
  assert.equal(replayWorkoutId({ method: "PATCH", url: "/workouts/34/finish" }, origin), "34")
  assert.equal(replayWorkoutId({ method: "DELETE", url: setPath }, origin), null)
  assert.equal(replayWorkoutId({ method: "POST", url: `https://elsewhere.test${setPath}` }, origin), null)
  assert.equal(replayWorkoutId({ method: "POST", url: "/workouts" }, origin), null)
})

test("requires a successful JSON acknowledgment for the exact queued workout", async () => {
  const response = (body, { status = 200, redirected = false, type = "application/json" } = {}) => ({
    ok: status >= 200 && status < 300,
    redirected,
    headers: { get: () => type },
    json: async () => JSON.parse(body)
  })
  assert.equal(await confirmsWorkoutReplay(response('{"workout_id":"123"}'), "123"), true)
  assert.equal(await confirmsWorkoutReplay(response('{"workout_id":"456"}'), "123"), false)
  assert.equal(await confirmsWorkoutReplay(response('{"workout_id":"123"}', { status: 422 }), "123"), false)
  assert.equal(await confirmsWorkoutReplay(response('{"workout_id":"123"}', { redirected: true }), "123"), false)
  assert.equal(await confirmsWorkoutReplay(response("<html>Sign in</html>", { type: "text/html" }), "123"), false)
  assert.equal(await confirmsWorkoutReplay(response("{"), "123"), false)
})
