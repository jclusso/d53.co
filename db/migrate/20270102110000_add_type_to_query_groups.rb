class AddTypeToQueryGroups < ActiveRecord::Migration[8.1]
  def change
    add_column :query_groups, :type, :string
  end
end
