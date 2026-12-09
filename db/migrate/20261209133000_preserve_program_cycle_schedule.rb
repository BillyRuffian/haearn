class PreserveProgramCycleSchedule < ActiveRecord::Migration[8.1]
  def change
    add_column :program_cycles, :closed_schedule, :json
  end
end
