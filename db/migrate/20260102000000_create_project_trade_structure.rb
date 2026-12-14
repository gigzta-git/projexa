# The trade structure of a project, the money spread across months, and the
# what-if scenarios that move a trade's dates and recalculate the cash.
class CreateProjectTradeStructure < ActiveRecord::Migration[8.1]
  def change
    create_table :projects do |t|
      t.references :organization, null: false, foreign_key: true
      t.string :name, null: false
      t.string :currency, null: false, default: "AUD"
      t.date :data_date
      # Mon–Fri by default. 0 = Sunday … 6 = Saturday, as Date#wday reports them.
      t.integer :working_days, null: false, default: [ 1, 2, 3, 4, 5 ], array: true
      t.string :client_name
      t.timestamps
    end
    add_index :projects, [ :organization_id, :name ], unique: true

    create_table :project_holidays do |t|
      t.references :project, null: false, foreign_key: true
      t.date :occurs_on, null: false
      t.string :name
      t.timestamps
    end
    add_index :project_holidays, [ :project_id, :occurs_on ], unique: true

    # A Trade Discipline (Excavation and Shoring, Structure, Facade, Fit Out, …).
    # `section` keeps the sheet's three blocks apart: the construction disciplines,
    # preliminaries, and the commercial adjustments that carry no work at all.
    create_table :trade_disciplines do |t|
      t.references :project, null: false, foreign_key: true
      t.string :section, null: false, default: "construction"
      t.string :name, null: false
      t.string :code
      t.integer :position, null: false, default: 0
      # Prolongation defaults for the trades beneath: a trade's own rate wins,
      # then this, then total ÷ working days.
      t.bigint :default_rate_cents
      t.string :default_rate_basis, null: false, default: "day"
      t.timestamps
    end
    add_index :trade_disciplines, [ :project_id, :code ], unique: true
    add_index :trade_disciplines, [ :project_id, :position ]

    create_table :trades do |t|
      t.references :trade_discipline, null: false, foreign_key: true
      t.string :name, null: false
      t.string :code
      t.integer :position, null: false, default: 0
      t.date :starts_on
      t.date :finishes_on
      # time_driven: a day added costs money (preliminaries, plant, supervision).
      # fixed: the sum is a commitment, so a day added only moves the money.
      t.string :cost_model, null: false, default: "time_driven"
      t.bigint :rate_cents
      t.string :rate_basis, null: false, default: "day"
      # imported rows are refreshed by a re-import; client rows never are.
      t.string :origin, null: false, default: "client"
      t.string :source_ref
      t.timestamps
    end
    add_index :trades, [ :trade_discipline_id, :code ], unique: true
    add_index :trades, [ :trade_discipline_id, :position ]

    # One row per month a project spans.
    create_table :project_periods do |t|
      t.references :project, null: false, foreign_key: true
      t.date :starts_on, null: false
      t.string :label
      t.timestamps
    end
    add_index :project_periods, [ :project_id, :starts_on ], unique: true

    # A trade's money, line by line: either a monthly spread or one amount for the
    # whole scope on a date. Nothing is stored twice — a trade's total is the sum.
    create_table :trade_costs do |t|
      t.references :trade, null: false, foreign_key: true
      t.string :basis, null: false, default: "monthly"
      t.references :project_period, foreign_key: true
      t.date :occurs_on
      t.bigint :amount_cents, null: false, default: 0
      t.string :note
      t.string :origin, null: false, default: "client"
      t.timestamps
    end
    add_index :trade_costs, [ :trade_id, :project_period_id ], unique: true,
              where: "basis = 'monthly'", name: "index_trade_costs_monthly_unique"
    add_check_constraint :trade_costs,
      "(basis = 'monthly' AND project_period_id IS NOT NULL AND occurs_on IS NULL) OR " \
      "(basis = 'project_total' AND project_period_id IS NULL AND occurs_on IS NOT NULL)",
      name: "trade_costs_basis_shape"

    # What-if: a named set of date changes against the imported baseline.
    create_table :scenarios do |t|
      t.references :project, null: false, foreign_key: true
      t.string :name, null: false
      t.references :created_by, foreign_key: { to_table: :users }
      t.timestamps
    end
    add_index :scenarios, [ :project_id, :name ], unique: true

    create_table :scenario_changes do |t|
      t.references :scenario, null: false, foreign_key: true
      t.references :trade, null: false, foreign_key: true
      # Working days: positive delays, negative accelerates.
      t.integer :delta_days, null: false, default: 0
      # shift | prolongation | stretch | s_curve
      t.string :method, null: false, default: "shift"
      t.bigint :rate_cents
      t.string :rate_basis
      t.jsonb :params, null: false, default: {}
      t.timestamps
    end
    add_index :scenario_changes, [ :scenario_id, :trade_id ], unique: true
  end
end
