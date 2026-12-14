class AddLastProjectToUsers < ActiveRecord::Migration[8.1]
  def change
    # The project this person was last working in — where sign-in and "/" take them
    # back to. Nullified when the project is removed, so the landing falls back to
    # the dashboard on its own.
    add_reference :users, :last_project, foreign_key: { to_table: :projects, on_delete: :nullify }
  end
end
