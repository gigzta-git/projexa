# How optimistic the projected total at completion should be. The stance is the
# input; the contingency percentage and whether provisional sums count are its
# settings, kept on the row so the number is always explainable.
class AddForecastStanceToProjects < ActiveRecord::Migration[8.1]
  def change
    add_column :projects, :forecast_stance, :string, null: false, default: "balanced"
    add_column :projects, :contingency_pct, :decimal, precision: 5, scale: 2, null: false, default: 2.5
    add_column :projects, :include_provisional_sums, :boolean, null: false, default: true
  end
end
