# frozen_string_literal: true

class ScopeCashFlowDefaultsToOwnerAndRequireOwner < ActiveRecord::Migration[8.1]
  def up
    remove_index :cash_flows, name: "index_cash_flows_on_one_default_per_project"
    add_index :cash_flows, [ :project_id, :owner_id ], unique: true, where: %("default"),
              name: "index_cash_flows_on_one_default_per_project_owner"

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
    change_column_null :cash_flows, :owner_id, false
  end

  def down
    change_column_null :cash_flows, :owner_id, true
    remove_index :cash_flows, name: "index_cash_flows_on_one_default_per_project_owner"
    add_index :cash_flows, :project_id, unique: true, where: %("default"),
              name: "index_cash_flows_on_one_default_per_project"
  end
end
