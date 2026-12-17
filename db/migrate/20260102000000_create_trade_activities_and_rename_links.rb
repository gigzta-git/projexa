# frozen_string_literal: true

# The user's costed, dated activities under a trade (trade_activities) arrive, and the
# old join that linked a trade to programme activities becomes activity_links — so
# "trade activity" names the thing the trade page calls an activity.
class CreateTradeActivitiesAndRenameLinks < ActiveRecord::Migration[8.1]
  def change
    rename_table :trade_activities, :activity_links

    # The trade-level "one amount on a date" lands here, so its date is no longer
    # only recoverable from the trade_costs rows a relay replaces.
    add_column :trades, :occurs_on, :date
    reversible do |dir|
      dir.up do
        execute <<~SQL.squish
          UPDATE trades
          SET occurs_on = (
            SELECT MAX(trade_costs.occurs_on) FROM trade_costs
            WHERE trade_costs.trade_id = trades.id AND trade_costs.basis = 'project_total'
          )
          WHERE spread = 'on_date'
        SQL
      end
    end

    create_table :trade_activities do |t|
      t.references :trade, null: false, foreign_key: true
      t.string :name, null: false
      t.bigint :amount_cents, null: false, default: 0
      t.date :starts_on, null: false
      t.date :finishes_on, null: false
      t.string :spread, null: false, default: "even"
      t.date :occurs_on
      t.timestamps
    end
  end
end
