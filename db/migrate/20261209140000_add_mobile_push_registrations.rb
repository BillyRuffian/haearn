class AddMobilePushRegistrations < ActiveRecord::Migration[8.1]
  def up
    create_table :mobile_push_registrations do |t|
      t.references :mobile_session, null: false, foreign_key: true, index: { unique: true }
      t.string :environment, null: false
      t.string :token_digest, null: false
      t.text :encrypted_token, null: false
      t.string :binding, null: false
      t.timestamps
      t.index [ :environment, :token_digest ], unique: true
      t.index :binding, unique: true
    end
    add_column :notifications, :mobile_push_processed_at, :datetime
    execute 'UPDATE notifications SET mobile_push_processed_at = created_at'
    add_index :notifications, [ :kind, :mobile_push_processed_at, :created_at ], name: 'index_notifications_on_native_push_queue'
  end

  def down
    remove_index :notifications, name: 'index_notifications_on_native_push_queue'
    remove_column :notifications, :mobile_push_processed_at
    drop_table :mobile_push_registrations
  end
end
