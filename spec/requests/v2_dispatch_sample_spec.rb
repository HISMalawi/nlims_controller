# frozen_string_literal: true

require 'rails_helper'

RSpec.describe 'V2 dispatch sample', type: :request do
  let!(:area18) { Site.create!(name: 'Area 18 Urban Health Centre', district: 'Lilongwe', enabled: true) }
  let!(:chitipa) { Site.create!(name: 'Chitipa District Hospital', district: 'Chitipa', enabled: true) }
  let!(:pickup_type) { SpecimenDispatchType.create!(name: 'sample_dispatched_from_facility') }
  let!(:hub_type) { SpecimenDispatchType.create!(name: 'delivering_samples_to_district_hub') }
  let(:auth) { ActionController::HttpAuthentication::Basic.encode_credentials('r4h', 'secret') }

  let(:pickup) do
    { case_type: 'Sample', tracking_number: 'X2578', date_sample_picked_up_by_courier: '2022-03-31',
      time_of_sample_collected: '10:15:00', facility_code: area18.id }
  end
  let(:delivery) do
    { case_type: 'delivery', date_of_delivery: '2021-12-29', time_of_delivery: '14:00:00',
      delivery_type: 'delivering_samples_to_district_hub',
      shipments: [
        { facility_code: area18.id, tracking_numbers: %w[XND223V11 XND223V12] },
        { facility_code: chitipa.id, tracking_numbers: %w[XND223V14] }
      ] }
  end

  before do
    allow(UserService).to receive(:authenticate).and_return(false)
    allow(UserService).to receive(:authenticate).with('r4h', 'secret').and_return(true)
  end

  def dispatch(properties, version: 'v2', authorization: auth)
    headers = authorization ? { 'Authorization' => authorization } : {}
    post "/api/#{version}/dispatch_sample", params: { properties: }, headers:, as: :json
  end

  def body
    response.parsed_body
  end

  def expect_rejected(message, status: 422)
    expect(response).to have_http_status(status)
    expect(body).to include('status' => status, 'error' => true, 'message' => message)
  end

  # Every response carries the same status in HTTP and in the body
  after do
    expect(response.status).to eq(body['status']) if response && body.is_a?(Hash) && body['status']
  end

  describe 'authentication' do
    it 'refuses a request without credentials' do
      expect { dispatch(pickup, authorization: nil) }.not_to change(SpecimenDispatch, :count)
      expect_rejected('authentication parameters not provided', status: 401)
    end

    it 'refuses wrong credentials' do
      dispatch(pickup, authorization: ActionController::HttpAuthentication::Basic.encode_credentials('r4h', 'nope'))

      expect_rejected('username or password incorrect', status: 401)
    end

    it 'refuses an Authorization header that is not Basic' do
      dispatch(pickup, authorization: 'Bearer abc')

      expect_rejected('username or password incorrect', status: 401)
    end

    it 'refuses Basic credentials that do not decode to text' do
      dispatch(pickup, authorization: "Basic #{Base64.strict_encode64("\xFF\xFE:\x80")}")

      expect_rejected('username or password incorrect', status: 401)
    end

    it 'does not need a token' do
      dispatch(pickup)

      expect(body['error']).to be(false)
    end
  end

  describe 'payload' do
    it 'refuses a request without properties' do
      post '/api/v2/dispatch_sample', params: {}, headers: { 'Authorization' => auth }, as: :json

      expect_rejected('dispatching details not available')
    end

    it 'refuses an unknown case type' do
      dispatch(pickup.merge(case_type: 'return'))

      expect_rejected('case type not provided or not supported, use Sample or delivery')
    end
  end

  describe 'sample pickup' do
    it 'records the dispatch against the facility' do
      expect { dispatch(pickup) }.to change(SpecimenDispatch, :count).by(1)

      expect(body).to eq('status' => 200, 'error' => false, 'message' => 'sample dispatched successfully',
                         'data' => { 'tracking_number' => 'X2578', 'facility_code' => area18.id })
      expect(SpecimenDispatch.last).to have_attributes(
        tracking_number: 'X2578', site_id: area18.id, dispatcher_type_id: pickup_type.id, dispatcher: 'R4H',
        delivery_location: 'pickup', date_dispatched: Time.zone.parse('2022-03-31 10:15:00')
      )
    end

    it 'accepts the facility code as text and the case type in any letter case' do
      dispatch(pickup.merge(facility_code: " #{area18.id} ", case_type: 'SAMPLE'))

      expect(SpecimenDispatch.last.site_id).to eq(area18.id)
    end

    it 'records the same sample from the same facility once and answers a repeat with 200' do
      dispatch(pickup)

      expect { dispatch(pickup) }.not_to change(SpecimenDispatch, :count)
      expect(body).to eq('status' => 200, 'error' => false,
                         'message' => 'sample already dispatched from the given location (dispatch type)',
                         'data' => { 'tracking_number' => 'X2578', 'facility_code' => area18.id })
    end

    it 'records the same tracking number from another facility' do
      dispatch(pickup)

      expect { dispatch(pickup.merge(facility_code: chitipa.id)) }.to change(SpecimenDispatch, :count).by(1)
      expect(SpecimenDispatch.where(tracking_number: 'X2578').pluck(:site_id)).to contain_exactly(area18.id,
                                                                                                  chitipa.id)
    end

    {
      tracking_number: 'tracking number not provided',
      date_sample_picked_up_by_courier: 'date sample picked up by courier not provided',
      facility_code: 'facility code not provided'
    }.each do |key, message|
      it "requires #{key}" do
        expect { dispatch(pickup.merge(key => ' ')) }.not_to change(SpecimenDispatch, :count)
        expect_rejected(message)
      end
    end

    it 'refuses a facility code that matches no site' do
      dispatch(pickup.merge(facility_code: 999_999))

      expect_rejected('facility code does not match any site in nlims')
    end

    it 'refuses a facility code that is not a number' do
      dispatch(pickup.merge(facility_code: 'Area 18'))

      expect_rejected('facility code does not match any site in nlims')
    end

    it 'refuses a date it cannot read' do
      dispatch(pickup.merge(date_sample_picked_up_by_courier: '31/03/2022'))

      expect_rejected('date sample picked up by courier is not a valid date, use YYYY-MM-DD')
    end
  end

  describe 'delivery' do
    it 'records every sample against the facility of its shipment' do
      expect { dispatch(delivery) }.to change(SpecimenDispatch, :count).by(3)

      expect(body).to include('status' => 200, 'error' => false,
                              'message' => '3 dispatched, 0 already dispatched, 0 shipment(s) rejected')
      expect(body['data']['dispatched']).to contain_exactly(
        { 'tracking_number' => 'XND223V11', 'facility_code' => area18.id },
        { 'tracking_number' => 'XND223V12', 'facility_code' => area18.id },
        { 'tracking_number' => 'XND223V14', 'facility_code' => chitipa.id }
      )
      expect(SpecimenDispatch.find_by(tracking_number: 'XND223V14')).to have_attributes(
        site_id: chitipa.id, dispatcher_type_id: hub_type.id, dispatcher: 'R4H',
        date_dispatched: Time.zone.parse('2021-12-29 14:00:00')
      )
    end

    it 'keeps the optional dispatcher and delivery location' do
      dispatch(delivery.merge(dispatcher: 'courier x', delivery_location: 'Lilongwe hub'))

      expect(SpecimenDispatch.last).to have_attributes(dispatcher: 'courier x', delivery_location: 'Lilongwe hub')
    end

    it 'accepts tracking numbers as a space separated string' do
      dispatch(delivery.merge(shipments: [{ facility_code: area18.id, tracking_numbers: 'XND223V11 XND223V12' }]))

      expect(SpecimenDispatch.pluck(:tracking_number)).to contain_exactly('XND223V11', 'XND223V12')
    end

    it 'reports samples already dispatched and still records the rest' do
      dispatch(delivery.merge(shipments: [{ facility_code: area18.id, tracking_numbers: %w[XND223V11] }]))

      expect { dispatch(delivery) }.to change(SpecimenDispatch, :count).by(2)
      expect(body['error']).to be(false)
      expect(body['data']['already_dispatched']).to eq([{ 'tracking_number' => 'XND223V11',
                                                          'facility_code' => area18.id }])
    end

    it 'answers already dispatched when every sample was dispatched before' do
      dispatch(delivery)

      expect { dispatch(delivery) }.not_to change(SpecimenDispatch, :count)
      expect(body).to include('status' => 200, 'error' => false,
                              'message' => 'sample already dispatched from the given location (dispatch type)')
      expect(body['data']['already_dispatched'].size).to eq(3)
    end

    it 'is an error when nothing was dispatched and a shipment was rejected, even with repeats' do
      dispatch(delivery)
      shipments = delivery[:shipments] + [{ facility_code: 999_999, tracking_numbers: %w[XND223V16] }]

      dispatch(delivery.merge(shipments:))

      expect_rejected('no samples dispatched: 0 dispatched, 3 already dispatched, 1 shipment(s) rejected')
    end

    it 'rejects a shipment with a bad facility code and records the others' do
      shipments = delivery[:shipments] + [{ facility_code: 999_999, tracking_numbers: %w[XND223V16] },
                                          { tracking_numbers: %w[XND223V17] },
                                          { facility_code: area18.id, tracking_numbers: [] }]

      expect { dispatch(delivery.merge(shipments:)) }.to change(SpecimenDispatch, :count).by(3)
      expect(body['message']).to eq('3 dispatched, 0 already dispatched, 3 shipment(s) rejected')
      expect(body['data']['rejected']).to eq([
                                               { 'facility_code' => 999_999, 'tracking_numbers' => ['XND223V16'],
                                                 'reason' => 'facility code does not match any site in nlims' },
                                               { 'facility_code' => nil, 'tracking_numbers' => ['XND223V17'],
                                                 'reason' => 'facility code not provided' },
                                               { 'facility_code' => area18.id, 'tracking_numbers' => [],
                                                 'reason' => 'tracking numbers not provided' }
                                             ])
    end

    it 'answers every facility_code as a number, whether it was sent as a number or as text' do
      shipments = [{ facility_code: " #{area18.id} ", tracking_numbers: %w[XND223V11] },
                   { facility_code: '999999', tracking_numbers: %w[XND223V16] },
                   { facility_code: 'Chitipa', tracking_numbers: %w[XND223V17] }]

      dispatch(delivery.merge(shipments:))

      expect(body['data']['dispatched']).to eq([{ 'tracking_number' => 'XND223V11', 'facility_code' => area18.id }])
      expect(body['data']['rejected'].pluck('facility_code')).to eq([999_999, nil])
    end

    it 'is an error when no shipment could be recorded' do
      dispatch(delivery.merge(shipments: [{ facility_code: 999_999, tracking_numbers: %w[XND223V16] }]))

      expect_rejected('no samples dispatched: 0 dispatched, 0 already dispatched, 1 shipment(s) rejected')
    end

    {
      date_of_delivery: 'date of delivery not provided',
      delivery_type: 'delivery type not provided'
    }.each do |key, message|
      it "requires #{key}" do
        dispatch(delivery.merge(key => ''))

        expect_rejected(message)
      end
    end

    it 'requires shipments' do
      dispatch(delivery.except(:shipments))

      expect_rejected('shipments not provided, send a list of { facility_code, tracking_numbers }')
    end

    it 'refuses the v1 tracking_numbers string without shipments' do
      dispatch(delivery.except(:shipments).merge(tracking_numbers: 'XND223V11 XND223V12'))

      expect_rejected('shipments not provided, send a list of { facility_code, tracking_numbers }')
    end

    it 'refuses an unknown delivery type' do
      expect { dispatch(delivery.merge(delivery_type: 'delivering_by_drone')) }.not_to change(SpecimenDispatch, :count)
      expect_rejected('delivery type not recognised')
    end
  end

  describe 'v1' do
    it 'still dispatches without a facility' do
      v1_pickup = pickup.except(:facility_code)

      expect { dispatch(v1_pickup, version: 'v1') }.to change(SpecimenDispatch, :count).by(1)

      expect(JSON.parse(response.body)).to include('status' => 200, 'error' => false)
      expect(SpecimenDispatch.last).to have_attributes(tracking_number: 'X2578', site_id: nil)
    end
  end
end
