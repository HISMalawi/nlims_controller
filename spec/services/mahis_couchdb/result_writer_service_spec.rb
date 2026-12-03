# frozen_string_literal: true

require 'rails_helper'

RSpec.describe MahisCouchdb::ResultWriterService do
  subject(:service) { described_class.new(client, indicator_client: instance_double(MahisCouchdb::Client)) }

  let(:client) { instance_double(MahisCouchdb::Client, enabled?: true) }
  let(:specimen) { instance_double(Speciman, tracking_number: 'XNSY26BV108', couch_id: 'off-1', source_system: 'mahis_couchdb') }
  # Ordered in MaHIS: has a MaHIS obs id and uuid, but no test_uuid key.
  let(:gram_stain) { { 'id' => 60_342_565, 'concept_id' => 55_454, 'uuid' => 'aead7275', 'name' => 'Gram Stain', 'result' => nil } }
  # Added in IBLIS, written by NLIMS before MaHIS pulled it: no MaHIS id, no uuid.
  let(:lft) { { 'id' => nil, 'concept_id' => 37_743, 'uuid' => nil, 'name' => 'Liver Function Tests', 'result' => nil } }
  let(:order) { { 'accession_number' => 'XNSY26BV108', 'tests' => [gram_stain, lft] } }
  let(:doc) { { '_id' => 'patient-doc', 'labOrders' => { 'saved' => [order], 'unsaved' => [] } } }
  let(:alt) { { 'indicator' => { 'name' => 'ALT/GPT', 'nlims_code' => 'NLIMS_TI_0133_MWI' }, 'value' => '12', 'source' => 'nlims' } }
  # NLIMS has no uuid for a test the lab added.
  let(:nlims_lft) do
    instance_double(Test, id: 5_221_790, uuid: nil,
                          test_type: instance_double(TestType, name: 'Liver Function Tests', preferred_name: 'Liver Function Tests'))
  end

  before do
    allow(Speciman).to receive(:find_by).with(tracking_number: 'XNSY26BV108').and_return(specimen)
    allow(service).to receive(:find_patient_doc).with(specimen).and_return(doc)
    allow(service).to receive(:nlims_tests).and_return([nlims_lft])
    allow(service).to receive(:result_measures).and_return([alt])
    allow(client).to receive(:put_doc)
  end

  def write
    service.call(tracking_number: 'XNSY26BV108', test_id: 5_221_790)
  end

  # A blank NLIMS uuid matched the first test without a test_uuid key, so LFT
  # results landed on Gram Stain.
  it 'puts the results on the test they belong to, not on one that merely lacks a uuid' do
    write

    expect(gram_stain['result']).to be_nil
    expect(lft['result']).to eq([alt])
  end

  # MaHIS's listener cannot file a result without the MaHIS test id; the LIMS pull
  # worker brings the test and its result into MySQL.
  it 'does not queue a result for MaHIS on a lab-added test MaHIS has not pulled yet' do
    write

    expect(doc['labOrders']['results']).to be_empty
  end

  it 'queues the result for MaHIS once the test has a MaHIS id' do
    lft['id'] = 60_342_600

    write

    expect(doc['labOrders']['results'].map { |r| r['test_id'] }).to eq([60_342_600])
  end
end
