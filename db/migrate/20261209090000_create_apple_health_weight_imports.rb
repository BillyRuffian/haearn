class CreateAppleHealthWeightImports < ActiveRecord::Migration[8.1]
  def change
    create_table :apple_health_weight_imports do |t|
      t.references :user, null: false, foreign_key: true
      t.references :body_metric, foreign_key: { on_delete: :nullify }, index: { unique: true }
      t.string :sample_digest, null: false, limit: 64

      t.index %i[user_id sample_digest], unique: true
    end
  end
end
