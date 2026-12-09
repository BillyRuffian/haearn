# frozen_string_literal: true

class MobileExerciseHistory
  PAGE_SIZE = 25
  TREND_LIMIT = 90
  CURSOR_ORDER = '(workouts.started_at, workouts.id, -COALESCE(workout_blocks.position, 0), ' \
    '-COALESCE(workout_exercises.position, 0), -workout_exercises.id)'

  def initialize(exercise:, user:, equipment:, before_id:)
    @exercise = exercise
    @user = user
    @equipment = equipment
    @before_id = before_id
    @history = ExerciseHistory.new(user: user, exercise: exercise)
  end

  def payload
    scope = scoped_entries
    if @before_id
      entries = page_after(scope).limit(PAGE_SIZE + 1).to_a
      summary = nil
    else
      entries = scope.to_a
      summary = summarize(entries)
    end
    page = entries.first(PAGE_SIZE)
    {
      equipment: @equipment,
      unit: @user.preferred_unit,
      summary: summary,
      sessions: page.map { |entry| session(entry) },
      next_before_id: entries.size > PAGE_SIZE ? page.last.id : nil
    }
  end

  private

  def scoped_entries
    scope = @history.entries.preload(:machine, :exercise_sets, workout_block: { workout: :gym })
    case @equipment
    when 'all' then scope
    when 'none' then scope.where(machine_id: nil)
    else
      machine = Machine.where(gym_id: @user.gym_ids).find(@equipment)
      scope.where(machine_id: machine.id)
    end
  end

  def page_after(scope)
    anchor = scope.find(@before_id)
    workout = anchor.workout
    scope.where("#{CURSOR_ORDER} < (?, ?, ?, ?, ?)", workout.started_at, workout.id,
      -anchor.workout_block.position.to_i, -anchor.position.to_i, -anchor.id)
  end

  def equipment_options
    machine_ids = @history.entries.reorder(nil).distinct.pluck(:machine_id)
    machine_ids << @equipment.to_i if @equipment.match?(/\A\d+\z/)
    machines = Machine.where(id: machine_ids.compact, gym_id: @user.gym_ids).preload(:gym).ordered
    options = [ { id: 'all', name: 'All equipment' } ]
    options.concat(machines.map { |machine| { id: machine.id.to_s, name: "#{machine.name} · #{machine.gym.name}" } })
    options << { id: 'none', name: 'No equipment' } if machine_ids.include?(nil) || @equipment == 'none'
    options
  end

  def summarize(entries)
    work_sets = entries.flat_map { |entry| ExerciseHistory.working_sets(entry) }
    visits = entries.map { |entry| entry.workout_block.workout_id }.uniq.size
    records = @exercise.has_weight? && visits >= 2 ? PrCalculator.calculate_all(entries, exercise: @exercise) : {}
    {
      session_count: entries.size,
      working_sets: work_sets.size,
      total_volume: @user.display_weight(ExerciseHistory.volume(work_sets)),
      equipment_options: equipment_options,
      records: record_cards(records),
      trend: @exercise.has_weight? ? recent_trend(entries) : []
    }
  end

  def record_cards(records)
    cards = [
      record('heaviest_set', records[:best_set_weight], :weight_kg),
      record('single_set_volume', records[:best_set_volume], :volume),
      record('session_volume', records[:best_session_volume], :volume),
      record('estimated_one_rep_max', records[:best_e1rm], :e1rm_kg)
    ].compact
    if (heaviest = records[:best_set_weight])
      bodyweight = @user.body_metrics.current_weight_kg
      if bodyweight&.positive?
        cards << { id: 'bodyweight_relative', value: (heaviest.fetch(:weight_kg) / bodyweight).round(2).to_f,
                   weight: @user.display_weight(heaviest.fetch(:weight_kg)), bodyweight: @user.display_weight(bodyweight) }
      end
    end
    cards
  end

  def record(id, record, value_key)
    return unless record

    { id: id, value: @user.display_weight(record.fetch(value_key)),
      weight: @user.display_weight(record[:weight_kg]), reps: record[:reps], date: record.fetch(:date).iso8601 }
  end

  def recent_trend(entries)
    entries.lazy.filter_map do |entry|
      sets = ExerciseHistory.working_sets(entry)
      next if sets.empty?

      trend = ExerciseHistory.trend(sets)
      { id: entry.id, started_at: entry.workout_block.workout.started_at.iso8601,
        weight: @user.display_weight(trend.fetch(:weight_kg)).round(1),
        volume: @user.display_weight(trend.fetch(:volume_kg)).round,
        estimated_one_rep_max: @user.display_weight(trend.fetch(:e1rm_kg))&.round(1) }
    end.first(TREND_LIMIT).reverse
  end

  def session(entry)
    workout = entry.workout_block.workout
    sets = ExerciseHistory.working_sets(entry)
    {
      id: entry.id, workout_id: workout.id, started_at: workout.started_at.iso8601, finished: workout.finished_at.present?,
      gym: workout.gym&.name, machine: entry.machine&.name, unit: entry.machine&.display_unit.presence || @user.preferred_unit,
      volume: @user.display_weight(ExerciseHistory.volume(sets)), notes: entry.session_notes,
      sets: sets.sort_by { |set| [ set.completed_at || set.created_at, set.position.to_i, set.id ] }.map { |set|
        MobileWorkoutSetPayload.build(set, entry: entry, user: @user)
      }
    }
  end
end
