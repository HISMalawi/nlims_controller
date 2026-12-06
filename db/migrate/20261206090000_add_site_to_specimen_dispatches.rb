# frozen_string_literal: true

# A tracking number alone does not identify a specimen: the same number can come from different facilities.
# Dispatches sent through v2 record the facility (site) they belong to. Rows from v1 have no site, so the
# column allows NULL; MySQL treats NULLs as distinct, so those rows do not clash with the unique index.
class AddSiteToSpecimenDispatches < ActiveRecord::Migration[7.1]
  def change
    add_reference :specimen_dispatches, :site, type: :bigint, null: true, foreign_key: true, index: false,
                                               after: :tracking_number
    add_index :specimen_dispatches, %i[tracking_number site_id dispatcher_type_id],
              unique: true, name: 'idx_track_num_site_dispatch_type'
    add_index :specimen_dispatches, :site_id
  end
end
