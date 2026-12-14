# Weather lost to rain: days that stretch the affected trades without adding money.
class CreateScenarioWeatherDelays < ActiveRecord::Migration[8.1]
  def change
    create_table :scenario_weather_delays do |t|
      t.references :scenario, null: false, foreign_key: true
      t.string  :label
      t.date    :starts_on, null: false
      t.date    :finishes_on, null: false
      # Working days lost in that window.
      t.integer :days_lost, null: false, default: 0
      # project: every dated trade that touches the window.
      # discipline: only that Trade Discipline's trades.
      t.string  :scope, null: false, default: "project"
      t.references :trade_discipline, foreign_key: true
      # stretch (default): same money over the longer duration.
      # shift: the money moves later, unchanged.
      t.string :method, null: false, default: "stretch"
      t.timestamps
    end
    add_check_constraint :scenario_weather_delays, "days_lost >= 0", name: "weather_days_lost_positive"
  end
end
