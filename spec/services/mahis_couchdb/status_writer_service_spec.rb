# frozen_string_literal: true

require 'rails_helper'

RSpec.describe MahisCouchdb::StatusWriterService do
  subject(:service) { described_class.new(client, indicator_client: instance_double(MahisCouchdb::Client)) }

  let(:client) { instance_double(MahisCouchdb::Client, enabled?: true) }
  let(:specimen) { instance_double(Speciman, tracking_number: 'XNSY26BV1', couch_id: 'off-1', source_system: 'mahis_couchdb') }
  let(:lft) { { 'name' => 'Liver Function Tests', 'test_status' => nil, 'test_status_trail' => [] } }
  let(:xmatch) { { 'name' => 'Cross-match', 'test_status' => nil, 'test_status_trail' => [] } }
  let(:order) { { 'accession_number' => 'XNSY26BV1', 'order_status' => nil, 'order_status_trail' => [], 'tests' => [lft, xmatch] } }
  let(:doc) { { '_id' => 'patient-doc', '_rev' => '3-a', 'labOrders' => { 'saved' => [order], 'unsaved' => [] } } }
  let(:status_time) { '2026-11-25T00:02:43+02:00' }
  let(:entry) { ->(status) { { 'status_id' => 0, 'status' => status, 'timestamp' => '2026-11-25T00:02:43.000+02:00', 'updated_by' => {} } } }
  let(:nlims_xmatch) do
    instance_double(Test, id: 5_221_725, uuid: nil,
                          test_type: instance_double(TestType, name: 'Cross-match', preferred_name: 'Cross-match'))
  end

  before do
    allow(Speciman).to receive(:find_by).with(tracking_number: 'XNSY26BV1').and_return(specimen)
    allow(Test).to receive(:find_by).with(id: 5_221_725).and_return(nlims_xmatch)
    allow(service).to receive(:find_patient_doc).with(specimen).and_return(doc)
    allow(client).to receive(:put_doc)
    allow(StatusTrailDetails).to receive(:for).and_return({})
  end

  def write(status, test_id: nil)
    service.call(tracking_number: 'XNSY26BV1', status:, status_time:, test_id:)
  end

  # Offline devices only see what is in their CouchDB replica; the status goes on
  # the test, in the shape MaHIS's own serializer uses.
  it 'adds a test status to that test only and makes it current' do
    expect(write('started', test_id: 5_221_725)).to be(true)

    expect(xmatch['test_status_trail']).to eq([entry.call('started')])
    expect(xmatch['test_status']).to eq(entry.call('started'))
    expect(lft['test_status_trail']).to eq([])
    expect(client).to have_received(:put_doc).with(doc)
  end

  # Doctors see who rejected the sample and why, as on the IBLIS report.
  it 'records who set the status and the rejection reason' do
    allow(StatusTrailDetails).to receive(:for).with('XNSY26BV1', 'specimen_rejected', nil).and_return(
      status_reason: 'Sample haemolysed', updated_by: { first_name: 'petros', last_name: 'kayange', id: '7' }
    )

    write('specimen_rejected')

    expect(lft['test_status_trail'].last).to include(
      'status' => 'specimen_rejected', 'status_reason' => 'Sample haemolysed',
      'updated_by' => { 'first_name' => 'petros', 'last_name' => 'kayange', 'id' => '7' }
    )
  end

  # Specimen statuses (drawn, accepted, rejected...) apply to every test on the order.
  it 'adds a specimen status to every test of the order' do
    write('specimen_accepted')

    expect(lft['test_status_trail']).to eq([entry.call('specimen_accepted')])
    expect(xmatch['test_status_trail']).to eq([entry.call('specimen_accepted')])
  end

  it 'never writes the order-level status' do
    write('specimen_accepted')
    write('started', test_id: 5_221_725)

    expect(order['order_status']).to be_nil
    expect(order['order_status_trail']).to eq([])
  end

  it 'keeps the newest status current when an older one arrives later' do
    xmatch['test_status_trail'] = [{ 'status' => 'completed', 'timestamp' => '2026-11-25T00:09:00.000+02:00' }]

    write('started', test_id: 5_221_725)

    expect(xmatch['test_status_trail'].map { |e| e['status'] }).to eq(%w[completed started])
    expect(xmatch['test_status']['status']).to eq('completed')
  end

  it 'does not rewrite the doc when the status is already there' do
    xmatch['test_status_trail'] = [entry.call('started')]

    expect(write('started', test_id: 5_221_725)).to be(true)
    expect(client).not_to have_received(:put_doc)
  end

  it 'does not touch the listener flags, so MaHIS does not re-ingest the doc' do
    doc['processed_by_listener'] = true

    write('specimen_accepted')

    expect(doc['processed_by_listener']).to be(true)
    expect(doc).not_to have_key('sync_status')
  end

  it 'reports failure when the order is not in the patient doc' do
    doc['labOrders']['saved'] = []

    expect(write('specimen_accepted')).to be(false)
    expect(client).not_to have_received(:put_doc)
  end

  # A named test the order does not have will not appear by retrying.
  it 'skips a test status whose test is not on the order, without writing' do
    order['tests'] = [lft]

    expect(write('started', test_id: 5_221_725)).to be(true)
    expect(client).not_to have_received(:put_doc)
  end

  # IBLIS may update a test it added before that test's own CouchDB write lands.
  it 'adds a lab-added test missing from the order, then its status' do
    order['tests'] = [lft]
    allow(AddedTestSyncTracker).to receive(:exists?).with(test_id: '5221725', app: 'emr').and_return(true)
    allow(Test).to receive(:exists?).with(id: 5_221_725).and_return(true)
    allow(nlims_xmatch).to receive(:time_created).and_return(Time.zone.parse('2026-11-25 00:01:00'))
    allow(nlims_xmatch).to receive(:test_type)
      .and_return(instance_double(TestType, name: 'Cross-match', preferred_name: 'Cross-match', nlims_code: 'NLIMS_TT_0030_MWI'))
    allow(service).to receive(:mahis_test_concept_id).and_return(57_983)

    expect(write('started', test_id: 5_221_725)).to be(true)

    added = order['tests'].last
    expect(added).to include('name' => 'Cross-match', 'concept_id' => 57_983)
    expect(added['test_status_trail'].map { |e| e['status'] }).to eq(%w[Drawn started])
    expect(client).to have_received(:put_doc).with(doc)
  end

  it 'ignores orders that did not come from MaHIS CouchDB' do
    allow(specimen).to receive(:source_system).and_return(nil)

    expect(write('specimen_accepted')).to be(false)
  end

  it 'retries on a CouchDB conflict with the latest doc' do
    allow(service).to receive(:find_patient_doc).with(specimen) { doc.deep_dup }
    calls = 0
    allow(client).to receive(:put_doc) do
      calls += 1
      raise RestClient::Conflict if calls == 1
    end

    expect(write('specimen_accepted')).to be(true)
    expect(calls).to eq(2)
  end
end
