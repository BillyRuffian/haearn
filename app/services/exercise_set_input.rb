class ExerciseSetInput
  def self.normalize(attributes, workout_exercise:, unit:)
    return attributes unless attributes[:weight_value].present?

    value = attributes.delete(:weight_value).to_f
    machine = workout_exercise.machine
    attributes[:weight_kg] = if machine
      WeightConverter.machine_to_kg(value, machine, fallback_unit: unit)
    else
      WeightConverter.to_kg(value, unit)
    end
    attributes
  end
end
