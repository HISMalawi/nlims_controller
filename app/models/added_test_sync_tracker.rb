# frozen_string_literal: true

# AddedTestSyncTracker for tracking tests added to orders that need syncing
class AddedTestSyncTracker < ApplicationRecord
  self.table_name = 'added_test_sync_trackers'
  after_commit :push_added_test_to_nlims, on: %i[create]
  after_commit :write_added_test_to_mahis_couchdb, on: %i[create]

  private

  def push_added_test_to_nlims
    return unless app == 'nlims'

    Rails.logger.debug "Executing push_added_test_to_nlims with tracking_number: #{tracking_number}, test_id: #{test_id}"
    return unless Config.local_nlims?

    SyncWithNlimsJob.perform_async({
      identifier: test_id,
      type: 'test',
      action: 'add_test'
    }.stringify_keys)
  end

  # MaHIS MySQL gets the test from its LIMS pull worker; only the CouchDB write
  # is pushed from here.
  def write_added_test_to_mahis_couchdb
    return unless app == 'emr'

    MahisCouchdbAddedTestSyncJob.enqueue_for(tracking_number, test_id)
  end
end
