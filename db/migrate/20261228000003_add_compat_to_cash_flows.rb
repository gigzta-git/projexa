class AddCompatToCashFlows < ActiveRecord::Migration[8.1]
  def change
    add_column :cash_flows, :compat, :boolean, default: false, null: false
  end
end
