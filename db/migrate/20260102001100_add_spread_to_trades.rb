class AddSpreadToTrades < ActiveRecord::Migration[8.1]
  def change
    # Which spread the trade's money was laid down with: even | s_curve | on_date.
    # Null for imported trades, whose monthly amounts come straight from the workbook.
    add_column :trades, :spread, :string
  end
end
