# frozen_string_literal: true

require 'rails_helper'

RSpec.describe SpecimenStatusTrail, type: :model do
  describe '#push_status_to_emr' do
    let(:lab_time) { Time.zone.parse('2026-11-25 00:02:43') }
    let(:trail) { described_class.new(specimen_id: 1, specimen_status_id: 2, time_updated: lab_time) }
    let(:specimen) { instance_double(Speciman, source_system: nil) }

    before do
      allow(trail).to receive(:tracking_number).and_return('XNSY26BQ1')
      allow(trail).to receive(:status).and_return('specimen_accepted')
      allow(Config).to receive(:master_update_source?).and_return(false)
      allow(Config).to receive(:same_source?).and_return(false)
      allow(Speciman).to receive(:find_by).with(tracking_number: 'XNSY26BQ1').and_return(specimen)
      allow(SyncWithEmrJob).to receive(:perform_async)
    end

    # Specimen statuses (accepted/rejected in the lab) are order-level, so they
    # reach the EMR through the same order_status push as test statuses.
    it 'queues the specimen status for the EMR with the lab time' do
      trail.send(:push_status_to_emr)

      tracker = StatusSyncTracker.find_by(tracking_number: 'XNSY26BQ1', test_id: nil,
                                          status: 'specimen_accepted', app: 'emr')
      expect(tracker.time_updated).to eq(lab_time)
      expect(SyncWithEmrJob).to have_received(:perform_async).with(
        'tracking_number' => 'XNSY26BQ1', 'status' => 'specimen_accepted', 'test_id' => nil, 'action' => 'status_update'
      )
    end

    it 'does not queue the same specimen status twice' do
      2.times { trail.send(:push_status_to_emr) }

      expect(SyncWithEmrJob).to have_received(:perform_async).once
    end

    it 'skips orders that came from IBLIS itself' do
      allow(Speciman).to receive(:find_by).and_return(instance_double(Speciman, source_system: 'IBLIS'))

      trail.send(:push_status_to_emr)

      expect(SyncWithEmrJob).not_to have_received(:perform_async)
    end

    it 'also writes the status into MaHIS CouchDB for orders that came from there' do
      allow(Speciman).to receive(:find_by).and_return(instance_double(Speciman, source_system: 'mahis_couchdb'))
      allow(MahisCouchdbStatusSyncJob).to receive(:perform_async)

      trail.send(:push_status_to_emr)

      expect(MahisCouchdbStatusSyncJob).to have_received(:perform_async).with(
        'tracking_number' => 'XNSY26BQ1', 'status' => 'specimen_accepted', 'status_time' => lab_time.iso8601, 'test_id' => nil
      )
      expect(SyncWithEmrJob).to have_received(:perform_async)
    end

    it 'does not write to MaHIS CouchDB for other orders' do
      allow(MahisCouchdbStatusSyncJob).to receive(:perform_async)

      trail.send(:push_status_to_emr)

      expect(MahisCouchdbStatusSyncJob).not_to have_received(:perform_async)
    end

    it 'is registered to run after a new trail is committed on a local NLIMS' do
      callback = described_class._commit_callbacks.find { |cb| cb.filter == :push_status_to_emr }
      expect(callback).to be_present
    end
  end
end
