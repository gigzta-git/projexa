class CascadeTradeCostsPeriodFk < ActiveRecord::Migration[8.1]
  def up
    remove_foreign_key :trade_costs, :project_periods
    add_foreign_key :trade_costs, :project_periods, on_delete: :cascade
  end

  def down
    remove_foreign_key :trade_costs, :project_periods
    add_foreign_key :trade_costs, :project_periods
  end
end
