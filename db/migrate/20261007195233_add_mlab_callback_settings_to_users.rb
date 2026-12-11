class AddMlabCallbackSettingsToUsers < ActiveRecord::Migration[7.1]
  def up
    add_column :users, :mlab_callback_base_url, :string unless column_exists?(:users, :mlab_callback_base_url)
    add_column :users, :mlab_callback_token, :string unless column_exists?(:users, :mlab_callback_token)
    return if column_exists?(:users, :mlab_callback_enabled)

    add_column :users, :mlab_callback_enabled, :boolean, default: false, null: false
  end

  def down
    %i[mlab_callback_enabled mlab_callback_token mlab_callback_base_url].each do |column|
      remove_column :users, column if column_exists?(:users, column)
    end
  end
end
