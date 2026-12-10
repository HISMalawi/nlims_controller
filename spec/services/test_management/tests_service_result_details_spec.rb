# frozen_string_literal: true

require 'rails_helper'

# Details IBLIS prints on its patient report: reference ranges, rejection
# reasons, remarks, and culture work (organisms and their AST).
RSpec.describe TestManagement::TestsService do
  # Catalog rows only need to exist here; their own validations need a full
  # catalog (phases, categories...) that is beside the point of these specs.
  def make(klass, **attrs)
    klass.new(**attrs).tap { |record| record.save!(validate: false) }
  end

  let(:category) { make(TestCategory, name: 'Microbiology') }
  let(:test_type) { make(TestType, name: 'Culture and Sensitivity', test_category_id: category.id) }
  let(:test_status) { make(TestStatus, name: 'verified') }
  let(:specimen) do
    make(Speciman, specimen_type_id: make(SpecimenType, name: 'Ascitic Fluid').id,
                     specimen_status_id: make(SpecimenStatus, name: 'specimen_accepted').id,
                     ward_id: make(Ward, name: 'OPD').id, tracking_number: 'XNSY26C99', priority: 'Routine',
                     target_lab: 'Lab', sending_facility: 'Facility', requested_by: 'Dr')
  end
  let(:lab_test) do
    make(Test, specimen_id: specimen.id, test_type_id: test_type.id, test_status_id: test_status.id)
  end
  let(:pneumo) { make(Organism, name: 'Streptococcus pneumoniae', nlims_code: 'NLIMS_ORG_0003_MWI') }
  let(:haemo) { make(Organism, name: 'Haemophilus influenza', nlims_code: 'NLIMS_ORG_0001_MWI') }
  let(:augmentin) { make(Drug, name: 'Amoxicillin/Clavulanate', nlims_code: 'NLIMS_DRG_0001_MWI') }

  def culture(organisms)
    ActiveSupport::HashWithIndifferentAccess.new(organisms:)
  end

  describe '.save_culture' do
    let(:payload) do
      culture([{ name: pneumo.name, nlims_code: pneumo.nlims_code,
                 drugs: [{ name: augmentin.name, nlims_code: augmentin.nlims_code, zone: '2', mic: '',
                           interpretation: 'R - Resistant' }] },
               { name: haemo.name, nlims_code: haemo.nlims_code, drugs: [] }])
    end

    it 'stores each organism with its AST, and growth-only organisms without a drug' do
      expect(described_class.save_culture(lab_test, payload)).to be(true)

      rows = DrugSusceptibility.where(test_id: lab_test.id).pluck(:organisms_id, :drug_id, :zone, :mic, :interpretation)
      expect(rows).to contain_exactly([pneumo.id, augmentin.id, '2', nil, 'R - Resistant'], [haemo.id, nil, nil, nil, nil])
    end

    it 'reports no change when the same set arrives again' do
      described_class.save_culture(lab_test, payload)

      expect(described_class.save_culture(lab_test, payload)).to be(false)
    end

    # IBLIS sends the full set, so what it no longer has goes away here too.
    it 'replaces the stored set when the lab changes it' do
      described_class.save_culture(lab_test, payload)

      changed = culture([{ name: pneumo.name, nlims_code: pneumo.nlims_code,
                           drugs: [{ name: augmentin.name, nlims_code: augmentin.nlims_code, zone: '2',
                                     interpretation: 'S - Sensitive' }] }])
      expect(described_class.save_culture(lab_test, changed)).to be(true)

      expect(DrugSusceptibility.where(test_id: lab_test.id).pluck(:organisms_id, :interpretation))
        .to eq([[pneumo.id, 'S - Sensitive']])
    end

    it 'skips organisms NLIMS does not know' do
      described_class.save_culture(lab_test, culture([{ name: 'Unknown bug', nlims_code: 'NLIMS_ORG_9999_MWI' }]))

      expect(DrugSusceptibility.where(test_id: lab_test.id)).to be_empty
    end

    it 'ignores tests without culture data' do
      expect(described_class.save_culture(lab_test, nil)).to be(false)
    end
  end

  describe '.fill_status_reason' do
    let(:trail) do
      TestStatusTrail.create!(test_id: lab_test.id, test_status_id: make(TestStatus, name: 'test-rejected').id,
                              time_updated: Time.current)
    end

    # IBLIS attaches the reason after creating the status, so the first sync can
    # arrive without it.
    it 'adds a reason that arrived after the status was first synced' do
      described_class.fill_status_reason(trail, { status_reason: 'Sample haemolysed', person_talked_to: 'Nurse Banda' }
        .with_indifferent_access)

      expect(trail.reload.slice(:status_reason, :person_talked_to))
        .to eq('status_reason' => 'Sample haemolysed', 'person_talked_to' => 'Nurse Banda')
    end

    it 'keeps a stored reason when the update has none' do
      trail.update!(status_reason: 'Sample haemolysed')

      described_class.fill_status_reason(trail, { status_reason: nil }.with_indifferent_access)

      expect(trail.reload.status_reason).to eq('Sample haemolysed')
    end
  end

  describe '.add_test_results' do
    let(:measure) do
      make(Measure, name: 'Alanine Aminotransferase', nlims_code: 'NLIMS_TI_0133_MWI',
                      measure_type_id: make(MeasureType, name: 'numeric').id)
    end
    let(:params) do
      ActiveSupport::HashWithIndifferentAccess.new(
        test_results: [{ measure: { name: measure.name, nlims_code: measure.nlims_code },
                         result: { value: '12', unit: 'U/L', result_date: '2026-12-03T12:26:10+02:00',
                                   reference_range: { lower: 0.0, upper: 37.0 } } }]
      )
    end

    before do
      make(TesttypeMeasure, test_type_id: test_type.id, measure_id: measure.id)
      allow(described_class).to receive(:result_sync_tracker)
    end

    it 'stores the unit and the reference range with the result' do
      expect(described_class.add_test_results(params, lab_test.id, specimen)).to be(true)

      result = TestResult.find_by(test_id: lab_test.id)
      expect([result.result, result.unit, result.range_lower.to_f, result.range_upper.to_f]).to eq(['12', 'U/L', 0.0, 37.0])
    end

    # Older orders synced before ranges were sent; a re-sync fills them in
    # without counting as a new result.
    it 'fills in the range on an unchanged result without re-syncing it' do
      TestResult.create!(test_id: lab_test.id, measure_id: measure.id, result: '12')

      expect(described_class.add_test_results(params, lab_test.id, specimen)).to be(false)

      expect(TestResult.find_by(test_id: lab_test.id).range_upper.to_f).to eq(37.0)
      expect(described_class).not_to have_received(:result_sync_tracker)
    end
  end

  describe 'TestSerializer' do
    it 'sends culture, remarks and reasons in the shape the lab system sent them' do
      described_class.save_culture(lab_test, culture([{ name: pneumo.name, nlims_code: pneumo.nlims_code,
                                                        drugs: [{ name: augmentin.name, nlims_code: augmentin.nlims_code,
                                                                  zone: '2', interpretation: 'I - Intermediate' }] }]))
      lab_test.update_columns(remarks: 'Repeat sample advised')
      TestStatusTrail.create!(test_id: lab_test.id, test_status_id: test_status.id, time_updated: Time.current,
                              status_reason: 'n/a')

      json = TestSerializer.serialize(lab_test.reload)

      expect(json[:remarks]).to eq('Repeat sample advised')
      expect(json[:status_trail].first[:status_reason]).to eq('n/a')
      expect(json[:culture][:organisms]).to eq([{ name: pneumo.name, nlims_code: pneumo.nlims_code,
                                                  drugs: [{ name: augmentin.name, nlims_code: augmentin.nlims_code,
                                                            zone: '2', mic: nil, interpretation: 'I - Intermediate' }] }])
    end

    it 'leaves culture out for tests without any' do
      expect(TestSerializer.serialize(lab_test)[:culture]).to be_nil
    end
  end
end
