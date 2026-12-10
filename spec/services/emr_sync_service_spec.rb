# frozen_string_literal: true

require 'rails_helper'

RSpec.describe EmrSyncService do
  describe '#push_status_to_emr' do
    subject(:service) do
      described_class.allocate.tap { |s| s.instance_variable_set(:@address, 'http://emr:3000') }
    end

    let(:sent) { [] }

    before do
      allow(service).to receive(:post_to_emr) do |url, payload|
        sent << [url, payload]
        false
      end
    end

    # A test status belongs to one test, so the EMR is told which one; MaHIS
    # files it on that test instead of on the whole order.
    it 'names the test for a test status' do
      test_type = instance_double(TestType, name: 'Cross-match', nlims_code: 'NLIMS_TT_0030_MWI')
      allow(Test).to receive(:find_by).with(id: 5_221_725).and_return(instance_double(Test, test_type:))

      service.push_status_to_emr('XNSY26BQ1', 'started', '2026-11-25T00:02:49+02:00', 5_221_725)

      url, payload = sent.first
      expect(url).to eq('http://emr:3000/api/v1/lab/orders/order_status')
      expect(payload).to include(tracking_number: 'XNSY26BQ1', status: 'started',
                                 test_name: 'Cross-match', test_nlims_code: 'NLIMS_TT_0030_MWI')
    end

    # Specimen statuses (drawn, accepted, rejected...) apply to every test on the order.
    it 'sends a specimen status without a test' do
      service.push_status_to_emr('XNSY26BQ1', 'specimen_accepted', '2026-11-25T00:02:43+02:00', nil)

      _url, payload = sent.first
      expect(payload).to include(tracking_number: 'XNSY26BQ1', status: 'specimen_accepted')
      expect(payload).not_to have_key(:test_name)
      expect(payload).not_to have_key(:test_nlims_code)
    end

    it 'says who rejected the sample and why' do
      allow(StatusTrailDetails).to receive(:for).with('XNSY26BQ1', 'specimen_rejected', nil).and_return(
        status_reason: 'Sample haemolysed', person_talked_to: 'Nurse Banda',
        updated_by: { first_name: 'petros', last_name: 'kayange', id: '7' }
      )

      service.push_status_to_emr('XNSY26BQ1', 'specimen_rejected', '2026-11-25T00:02:43+02:00', nil)

      _url, payload = sent.first
      expect(payload).to include(status_reason: 'Sample haemolysed', person_talked_to: 'Nurse Banda',
                                 updated_by: { first_name: 'petros', last_name: 'kayange', id: '7' })
    end
  end

  describe '#buid_results_payload' do
    subject(:service) { described_class.allocate }

    # EMRs that only read `results` keep working; MaHIS reads units, ranges,
    # remarks and culture from the new key.
    it 'keeps the results map and adds the full tests' do
      lab_test = instance_double(Test)
      allow(OrderService).to receive(:query_results_by_tracking_number).and_return({ 'FBC' => { 'WBC' => '5' } })
      allow(Speciman).to receive(:find_by).with(tracking_number: 'XNSY26BQ1')
                                          .and_return(instance_double(Speciman, tests: [lab_test]))
      allow(TestSerializer).to receive(:serialize).with(lab_test).and_return({ remarks: 'ok' })

      payload = service.send(:buid_results_payload, 'XNSY26BQ1')

      expect(payload[:data]).to eq(tracking_number: 'XNSY26BQ1', results: { 'FBC' => { 'WBC' => '5' } },
                                   nlims_tests: [{ remarks: 'ok' }])
    end
  end
end
