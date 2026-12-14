# How a trade finds its programme activities when the names differ ("Formwork" against
# "FRP Level 4"): a keyword pattern on the trade, plus provenance on the links so a
# re-import can refresh its own links without touching hand-made ones.
class AddActivityMatchingToTrades < ActiveRecord::Migration[8.1]
  def change
    add_column :trades, :activity_pattern, :string
    add_column :trade_activities, :origin, :string, null: false, default: "imported"
    add_index :trade_activities, [ :origin ]
  end
end
