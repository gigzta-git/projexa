# The schedule: activities imported from a programme (MSPDI XML, or the PDF printout),
# linked to the trades they produce so a trade's dates come from the schedule rather
# than from the months its money happens to fall in.
class CreateProgrammeActivities < ActiveRecord::Migration[8.1]
  def change
    add_column :projects, :programme_imported_at, :datetime

    create_table :activities do |t|
      t.references :project, null: false, foreign_key: true
      # The programme's own task id, so a re-import updates rather than duplicates.
      t.string  :source_uid
      t.string  :name, null: false
      # Outline depth: 1 is a summary, deeper rows are work.
      t.integer :outline_level, null: false, default: 1
      t.date    :starts_on
      t.date    :finishes_on
      t.integer :duration_days
      t.integer :percent_complete, null: false, default: 0
      t.boolean :milestone, null: false, default: false
      t.boolean :summary, null: false, default: false
      t.integer :position, null: false, default: 0
      t.timestamps
    end
    add_index :activities, [ :project_id, :source_uid ], unique: true
    add_index :activities, [ :project_id, :position ]

    create_table :trade_activities do |t|
      t.references :trade, null: false, foreign_key: true
      t.references :activity, null: false, foreign_key: true
      t.timestamps
    end
    add_index :trade_activities, [ :trade_id, :activity_id ], unique: true
  end
end
