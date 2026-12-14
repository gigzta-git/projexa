# Delays are recorded events, not a what-if: they belong to the project itself, and the
# scenario wrapper (plus its per-trade changes and cost methods) goes away. Existing
# delay rows are carried across to the project that owned their scenario.
class DelaysOnTheProject < ActiveRecord::Migration[8.1]
  def up
    create_table :project_delays do |t|
      t.references :project, null: false, foreign_key: true
      t.string  :kind, null: false, default: "weather"
      t.string  :label
      t.date    :starts_on, null: false
      t.date    :finishes_on, null: false
      t.decimal :days_lost, precision: 6, scale: 2, null: false, default: 0
      t.string  :scope, null: false, default: "project"
      t.references :trade_discipline, foreign_key: true
      t.string :method, null: false, default: "stretch"
      t.timestamps
    end
    add_check_constraint :project_delays, "days_lost >= 0", name: "project_delays_days_lost_positive"
    add_index :project_delays, :kind

    execute <<~SQL
      INSERT INTO project_delays
        (project_id, kind, label, starts_on, finishes_on, days_lost, scope, trade_discipline_id, method, created_at, updated_at)
      SELECT s.project_id, d.kind, d.label, d.starts_on, d.finishes_on, d.days_lost, d.scope,
             d.trade_discipline_id, d.method, d.created_at, d.updated_at
      FROM scenario_delays d
      JOIN scenarios s ON s.id = d.scenario_id
    SQL

    drop_table :scenario_changes
    drop_table :scenario_delays
    drop_table :scenarios

    # A delay never adds cost, so the per-trade cost settings and rate no longer mean
    # anything.
    remove_column :trades, :cost_model, :string, default: "time_driven", null: false
    remove_column :trades, :rate_cents, :bigint
    remove_column :trades, :rate_basis, :string, default: "day", null: false
  end

  def down
    raise ActiveRecord::IrreversibleMigration, "scenario tables and trade cost settings were removed"
  end
end
