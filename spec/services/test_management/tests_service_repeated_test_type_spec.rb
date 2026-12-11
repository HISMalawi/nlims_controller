# frozen_string_literal: true

require 'rails_helper'

# An order can carry the same test type more than once: blood bank orders one
# Cross-match per pack. Each update names its test by uuid and must land on that
# test, not on the first test of the same type.
RSpec.describe TestManagement::TestsService do
  def make(klass, **attrs)
    klass.new(**attrs).tap { |record| record.save!(validate: false) }
  end

  before do
    %i[push_status_to_emr push_status_to_master_nlims push_status_to_local_nlims].each do |callback|
      allow_any_instance_of(TestStatusTrail).to receive(callback)
    end
    allow(described_class).to receive(:result_sync_tracker)
  end

  let!(:completed) { make(TestStatus, name: 'completed') }
  let!(:verified) { make(TestStatus, name: 'verified') }
  let(:cross_match) { make(TestType, name: 'Cross-match', nlims_code: 'NLIMS_TT_0030_MWI') }
  let(:pack_no) do
    make(Measure, name: 'Pack No.', nlims_code: 'NLIMS_TI_0126_MWI',
                  measure_type_id: make(MeasureType, name: 'Free Text').id)
  end
  let(:specimen) do
    make(Speciman, specimen_type_id: make(SpecimenType, name: 'Blood').id,
                   specimen_status_id: make(SpecimenStatus, name: 'specimen_accepted').id,
                   ward_id: make(Ward, name: 'OPD').id, tracking_number: 'XKCH26X0001', priority: 'Routine',
                   target_lab: 'Lab', sending_facility: 'Facility', requested_by: 'Dr')
  end
  let(:patient) { make(Patient, patient_number: 'P1', name: 'Test Patient') }
  let!(:first_pack) { cross_match_test('01a12a22-73a4-7c42-8468-0e5498892351') }
  let!(:second_pack) { cross_match_test('01a13413-6762-79d6-a658-48a8bf5ebccc') }

  before { make(TesttypeMeasure, test_type_id: cross_match.id, measure_id: pack_no.id) }

  def cross_match_test(uuid)
    make(Test, uuid:, specimen_id: specimen.id, test_type_id: cross_match.id, test_status_id: completed.id,
               patient_id: patient.id)
  end

  def verified_update(test_uuid, pack)
    ActiveSupport::HashWithIndifferentAccess.new(
      tracking_number: specimen.tracking_number, test_uuid:, test_status: 'verified',
      time_updated: '2026-10-13T09:39:34+02:00',
      test_type: { name: 'Cross-match', nlims_code: cross_match.nlims_code },
      status_trail: [{ status: 'verified', trail_uuid: SecureRandom.uuid, test_uuid:,
                       timestamp: '2026-10-13T09:39:34+02:00',
                       updated_by: { first_name: 'Anert', last_name: 'Gonani', id: '128', phone_number: '' } }],
      test_results: [{ measure: { name: pack_no.name, nlims_code: pack_no.nlims_code },
                       result: { value: pack, unit: '', result_date: '2026-10-13T09:05:21+02:00' } }]
    )
  end

  describe '.update_tests' do
    it 'updates the test the uuid names, leaving the other test of the same type alone' do
      expect(described_class.update_tests(specimen, verified_update(second_pack.uuid, '1289997')))
        .to eq([true, 'test updated successfuly'])

      expect(TestStatusTrail.where(test_id: second_pack.id).pluck(:test_uuid)).to eq([second_pack.uuid])
      expect(TestResult.where(test_id: second_pack.id).pluck(:result)).to eq(['1289997'])
      expect(TestStatusTrail.where(test_id: first_pack.id)).to be_empty
      expect(TestResult.where(test_id: first_pack.id)).to be_empty
    end

    # An amended result is kept in the trail. This used to fail: it called Test#test_uuid and wrote uuid
    # columns test_result_trails doesn't have.
    it 'records an amended result in the result trail' do
      TestResult.create!(test_id: first_pack.id, measure_id: pack_no.id, result: '03/11/2026')

      expect(described_class.update_tests(specimen, verified_update(first_pack.uuid, '1289998')))
        .to eq([true, 'test updated successfuly'])

      trail = TestResultTrail.find_by(test_id: first_pack.id)
      expect([trail.old_result, trail.new_result]).to eq(['03/11/2026', '1289998'])
      expect(TestResult.find_by(test_id: first_pack.id).result).to eq('1289998')
    end
  end

  describe 'Test.find_for_update' do
    def find(test_uuid)
      Test.find_for_update(specimen_id: specimen.id, nlims_code: cross_match.nlims_code, test_uuid:)
    end

    it 'falls back to the first test of the type when the update has no uuid' do
      expect(find(nil)).to eq(first_pack)
    end

    it 'refuses to guess between same-type tests when the uuid matches none of them' do
      expect(find(SecureRandom.uuid)).to be_nil
    end

    it 'uses a same-type test that has no uuid yet' do
      second_pack.update_columns(uuid: nil)

      expect(find(SecureRandom.uuid)).to eq(second_pack)
    end

    it 'uses the only test of the type even when its uuid differs' do
      second_pack.destroy

      expect(find(SecureRandom.uuid)).to eq(first_pack)
    end
  end
end
