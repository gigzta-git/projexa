class AddGeneratedFieldsToProgressClaims < ActiveRecord::Migration[8.1]
  def change
    add_column :progress_claims, :origin, :string, default: "imported", null: false
    add_column :progress_claims, :issued_at, :datetime
    add_index :progress_claims, :origin
  end
end
