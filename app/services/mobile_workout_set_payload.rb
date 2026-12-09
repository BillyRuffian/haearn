# frozen_string_literal: true

class MobileWorkoutSetPayload
  TRACKING_NUMBERS = %i[rpe rir tempo_eccentric tempo_pause_bottom tempo_concentric tempo_pause_top
    partial_reps band_tension_kg chain_weight_kg].freeze
  TRACKING_FLAGS = %i[is_amrap belt knee_sleeves wrist_wraps straps is_failed spotter_assisted pain_flag is_bfr].freeze
  TRACKING_FIELDS = [ :set_type, :pain_note, *TRACKING_NUMBERS, *TRACKING_FLAGS ].freeze

  def self.build(set, entry:, user:)
    details = TRACKING_FIELDS.index_with do |field|
      value = set.public_send(field)
      value.is_a?(BigDecimal) ? value.to_f : value
    end
    details[:is_amrap] = set.amrap?
    details[:rpe] = nil if details[:rpe] == 0
    details[:set_type] = 'normal' unless ExerciseSet::SET_TYPES.include?(details[:set_type])
    weight = if entry.machine
      WeightConverter.kg_to_machine(set.weight_kg, entry.machine, fallback_unit: user.preferred_unit)
    else
      WeightConverter.from_kg(set.weight_kg, user.preferred_unit)
    end
    { id: set.id, weight: weight, reps: set.reps, seconds: set.duration_seconds,
      meters: set.distance_meters&.to_f, is_warmup: set.warmup?, details: details }
  end
end
