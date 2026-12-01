class CreateMobileAccountChallenges < ActiveRecord::Migration[8.1]
  def change
    create_table :mobile_account_challenges do |t|
      t.references :user, null: true, foreign_key: { on_delete: :cascade }
      t.string :public_id, null: false
      t.string :purpose, null: false
      t.string :email_address, null: false
      t.integer :attempts, null: false, default: 0
      t.datetime :expires_at, null: false
      t.datetime :consumed_at
      t.timestamps
    end
    add_index :mobile_account_challenges, :public_id, unique: true
    add_index :mobile_account_challenges, %i[purpose email_address created_at], name: 'mobile_account_challenges_delivery'
    add_index :mobile_account_challenges, :expires_at
  end
end
