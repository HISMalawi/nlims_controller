# frozen_string_literal: true

# The dispatched samples listing (GET /api/v2/dispatch_sample) filters and sorts on the dispatch date
class AddDateDispatchedIndexToSpecimenDispatches < ActiveRecord::Migration[7.1]
  def change
    add_index :specimen_dispatches, :date_dispatched
  end
end
