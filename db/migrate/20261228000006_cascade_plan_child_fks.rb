class CascadePlanChildFks < ActiveRecord::Migration[8.1]
  RELATIONS = {
    "trades" => [ "trade_discipline_id", "trade_disciplines" ],
    "trade_costs" => [ "trade_id", "trades" ],
    "trade_activities" => [ "trade_id", "trades" ],
    "activity_links" => [ "trade_id", "trades" ],
    "variation_activities" => [ "project_variation_id", "project_variations" ],
    "project_delays" => [ "trade_discipline_id", "trade_disciplines" ]
  }.freeze

  def up
    RELATIONS.each do |table, (column, parent)|
      remove_foreign_key table, column: column
      add_foreign_key table, parent, column: column, on_delete: :cascade
    end
    remove_foreign_key :activity_links, column: :activity_id
    add_foreign_key :activity_links, :activities, on_delete: :cascade
  end

  def down
    raise ActiveRecord::IrreversibleMigration
  end
end
