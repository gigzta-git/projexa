class MovePlanDataToCashFlows < ActiveRecord::Migration[8.1]
  PLAN_TABLES = %i[
    activities payment_certificates progress_claims project_delays project_holidays
    project_imports project_periods project_variations trade_disciplines
  ].freeze

  def up
    # Cash flows now own complete independent plans. Existing shared-plan data is
    # intentionally not migrated (pre-launch), so clear the old plan tables first.
    execute <<~SQL
      TRUNCATE TABLE
        activity_links, trade_activities, trade_costs, variation_activities,
        payment_certificate_lines, progress_claim_lines, trades, activities,
        payment_certificates, progress_claims, project_delays, project_holidays,
        project_imports, project_periods, project_variations, trade_disciplines,
        cash_flow_shares, cash_flows
      RESTART IDENTITY CASCADE
    SQL

    add_column :cash_flows, :data_date, :date
    add_column :cash_flows, :working_days, :integer, array: true, default: [ 1, 2, 3, 4, 5 ], null: false
    add_column :cash_flows, :programme_imported_at, :datetime
    add_column :cash_flows, :summary, :jsonb, default: {}, null: false
    add_column :cash_flows, :summary_computed_at, :datetime

    PLAN_TABLES.each do |table|
      remove_foreign_key table, column: :project_id if foreign_key_exists?(table, column: :project_id)
      remove_index table, :project_id if index_exists?(table, :project_id)
      remove_column table, :project_id, :bigint
      add_reference table, :cash_flow, null: false, foreign_key: { on_delete: :cascade }, index: true
    end
  end

  def down
    raise ActiveRecord::IrreversibleMigration
  end
end
