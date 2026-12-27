class AllowUndatedTradeActivities < ActiveRecord::Migration[8.1]
  def change
    change_column_null :trade_activities, :starts_on, true
    change_column_null :trade_activities, :finishes_on, true
  end
end
