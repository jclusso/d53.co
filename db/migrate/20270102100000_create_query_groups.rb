class CreateQueryGroups < ActiveRecord::Migration[8.1]
  def change
    # Changing `queries` needs a lock that every lookup would queue behind. Give
    # up on the deploy rather than hold up the site when it isn't free.
    reversible do |direction|
      direction.up { execute "SET LOCAL lock_timeout = '5s'" }
    end

    create_table :query_groups, id: :uuid do |t|
      t.string :kind, null: false
      t.string :domain, null: false
      t.string :server
      t.integer :duration
      t.string :session_id
      t.timestamps

      t.index %i[session_id created_at], order: { created_at: :desc }
    end

    # The next migration indexes the column and checks existing rows, which take
    # longer and don't need to block lookups.
    add_column :queries, :query_group_id, :uuid
    add_foreign_key :queries, :query_groups, validate: false
  end
end
