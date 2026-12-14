# The result of an import: what each file brought in, and how well the programme's
# activities correlated with the workbook's trades (a trade no activity matched keeps
# its money-derived dates, and the user needs to be told).
class CreateProjectImports < ActiveRecord::Migration[8.1]
  def change
    create_table :project_imports do |t|
      t.references :project, null: false, foreign_key: true
      t.references :imported_by, foreign_key: { to_table: :users }
      t.string  :workbook_filename
      t.string  :programme_filename
      t.integer :trades, null: false, default: 0
      t.integer :activities, null: false, default: 0
      t.integer :dated_trades, null: false, default: 0
      t.integer :total_trades, null: false, default: 0
      t.integer :unlinked_activities, null: false, default: 0
      t.jsonb   :unmatched_trades, null: false, default: []
      t.bigint  :total_cents
      t.timestamps
    end
    add_index :project_imports, [ :project_id, :created_at ]
  end
end
