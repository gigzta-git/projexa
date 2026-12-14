# Delays stop being weather-only: same records, a general name, and a `kind` so other
# delay types can be added later without another migration.
class RenameWeatherDelaysToDelays < ActiveRecord::Migration[8.1]
  def change
    rename_table :scenario_weather_delays, :scenario_delays
    add_column :scenario_delays, :kind, :string, null: false, default: "weather"
    add_index :scenario_delays, :kind
  end
end
