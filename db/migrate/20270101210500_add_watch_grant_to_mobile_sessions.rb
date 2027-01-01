class AddWatchGrantToMobileSessions < ActiveRecord::Migration[8.1]
  def change
    add_column :mobile_sessions, :watch_grant_digest, :string
    add_column :mobile_sessions, :watch_grant_expires_at, :datetime
    add_index :mobile_sessions, :watch_grant_digest, unique: true
  end
end
