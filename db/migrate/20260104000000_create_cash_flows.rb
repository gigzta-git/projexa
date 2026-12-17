# frozen_string_literal: true

# A project can carry several named cash flows: views over the same shared plan,
# each with its own forecast stance (allowance and whether provisional sums count).
# A project's existing stance becomes its first, default, cash flow.
class CreateCashFlows < ActiveRecord::Migration[8.1]
  def up
    create_table :cash_flows do |t|
      t.references :project, null: false, foreign_key: true
      t.string :name, null: false
      t.string :forecast_stance, null: false, default: "balanced"
      t.decimal :contingency_pct, precision: 5, scale: 2, null: false, default: "2.5"
      t.boolean :include_provisional_sums, null: false, default: true
      t.boolean :default, null: false, default: false
      t.timestamps
    end
    add_index :cash_flows, [ :project_id, :name ], unique: true
    add_index :cash_flows, :project_id, unique: true, where: %("default"),
              name: "index_cash_flows_on_one_default_per_project"

    execute <<~SQL.squish
      INSERT INTO cash_flows (project_id, name, forecast_stance, contingency_pct,
                              include_provisional_sums, "default", created_at, updated_at)
      SELECT id, initcap(forecast_stance), forecast_stance, contingency_pct,
             include_provisional_sums, TRUE, NOW(), NOW()
      FROM projects
    SQL

    remove_column :projects, :forecast_stance
    remove_column :projects, :contingency_pct
    remove_column :projects, :include_provisional_sums
  end

  def down
    add_column :projects, :forecast_stance, :string, default: "balanced", null: false
    add_column :projects, :contingency_pct, :decimal, precision: 5, scale: 2, default: "2.5", null: false
    add_column :projects, :include_provisional_sums, :boolean, default: true, null: false

    execute <<~SQL.squish
      UPDATE projects SET
        forecast_stance = cash_flows.forecast_stance,
        contingency_pct = cash_flows.contingency_pct,
        include_provisional_sums = cash_flows.include_provisional_sums
      FROM cash_flows
      WHERE cash_flows.project_id = projects.id AND cash_flows."default" = TRUE
    SQL

    drop_table :cash_flows
  end
end
