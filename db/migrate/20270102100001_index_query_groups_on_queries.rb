class IndexQueryGroupsOnQueries < ActiveRecord::Migration[8.1]
  disable_ddl_transaction!

  def up
    # An interrupted concurrent build leaves an invalid index behind, which
    # would fail every later deploy.
    remove_index :queries, :query_group_id, if_exists: true,
      algorithm: :concurrently
    add_index :queries, :query_group_id, where: 'query_group_id IS NOT NULL',
      algorithm: :concurrently
    validate_foreign_key :queries, :query_groups
  end

  def down
    remove_index :queries, :query_group_id, algorithm: :concurrently
  end
end
