# frozen_string_literal: true

class AddOwnerAndSharesToCashFlows < ActiveRecord::Migration[8.1]
  def up
    add_reference :cash_flows, :owner, foreign_key: { to_table: :users }

    create_table :cash_flow_shares do |t|
      t.references :cash_flow, null: false, foreign_key: true
      t.references :user, null: false, foreign_key: true
      t.timestamps
    end
    add_index :cash_flow_shares, [ :cash_flow_id, :user_id ], unique: true

    # Backfill existing cash flows with the organization's admin (or its oldest
    # user as a last resort) so existing rows keep an owner.
    execute <<~SQL.squish
      UPDATE cash_flows
      SET owner_id = COALESCE(
        (SELECT u.id FROM users u
         INNER JOIN projects p ON p.organization_id = u.organization_id
         WHERE p.id = cash_flows.project_id AND u.role = 1
         ORDER BY u.id LIMIT 1),
        (SELECT u.id FROM users u
         INNER JOIN projects p ON p.organization_id = u.organization_id
         WHERE p.id = cash_flows.project_id
         ORDER BY u.id LIMIT 1)
      )
      WHERE owner_id IS NULL
    SQL
  end

  def down
    drop_table :cash_flow_shares
    remove_reference :cash_flows, :owner, foreign_key: { to_table: :users }
  end
end
