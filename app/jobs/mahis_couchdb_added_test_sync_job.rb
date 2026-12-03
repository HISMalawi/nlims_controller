# frozen_string_literal: true

# Writes a test the lab added to an order into the MaHIS patient CouchDB doc (see
# MahisCouchdb::AddedTestWriterService); retried by Sidekiq until it lands.
class MahisCouchdbAddedTestSyncJob
  include Sidekiq::Job
  sidekiq_options lock: :until_executed,
                  on_conflict: :reject

  # Queues the CouchDB write for orders that came in through MaHIS CouchDB.
  def self.enqueue_for(tracking_number, test_id)
    return unless MahisCouchdb::ResultWriterService.mahis_couchdb_order?(Speciman.find_by(tracking_number:))

    perform_async({ tracking_number:, test_id: }.stringify_keys)
  end

  def perform(params)
    return false unless MahisCouchdb::Configuration.current.enabled?

    tracking_number, test_id = params.values_at('tracking_number', 'test_id')
    if MahisCouchdb::AddedTestWriterService.new.call(tracking_number:, test_id:)
      AddedTestSyncTracker.where(tracking_number:, test_id: test_id.to_s, app: 'emr').update_all(sync_status: true)
      return true
    end

    raise StandardError, "MaHIS CouchDB added-test sync failed for #{tracking_number}/#{test_id}"
  end
end
