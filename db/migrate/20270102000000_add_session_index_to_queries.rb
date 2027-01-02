class AddSessionIndexToQueries < ActiveRecord::Migration[8.1]
  disable_ddl_transaction!

  def up
    # An interrupted concurrent build leaves an invalid index behind, which
    # would fail every later deploy.
    remove_index :queries, %i[session_id created_at], if_exists: true,
      algorithm: :concurrently
    add_index :queries, %i[session_id created_at], order: { created_at: :desc },
      algorithm: :concurrently
  end

  def down
    remove_index :queries, %i[session_id created_at], algorithm: :concurrently
  end
end
