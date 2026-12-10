module PlateLoadingHelper
  STANDARDS = JSON.parse(Rails.root.join('config/plate_loading.json').read, freeze: true).freeze

  def plate_loading_data(workout_exercise, unit, weight)
    standard = STANDARDS[unit]
    return {} unless standard && workout_exercise.exercise.has_weight? && workout_exercise.machine&.plate_loaded?

    {
      controller: 'plate-calculator',
      plate_calculator_standard_value: standard,
      plate_calculator_unit_value: unit,
      plate_calculator_weight_value: weight || 0
    }
  end
end
