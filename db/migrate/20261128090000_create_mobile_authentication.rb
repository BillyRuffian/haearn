class CreateMobileAuthentication < ActiveRecord::Migration[8.1]
  def change
    create_table :mobile_sign_in_challenges do |t|
      t.references :user, null: false, foreign_key: true
      t.string :public_id, null: false, index: { unique: true }
      t.integer :attempts, null: false, default: 0
      t.datetime :expires_at, null: false, index: true
      t.datetime :consumed_at
      t.timestamps
    end

    create_table :mobile_sessions do |t|
      t.references :user, null: false, foreign_key: true
      t.datetime :expires_at, null: false, index: true
      t.datetime :revoked_at
      t.timestamps
    end

    create_table :mobile_credentials do |t|
      t.references :mobile_session, null: false, foreign_key: true
      t.string :access_digest, null: false, index: { unique: true }
      t.string :refresh_digest, null: false, index: { unique: true }
      t.datetime :access_expires_at, null: false
      t.datetime :rotated_at
      t.timestamps
    end
  end
end
