# frozen_string_literal: true

require 'rails_helper'

RSpec.describe MahisCouchdb::AddedTestWriterService do
  subject(:service) { described_class.new(client, indicator_client: instance_double(MahisCouchdb::Client)) }

  let(:client) { instance_double(MahisCouchdb::Client, enabled?: true) }
  let(:specimen) { instance_double(Speciman, tracking_number: 'XNSY26BV1', couch_id: 'off-1', source_system: 'mahis_couchdb') }
  let(:lft) { { 'name' => 'Liver Function Tests', 'test_status' => nil, 'test_status_trail' => [] } }
  let(:order) { { 'accession_number' => 'XNSY26BV1', 'tests' => [lft] } }
  let(:doc) { { '_id' => 'patient-doc', '_rev' => '3-a', 'labOrders' => { 'saved' => [order], 'unsaved' => [] } } }
  let(:glucose) do
    instance_double(Test, id: 5_221_800, uuid: nil, time_created: Time.zone.parse('2026-12-03 10:15:00'),
                          test_type: instance_double(TestType, name: 'Glucose', preferred_name: 'Glucose',
                                                               nlims_code: 'NLIMS_TT_0038_MWI'))
  end

  before do
    allow(Speciman).to receive(:find_by).with(tracking_number: 'XNSY26BV1').and_return(specimen)
    allow(Test).to receive(:find_by).with(id: 5_221_800).and_return(glucose)
    allow(service).to receive(:find_patient_doc).with(specimen).and_return(doc)
    allow(service).to receive(:mahis_test_concept_id).with('NLIMS_TT_0038_MWI').and_return(34_186)
    allow(client).to receive(:put_doc)
  end

  def write
    service.call(tracking_number: 'XNSY26BV1', test_id: 5_221_800)
  end

  # Same shape as MaHIS's Lab::LabOrderSerializer test, so devices show it like any other test.
  it 'adds the lab-added test to the order with its Drawn status' do
    expect(write).to be(true)

    drawn = { 'status_id' => 0, 'status' => 'Drawn', 'timestamp' => '2026-12-03T10:15:00.000+02:00', 'updated_by' => {} }
    expect(order['tests'].last).to eq(
      'id' => nil, 'concept_id' => 34_186, 'uuid' => nil, 'name' => 'Glucose',
      'test_method' => { 'concept_id' => nil, 'name' => nil }, 'result' => nil,
      'test_status' => drawn, 'test_status_trail' => [drawn]
    )
    expect(client).to have_received(:put_doc).with(doc)
  end

  it 'does not add a test the order already has' do
    order['tests'] << { 'name' => 'Glucose' }

    expect(write).to be(true)
    expect(order['tests'].size).to eq(2)
    expect(client).not_to have_received(:put_doc)
  end

  it 'reports failure when the order is not in the patient doc yet, so the job retries' do
    doc['labOrders']['saved'] = []

    expect(write).to be(false)
  end

  it 'ignores orders that did not come from MaHIS CouchDB' do
    allow(specimen).to receive(:source_system).and_return('mahis')

    expect(write).to be(false)
    expect(client).not_to have_received(:put_doc)
  end
end
