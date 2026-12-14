# Delay rates never applied to functions (a delay adds no cost), so the discipline's
# default rate settings go with the trade's.
class DropTradeDisciplineRateDefaults < ActiveRecord::Migration[8.1]
  def change
    remove_column :trade_disciplines, :default_rate_cents, :bigint
    remove_column :trade_disciplines, :default_rate_basis, :string, default: "day", null: false
  end
end
