# frozen_string_literal: true

require 'rails_helper'

RSpec.describe TestStatusTrail, type: :model do
  describe '#push_status_to_emr' do
    let(:lab_time) { Time.zone.parse('2026-11-25 00:02:49') }
    let(:trail) do
      described_class.new(test_id: 5_221_725, test_status_id: 3, time_updated: lab_time,
                          updated_at: Time.zone.parse('2026-12-02 14:49:30'))
    end

    before do
      allow(trail).to receive(:tracking_number).and_return('XNSY26BQ1')
      allow(Config).to receive(:master_update_source?).and_return(false)
      allow(Config).to receive(:same_source?).and_return(false)
      allow(Speciman).to receive(:find_by).and_return(nil)
      allow(TestStatus).to receive(:find_by).with(id: 3).and_return(instance_double(TestStatus, name: 'started'))
      allow(SyncWithEmrJob).to receive(:perform_async)
    end

    # The EMR shows when the lab changed the status, not when NLIMS received it.
    it 'records the time the lab set the status for the EMR push' do
      trail.send(:push_status_to_emr)

      tracker = StatusSyncTracker.find_by(tracking_number: 'XNSY26BQ1', test_id: '5221725', status: 'started', app: 'emr')
      expect(tracker.time_updated).to eq(lab_time)
    end

    it 'also writes the status into MaHIS CouchDB for orders that came from there' do
      allow(Speciman).to receive(:find_by).and_return(instance_double(Speciman, source_system: 'mahis_couchdb'))
      allow(MahisCouchdbStatusSyncJob).to receive(:perform_async)

      trail.send(:push_status_to_emr)

      expect(MahisCouchdbStatusSyncJob).to have_received(:perform_async).with(
        'tracking_number' => 'XNSY26BQ1', 'status' => 'started', 'status_time' => lab_time.iso8601, 'test_id' => 5_221_725
      )
    end

    it 'falls back to the save time when the lab time is missing' do
      trail.time_updated = nil
      trail.send(:push_status_to_emr)

      tracker = StatusSyncTracker.find_by(tracking_number: 'XNSY26BQ1', status: 'started', app: 'emr')
      expect(tracker.time_updated).to eq(trail.updated_at)
    end
  end
end
