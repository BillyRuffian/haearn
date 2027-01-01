class CreateAiCreditMonitors < ActiveRecord::Migration[8.1]
  def change
    create_table :ai_credit_monitors do |t|
      t.bigint :remaining_micros
      t.integer :threshold_cents, null: false, default: 500
      t.datetime :calibrated_at
      t.boolean :incomplete, default: false, null: false
      t.string :billing_error
      t.json :claims, default: {}, null: false
      t.timestamps
    end
  end
end
