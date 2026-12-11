# frozen_string_literal: true

# The dispatched samples listing (GET /api/v2/dispatch_sample) filters and sorts on the dispatch date
class AddDateDispatchedIndexToSpecimenDispatches < ActiveRecord::Migration[7.1]
  def up
    add_index :specimen_dispatches, :date_dispatched unless index_exists?(:specimen_dispatches, :date_dispatched)
  end

  def down
    remove_index :specimen_dispatches, :date_dispatched if index_exists?(:specimen_dispatches, :date_dispatched)
  end
end
