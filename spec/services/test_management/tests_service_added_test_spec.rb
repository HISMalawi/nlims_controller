# frozen_string_literal: true

require 'rails_helper'

RSpec.describe TestManagement::TestsService do
  describe '.track_added_test_for_mahis_couchdb' do
    let(:order) { instance_double(Speciman, tracking_number: 'XNSY26BQ1', source_system: 'mahis_couchdb') }

    before do
      allow(Config).to receive(:local_nlims?).and_return(true)
      allow(Speciman).to receive(:find_by).with(tracking_number: 'XNSY26BQ1').and_return(order)
      allow(MahisCouchdbAddedTestSyncJob).to receive(:perform_async)
      allow(SyncWithEmrJob).to receive(:perform_async)
    end

    def trackers
      AddedTestSyncTracker.where(tracking_number: 'XNSY26BQ1', test_id: '5221800', app: 'emr')
    end

    # IBLIS added a test to an order an offline MaHIS device sent.
    it 'queues the CouchDB write for orders that came from MaHIS CouchDB' do
      described_class.track_added_test_for_mahis_couchdb(order, 5_221_800)

      expect(trackers.count).to eq(1)
      expect(MahisCouchdbAddedTestSyncJob).to have_received(:perform_async)
        .with('tracking_number' => 'XNSY26BQ1', 'test_id' => '5221800')
    end

    # MaHIS MySQL gets the test from its LIMS pull worker.
    it 'does not push the test to the EMR API' do
      described_class.track_added_test_for_mahis_couchdb(order, 5_221_800)

      expect(SyncWithEmrJob).not_to have_received(:perform_async)
    end

    it 'queues it once' do
      2.times { described_class.track_added_test_for_mahis_couchdb(order, 5_221_800) }

      expect(trackers.count).to eq(1)
    end

    it 'skips orders that did not come from MaHIS CouchDB' do
      allow(order).to receive(:source_system).and_return('mahis')

      described_class.track_added_test_for_mahis_couchdb(order, 5_221_800)

      expect(trackers).to be_empty
    end
  end
end
