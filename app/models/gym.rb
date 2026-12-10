# == Schema Information
#
# Table name: gyms
#
#  id         :integer          not null, primary key
#  location   :string
#  name       :string
#  notes      :text
#  created_at :datetime         not null
#  updated_at :datetime         not null
#  user_id    :integer          not null
#
# Indexes
#
#  index_gyms_on_user_id  (user_id)
#
# Foreign Keys
#
#  user_id  (user_id => users.id)
#
# Why track gyms?
# - Same exercise on different machines feels different (important for PRs)
# - Different gyms have different equipment (cable ratios, plate increments)
# - Allows filtering workout history by location
class Gym < ApplicationRecord
  belongs_to :user
  has_many :machines, dependent: :destroy
  has_many :workouts, dependent: :nullify  # Keep workout history even if gym deleted

  validates :name, presence: true

  scope :ordered, -> { order(:name) }

  def remove_from_library!
    owner = user
    owner.with_lock(requires_new: true) do
      lock!
      equipment_ids = machines.select(:id)
      next :used_in_workout if workouts.exists? || WorkoutExercise.exists?(machine_id: equipment_ids)
      next :used_in_template if TemplateExercise.exists?(machine_id: equipment_ids)

      owner.update_columns(default_gym_id: nil, updated_at: Time.current) if owner.default_gym_id == id
      destroy!
      :deleted
    end
  rescue ActiveRecord::InvalidForeignKey, ActiveRecord::RecordNotDestroyed
    :in_use
  end

  def recently_used_machine_ids(exercise)
    machines.active
      .joins(workout_exercises: { workout_block: :workout })
      .where(workout_exercises: { exercise_id: exercise.id })
      .where(workouts: { user_id: user_id, gym_id: id, finished_at: ..Time.current })
      .group('machines.id')
      .order(Arel.sql('MAX(workouts.started_at) DESC, machines.id ASC'))
      .limit(3)
      .pluck('machines.id')
  end
end
