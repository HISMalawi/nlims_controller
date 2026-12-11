# frozen_string_literal: true

# A tracking number alone does not identify a specimen: the same number can come from different facilities.
# Dispatches sent through v2 record the facility (site) they belong to. Rows from v1 have no site, so the
# column allows NULL; MySQL treats NULLs as distinct, so those rows do not clash with the unique index.
class AddSiteToSpecimenDispatches < ActiveRecord::Migration[7.1]
  UNIQUE_INDEX = 'idx_track_num_site_dispatch_type'

  def up
    unless column_exists?(:specimen_dispatches, :site_id)
      add_reference :specimen_dispatches, :site, type: :bigint, null: true, foreign_key: false, index: false,
                                                 after: :tracking_number
    end
    add_foreign_key :specimen_dispatches, :sites unless foreign_key_exists?(:specimen_dispatches, :sites)
    unless index_exists?(:specimen_dispatches, nil, name: UNIQUE_INDEX)
      add_index :specimen_dispatches, %i[tracking_number site_id dispatcher_type_id],
                unique: true, name: UNIQUE_INDEX
    end
    add_index :specimen_dispatches, :site_id unless index_exists?(:specimen_dispatches, :site_id)
  end

  def down
    remove_foreign_key :specimen_dispatches, :sites if foreign_key_exists?(:specimen_dispatches, :sites)
    remove_index :specimen_dispatches, :site_id if index_exists?(:specimen_dispatches, :site_id)
    remove_index :specimen_dispatches, name: UNIQUE_INDEX if index_exists?(:specimen_dispatches, nil, name: UNIQUE_INDEX)
    remove_column :specimen_dispatches, :site_id if column_exists?(:specimen_dispatches, :site_id)
  end
end
