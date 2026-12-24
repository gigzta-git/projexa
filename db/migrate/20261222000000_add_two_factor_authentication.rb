class AddTwoFactorAuthentication < ActiveRecord::Migration[8.1]
  def change
    change_table :users, bulk: true do |t|
      t.text :two_factor_secret_ciphertext
      t.datetime :two_factor_enabled_at
      t.datetime :two_factor_last_used_at
      t.text :two_factor_recovery_codes_ciphertext
    end

    add_column :organizations, :require_two_factor, :boolean, null: false, default: false
  end
end
