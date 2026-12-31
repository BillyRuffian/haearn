# == Schema Information
#
# Table name: machines
#
#  id             :integer          not null, primary key
#  display_unit   :string
#  equipment_type :string
#  handle_setting :string
#  name           :string
#  notes          :text
#  pin_setting    :string
#  retired_at     :datetime
#  seat_setting   :string
#  weight_ratio   :decimal(, )
#  created_at     :datetime         not null
#  updated_at     :datetime         not null
#  gym_id         :integer          not null
#
# Indexes
#
#  index_machines_on_gym_id      (gym_id)
#  index_machines_on_retired_at  (retired_at)
#
# Foreign Keys
#
#  gym_id  (gym_id => gyms.id)
#
# Why track individual machines?
# - Same exercise on different machines = different resistance curves
# - Cable machines have different pulley ratios (2:1, 1:1, etc.)
# - Progress tracking needs to be machine-specific for accurate PRs
# - Photos help remember setup ("seat at position 4, neutral grip")
class Machine < ApplicationRecord
  belongs_to :gym
  has_many :workout_exercises, dependent: :nullify
  has_many_attached :photos

  # Available equipment types
  EQUIPMENT_TYPES = %w[
    barbell
    dumbbell
    machine
    cables
    bodyweight
    kettlebell
    bands
    smith_machine
    other
  ].freeze

  UNITS = %w[kg lbs].freeze
  MAX_PHOTO_PIXELS = 50_000_000

  validates :name, presence: true
  validates :equipment_type, presence: true, inclusion: { in: EQUIPMENT_TYPES }
  validates :weight_ratio, numericality: { greater_than: 0 }, allow_nil: true
  validates :display_unit, inclusion: { in: UNITS }, allow_nil: true
  validate :acceptable_photos

  scope :ordered, -> { order(:name) }

  def self.preview_photo_ids
    ActiveStorage::Attachment.where(record_type: polymorphic_name, name: 'photos', record_id: reorder(nil).reselect(:id))
                             .group(:record_id).minimum(:id)
  end
  scope :active, -> { where(retired_at: nil) }
  scope :retired, -> { where.not(retired_at: nil) }
  scope :with_setup_memory, -> { where.not(seat_setting: [ nil, '' ]).or(where.not(pin_setting: [ nil, '' ])).or(where.not(handle_setting: [ nil, '' ])) }

  def remove_from_library!
    with_lock(requires_new: true) do
      next :used_in_template if TemplateExercise.exists?(machine_id: id)
      next :in_use if workout_exercises.joins(:workout).where.not(workouts: { user_id: gym.user_id }).exists?

      destroy!
      :deleted
    end
  rescue ActiveRecord::InvalidForeignKey, ActiveRecord::RecordNotDestroyed
    :in_use
  end

  # Calculate the actual weight lifted for cable/pulley machines
  # For cable machines: actual weight = displayed weight × ratio
  # Example: 100kg stack with 2:1 pulley (ratio=0.5) = 50kg actual
  # @param displayed_weight [Numeric] weight shown on machine
  # @return [Numeric] actual weight being lifted
  def effective_weight(displayed_weight)
    return displayed_weight if weight_ratio.nil?
    displayed_weight * weight_ratio
  end

  def cables?
    equipment_type == 'cables'
  end

  def barbell?
    equipment_type == 'barbell'
  end

  def smith_machine?
    equipment_type == 'smith_machine'
  end

  # Check if this equipment uses plate loading (vs fixed weight stack)
  # Useful for calculating available weights based on plate inventory
  def plate_loaded?
    barbell? || smith_machine?
  end

  def setup_memory?
    seat_setting.present? || pin_setting.present? || handle_setting.present?
  end

  def setup_memory_summary
    parts = []
    parts << "Seat #{seat_setting}" if seat_setting.present?
    parts << "Pin #{pin_setting}" if pin_setting.present?
    parts << "Handle #{handle_setting}" if handle_setting.present?
    parts.join(' · ')
  end

  def retired?
    retired_at.present?
  end

  def active?
    !retired?
  end

  private

  def acceptable_photos
    return unless photos.attached?

    photos.each do |photo|
      unless photo.blob.content_type.in?(%w[image/jpeg image/png image/webp image/heic image/heif])
        errors.add(:photos, 'must be JPEG, PNG, WebP, or HEIC')
      end

      if photo.blob.byte_size > 10.megabytes
        errors.add(:photos, 'must be less than 10MB each')
      end
    end
  end
end
