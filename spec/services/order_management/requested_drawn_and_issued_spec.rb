# frozen_string_literal: true

require 'rails_helper'

# MaHIS orders start as requested and are drawn when their label is printed; a
# verified cross-match becomes issued when its blood is collected.
RSpec.describe 'Requested, drawn and issued test statuses' do
  def make(klass, **attrs)
    klass.new(**attrs).tap { |record| record.save!(validate: false) }
  end

  before do
    %i[push_status_to_emr push_status_to_master_nlims push_status_to_local_nlims].each do |callback|
      allow_any_instance_of(TestStatusTrail).to receive(callback)
    end
  end

  let!(:requested) { make(TestStatus, name: 'requested') }
  let!(:drawn) { make(TestStatus, name: 'drawn') }
  let(:specimen) do
    make(Speciman, specimen_type_id: make(SpecimenType, name: 'Blood').id,
                   specimen_status_id: make(SpecimenStatus, name: 'specimen_collected').id,
                   ward_id: make(Ward, name: 'OPD').id, tracking_number: 'XNSY26D01', priority: 'Routine',
                   target_lab: 'Lab', sending_facility: 'Facility', requested_by: 'Dr')
  end
  let(:test_type) { make(TestType, name: 'FBC') }
  let(:patient) { make(Patient, patient_number: 'P1', name: 'Test Patient') }

  def lab_test(status)
    make(Test, specimen_id: specimen.id, test_type_id: test_type.id, test_status_id: status.id, patient_id: patient.id)
  end

  describe OrderManagement::OrdersService, '.mark_requested_tests_drawn' do
    let(:params) do
      ActiveSupport::HashWithIndifferentAccess.new(
        time_updated: '2026-12-10 09:00:00',
        status_trail: [{ status: 'specimen_collected', timestamp: '2026-12-10 08:45:00',
                         updated_by: { id: 12, first_name: 'Grace', last_name: 'Phiri', phone_number: '' } }]
      )
    end

    it 'draws the requested tests at the collection time, by the person who collected the sample' do
      test = lab_test(requested)

      described_class.mark_requested_tests_drawn(specimen, params)

      expect(test.reload.test_status_id).to eq(drawn.id)
      trail = TestStatusTrail.find_by!(test_id: test.id, test_status_id: drawn.id)
      expect(trail.time_updated).to eq(Time.zone.parse('2026-12-10 08:45:00'))
      expect([trail.who_updated_id, trail.who_updated_name]).to eq(['12', 'Grace Phiri'])
    end

    it 'leaves tests the lab has already moved on alone' do
      pending_status = make(TestStatus, name: 'pending')
      test = lab_test(pending_status)

      described_class.mark_requested_tests_drawn(specimen, params)

      expect(test.reload.test_status_id).to eq(pending_status.id)
      expect(TestStatusTrail.where(test_id: test.id)).to be_empty
    end
  end

  describe TestManagement::TestStatusUpdaterService do
    it 'lets a requested test be drawn and a verified one be issued' do
      verified = make(TestStatus, name: 'verified')
      issued = make(TestStatus, name: 'issued')
      requested_test = lab_test(requested)
      verified_test = lab_test(verified)

      described_class.call(requested_test.id, drawn)
      described_class.call(verified_test.id, issued)

      expect(requested_test.reload.test_status_id).to eq(drawn.id)
      expect(verified_test.reload.test_status_id).to eq(issued.id)
    end

    # IBLIS may sync late, sending only the latest status
    it 'lets a test the lab has not synced for a while jump to issued, as it can to verified' do
      issued = make(TestStatus, name: 'issued')
      pending_test = lab_test(make(TestStatus, name: 'pending'))

      described_class.call(pending_test.id, issued)

      expect(pending_test.reload.test_status_id).to eq(issued.id)
    end
  end

  describe 'blood issue details' do
    let(:issued) { make(TestStatus, name: 'issued') }
    let(:test) { lab_test(issued) }
    let(:trail) do
      TestStatusTrail.create!(test_id: test.id, test_status_id: issued.id, time_updated: Time.current,
                              who_updated_id: '3', who_updated_name: 'Lab Tech', who_updated_phone_number: '')
    end

    it 'fills in who collected the blood when IBLIS sends it after the status' do
      TestManagement::TestsService.fill_blood_issue_details(
        trail, ActiveSupport::HashWithIndifferentAccess.new(collected_by: 'Nurse Banda',
                                                            collection_time: '2026-12-10 10:30:00')
      )

      expect(trail.reload.collected_by).to eq('Nurse Banda')
      expect(trail.collection_time).to eq(Time.zone.parse('2026-12-10 10:30:00'))
    end

    it 'passes them on to the EMR with the issuer' do
      trail.update!(collected_by: 'Nurse Banda', collection_time: Time.zone.parse('2026-12-10 10:30:00'))

      details = StatusTrailDetails.for(specimen.tracking_number, 'issued', test.id)

      expect(details).to include(collected_by: 'Nurse Banda', collection_time: Time.zone.parse('2026-12-10 10:30:00'))
      expect(details[:updated_by]).to include(first_name: 'Lab', last_name: 'Tech')
    end
  end

  describe EmrSyncService, '.emr_originated_status?' do
    it 'does not send the EMR back the statuses it set itself' do
      expect(%w[requested drawn specimen_not_collected specimen_collected Drawn].map { |s| described_class.emr_originated_status?(s) })
        .to all(be(true))
      expect(%w[specimen_accepted verified issued].map { |s| described_class.emr_originated_status?(s) })
        .to all(be(false))
    end
  end
end
