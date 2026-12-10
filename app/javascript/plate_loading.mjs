// The browser and Node tests use this plate-loading calculation.
export function planPlateLoad(target, standard) {
  if (!Number.isFinite(target) || target <= 0) return null

  const { barWeight, increment, maximumCount, plates } = standard
  if (target < barWeight) return { status: "belowBar" }

  const loadPerSide = (target - barWeight) / 2
  if (loadPerSide > plates[0].weight * maximumCount) return { status: "oversized" }

  // Every standard plate is a multiple of the lightest plate. Find the
  // fewest plates for the closest symmetric load at or below the target.
  const steps = Math.floor(loadPerSide / increment)
  const weights = plates.map(plate => plate.weight / increment)
  const minimum = Array(steps + 1).fill(Infinity)
  const choice = Array(steps + 1)
  minimum[0] = 0
  for (let step = 1; step <= steps; step++) {
    weights.forEach((weight, index) => {
      const previous = step - weight
      if (previous >= 0 && minimum[previous] + 1 < minimum[step]) {
        minimum[step] = minimum[previous] + 1
        choice[step] = index
      }
    })
  }

  const counts = plates.map(() => 0)
  for (let remaining = steps; remaining > 0;) {
    const index = choice[remaining]
    counts[index]++
    remaining -= weights[index]
  }

  const loadedWeight = barWeight + steps * increment * 2
  return {
    status: "load",
    exact: loadedWeight === target,
    loadedWeight,
    count: minimum[steps],
    stacks: plates.flatMap((plate, index) => counts[index] ? [{ ...plate, count: counts[index] }] : [])
  }
}
