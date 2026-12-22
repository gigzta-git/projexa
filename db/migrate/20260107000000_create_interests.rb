class CreateInterests < ActiveRecord::Migration[8.1]
  def change
    create_table :interests do |t|
      t.string :name, null: false
      t.string :email, null: false
      t.string :organization
      t.string :role
      t.text :message
      t.string :source, null: false, default: "landing"

      t.timestamps
    end
    add_index :interests, :created_at
  end
end
