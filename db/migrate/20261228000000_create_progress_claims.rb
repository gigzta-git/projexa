class CreateProgressClaims < ActiveRecord::Migration[8.1]
  def change
    create_table :progress_claims do |t|
      t.references :project, null: false, foreign_key: true
      t.bigint :imported_by_id
      t.bigint :certified_by_certificate_id
      t.integer :number, null: false
      t.string :source_filename
      t.date :reference_date, null: false
      t.date :payment_due_on
      t.bigint :contract_works_cents, null: false, default: 0
      t.bigint :variations_cents, null: false, default: 0
      t.bigint :contract_total_cents, null: false, default: 0
      t.bigint :claimed_to_date_cents, null: false, default: 0
      t.bigint :previously_approved_cents, null: false, default: 0
      t.bigint :this_month_claim_cents, null: false, default: 0
      t.datetime :confirmed_at
      t.datetime :certified_at
      t.timestamps
    end
    add_index :progress_claims, [ :project_id, :number ], unique: true
    add_index :progress_claims, :imported_by_id
    add_index :progress_claims, :certified_by_certificate_id

    create_table :progress_claim_lines do |t|
      t.bigint :progress_claim_id, null: false
      t.bigint :trade_id
      t.string :section
      t.string :code
      t.string :description, null: false
      t.integer :position, null: false, default: 0
      t.decimal :percent_claimed, precision: 7, scale: 2
      t.bigint :contract_sum_cents, null: false, default: 0
      t.bigint :claimed_to_date_cents, null: false, default: 0
      t.bigint :previously_approved_cents, null: false, default: 0
      t.bigint :this_month_claim_cents, null: false, default: 0
      t.string :comments
      t.timestamps
    end
    add_index :progress_claim_lines, :progress_claim_id
    add_index :progress_claim_lines, :trade_id
    add_index :progress_claim_lines, [ :progress_claim_id, :position ], name: "index_progress_claim_lines_on_claim_and_position"
  end
end
