# frozen_string_literal: true

# The costed, dated activities a variation can be broken into. A variation without
# any stays a single signed amount spread evenly over its window.
class CreateVariationActivities < ActiveRecord::Migration[8.1]
  def change
    create_table :variation_activities do |t|
      t.references :project_variation, null: false, foreign_key: true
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
