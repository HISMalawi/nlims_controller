# frozen_string_literal: true

# Writes one order/test status into the MaHIS patient CouchDB doc (see
# MahisCouchdb::StatusWriterService); retried by Sidekiq until it lands.
class MahisCouchdbStatusSyncJob
  include Sidekiq::Job
  sidekiq_options lock: :until_executed,
                  on_conflict: :reject

  # Queues the CouchDB write for orders that came in through MaHIS CouchDB.
  # test_id is nil for a specimen status, which applies to every test.
  def self.enqueue_for(tracking_number, status, status_time, test_id = nil)
    return unless MahisCouchdb::ResultWriterService.mahis_couchdb_order?(Speciman.find_by(tracking_number:))

    perform_async({ tracking_number:, status:, status_time: status_time&.iso8601, test_id: }.stringify_keys)
  end

  def perform(params)
    return false unless MahisCouchdb::Configuration.current.enabled?

    tracking_number, status, status_time, test_id = params.values_at('tracking_number', 'status', 'status_time', 'test_id')
    return true if MahisCouchdb::StatusWriterService.new.call(tracking_number:, status:, status_time:, test_id:)

    raise StandardError, "MaHIS CouchDB status sync failed for #{tracking_number}/#{status}"
  end
end
