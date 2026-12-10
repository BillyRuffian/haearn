import assert from "node:assert/strict"
import { readFileSync } from "node:fs"
import { test } from "node:test"
import { planPlateLoad } from "../../app/javascript/plate_loading.mjs"

const standards = JSON.parse(readFileSync(new URL("../../config/plate_loading.json", import.meta.url)))

test("standard plates make fractional kilogram totals and minimize plate counts", () => {
  for (const [unit, target, weights] of [
    ["kg", 22.5, [1.25]],
    ["kg", 42.5, [10, 1.25]],
    ["lbs", 165, [35, 25]]
  ]) {
    const plan = planPlateLoad(target, standards[unit])
    assert.equal(plan.exact, true)
    assert.equal(plan.loadedWeight, target)
    assert.equal(plan.count, weights.length)
    assert.deepEqual(plan.stacks.map(plate => plate.weight), weights)
    assert.ok(plan.stacks.every(plate => plate.count === 1))
  }
})

test("bar-only, unattainable and oversized targets are distinguished", () => {
  const { kg } = standards
  assert.equal(planPlateLoad(0, kg), null)
  assert.equal(planPlateLoad(Infinity, kg), null)
  assert.equal(planPlateLoad(19, kg).status, "belowBar")
  assert.equal(planPlateLoad(20, kg).exact, true)
  assert.deepEqual(planPlateLoad(21, kg), { status: "load", exact: false, loadedWeight: 20, count: 0, stacks: [] })
  assert.equal(planPlateLoad(43, kg).loadedWeight, 42.5)
  assert.equal(planPlateLoad(370, kg).count, 7)
  assert.equal(planPlateLoad(1e100, kg).status, "oversized")
})
