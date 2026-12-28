class CleanupCashFlowSchema < ActiveRecord::Migration[8.1]
  def up
    remove_column :cash_flows, :compat, :boolean
    remove_index :cash_flows, name: "index_cash_flows_on_project_id_and_name"
    add_index :cash_flows, [ :project_id, :owner_id, :name ], unique: true
  end

  def down
    remove_index :cash_flows, column: [ :project_id, :owner_id, :name ]
    add_index :cash_flows, [ :project_id, :name ], unique: true
    add_column :cash_flows, :compat, :boolean, default: false, null: false
  end
end
