# A delay can be half a working day (a wet morning, a half-day stoppage), so lost
# days are stored as a decimal rather than a whole number.
class AllowHalfDaysOnDelays < ActiveRecord::Migration[8.1]
  def change
    change_column :scenario_delays, :days_lost, :decimal, precision: 6, scale: 2, null: false, default: 0
  end
end
