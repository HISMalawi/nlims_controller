# frozen_string_literal: true

require 'rails_helper'

RSpec.describe 'V2 dispatched samples listing', type: :request do
  include ActiveSupport::Testing::TimeHelpers

  let!(:area18) { Site.create!(name: 'Area 18 Urban Health Centre', district: 'Lilongwe', enabled: true) }
  let!(:chitipa) { Site.create!(name: 'Chitipa District Hospital', district: 'Chitipa', enabled: true) }
  let!(:pickup_type) { SpecimenDispatchType.create!(name: 'sample_dispatched_from_facility') }
  let!(:hub_type) { SpecimenDispatchType.create!(name: 'delivering_samples_to_district_hub') }
  let(:auth) { ActionController::HttpAuthentication::Basic.encode_credentials('r4h', 'secret') }

  # options: site:, type:, dispatcher:, location: (defaults: Area 18, pickup, R4H, pickup)
  def record(tracking_number, at:, **options)
    SpecimenDispatch.create!(tracking_number:, date_dispatched: at, site: options.fetch(:site, area18),
                             dispatcher_type_id: options.fetch(:type, pickup_type).id,
                             dispatcher: options.fetch(:dispatcher, 'R4H'),
                             delivery_location: options.fetch(:location, 'pickup'))
  end

  let!(:dec_pickup) { record('XA1', at: '2026-12-03 09:00:00') }
  let!(:dec_delivery) do
    record('XA1', at: '2026-12-05 14:30:00', type: hub_type, dispatcher: 'Courier Banda', location: 'Lilongwe hub')
  end
  let!(:dec_other_site) { record('XA1', at: '2026-12-04 10:00:00', site: chitipa) }
  let!(:nov_pickup) { record('XB2', at: '2026-11-20 08:00:00') }
  let!(:v1_row) do
    SpecimenDispatch.create!(tracking_number: 'XC3', dispatcher: 'rh4', dispatcher_type_id: pickup_type.id,
                             date_dispatched: '2026-12-01 07:00:00', delivery_location: 'pickup')
  end

  before do
    allow(UserService).to receive(:authenticate).and_return(false)
    allow(UserService).to receive(:authenticate).with('r4h', 'secret').and_return(true)
    travel_to Time.zone.parse('2026-12-11 12:00:00')
  end

  after { travel_back }

  def list(**query)
    list_with(auth, query)
  end

  def list_with(authorization, query = {})
    headers = authorization ? { 'Authorization' => authorization } : {}
    get '/api/v2/dispatch_sample', params: query, headers:
  end

  def body
    response.parsed_body
  end

  def data
    body['data']
  end

  def tracking_numbers_and_sites
    data['dispatches'].map { |dispatch| [dispatch['tracking_number'], dispatch['facility_code']] }
  end

  def expect_rejected(message, status: 422)
    expect(response).to have_http_status(status)
    expect(body).to include('status' => status, 'error' => true, 'message' => message, 'data' => {})
  end

  describe 'authentication' do
    it 'refuses a request without credentials' do
      list_with(nil)

      expect_rejected('authentication parameters not provided', status: 401)
    end

    it 'refuses wrong credentials' do
      list_with(ActionController::HttpAuthentication::Basic.encode_credentials('r4h', 'nope'))

      expect_rejected('username or password incorrect', status: 401)
    end

    it 'does not need a token' do
      list

      expect(response).to have_http_status(:ok)
    end
  end

  describe 'period' do
    it 'lists the current month, newest dispatch first, with the period used' do
      list

      expect(body).to include('status' => 200, 'error' => false,
                              'message' => 'dispatched samples retrieved successfully')
      expect(data['period']).to eq('start_date' => '2026-12-01', 'end_date' => '2026-12-31', 'days' => 31)
      expect(data['dispatches'].pluck('date_dispatched')).to eq(
        %w[2026-12-05T14:30:00+02:00 2026-12-04T10:00:00+02:00 2026-12-03T09:00:00+02:00 2026-12-01T07:00:00+02:00]
      )
      expect(data).to include('total' => 4, 'page' => 1, 'per_page' => 500, 'filters' => {})
    end

    it 'lists the dates asked for' do
      list(start_date: '2026-11-01', end_date: '2026-11-30')

      expect(tracking_numbers_and_sites).to eq([['XB2', area18.id]])
    end

    it 'includes the whole of the end date' do
      list(start_date: '2026-12-05', end_date: '2026-12-05')

      expect(tracking_numbers_and_sites).to eq([['XA1', area18.id]])
    end

    {
      { start_date: '2026-13-01' } => 'start_date is not a valid date, use YYYY-MM-DD',
      { end_date: 'yesterday' } => 'end_date is not a valid date, use YYYY-MM-DD',
      { start_date: '2026-12-10', end_date: '2026-12-01' } => 'end_date cannot be before start_date',
      { start_date: '2026-10-01', end_date: '2026-12-01' } => 'the period cannot be longer than one month (31 days)'
    }.each do |query, message|
      it "refuses #{query}" do
        list(**query)

        expect_rejected(message)
      end
    end
  end

  describe 'tracking number' do
    it 'follows one sample across all dates when no dates are sent' do
      record('XA1', at: '2025-06-01 08:00:00', site: chitipa, type: hub_type)

      list(tracking_number: ' XA1 ')

      expect(data['period']).to be_nil
      expect(data['filters']).to eq('tracking_number' => 'XA1')
      expect(tracking_numbers_and_sites).to eq([['XA1', area18.id], ['XA1', chitipa.id], ['XA1', area18.id],
                                                ['XA1', chitipa.id]])
    end

    it 'keeps to the dates when dates are sent too' do
      list(tracking_number: 'XA1', start_date: '2026-12-04', end_date: '2026-12-04')

      expect(tracking_numbers_and_sites).to eq([['XA1', chitipa.id]])
    end
  end

  describe 'filters' do
    it 'narrows to one facility, sent as a number or as text' do
      list(facility_code: chitipa.id)
      expect(tracking_numbers_and_sites).to eq([['XA1', chitipa.id]])

      list(facility_code: " #{chitipa.id} ")
      expect(data['filters']).to eq('facility_code' => chitipa.id)
    end

    it 'narrows to one dispatch type' do
      list(dispatch_type: 'delivering_samples_to_district_hub')

      expect(data['dispatches'].map { |d| [d['dispatch_type'], d['dispatcher'], d['delivery_location']] })
        .to eq([['delivering_samples_to_district_hub', 'Courier Banda', 'Lilongwe hub']])
    end

    it 'matches dispatcher and delivery location whatever the letter case' do
      list(dispatcher: 'courier banda')
      expect(data['total']).to eq(1)

      list(delivery_location: 'LILONGWE HUB')
      expect(data['total']).to eq(1)
    end

    it 'combines filters' do
      list(tracking_number: 'XA1', facility_code: area18.id, dispatch_type: 'sample_dispatched_from_facility')

      expect(data['dispatches'].pluck('date_dispatched')).to eq(['2026-12-03T09:00:00+02:00'])
    end

    it 'returns an empty list when nothing matches' do
      list(tracking_number: 'NOPE')

      expect(data).to include('total' => 0, 'dispatches' => [])
    end

    it 'refuses a facility code that is not a whole number' do
      list(facility_code: 'Chitipa')

      expect_rejected('facility code must be a whole number (the NLIMS site ID)')
    end

    it 'refuses a facility code that matches no site' do
      list(facility_code: 999_999)

      expect_rejected('facility code does not match any site in nlims')
    end

    it 'refuses an unknown dispatch type' do
      list(dispatch_type: 'delivering_by_drone')

      expect_rejected('dispatch type not recognised')
    end
  end

  describe 'each dispatch' do
    it 'has the sample, facility, movement and when it was recorded' do
      list(dispatch_type: 'delivering_samples_to_district_hub')

      expect(data['dispatches'].first).to eq(
        'tracking_number' => 'XA1', 'facility_code' => area18.id, 'facility_name' => 'Area 18 Urban Health Centre',
        'dispatch_type' => 'delivering_samples_to_district_hub', 'dispatcher' => 'Courier Banda',
        'date_dispatched' => '2026-12-05T14:30:00+02:00', 'delivery_location' => 'Lilongwe hub',
        'recorded_at' => dec_delivery.created_at.in_time_zone.iso8601
      )
    end

    it 'has no facility for a dispatch recorded through v1' do
      list(tracking_number: 'XC3')

      expect(data['dispatches'].first).to include('facility_code' => nil, 'facility_name' => nil, 'dispatcher' => 'rh4')
    end
  end

  describe 'paging' do
    it 'returns the page asked for, with the total across all pages' do
      list(per_page: 2, page: 2)

      expect(data).to include('page' => 2, 'per_page' => 2, 'total' => 4)
      expect(data['dispatches'].pluck('date_dispatched')).to eq(%w[2026-12-03T09:00:00+02:00
                                                                   2026-12-01T07:00:00+02:00])
    end

    it 'returns an empty page past the end' do
      list(per_page: 2, page: 3)

      expect(data).to include('total' => 4, 'dispatches' => [])
    end

    {
      { page: '0' } => 'page must be a whole number from 1',
      { page: 'two' } => 'page must be a whole number from 1',
      { per_page: '0' } => 'per_page must be a whole number from 1 to 1000',
      { per_page: '1001' } => 'per_page must be a whole number from 1 to 1000'
    }.each do |query, message|
      it "refuses #{query}" do
        list(**query)

        expect_rejected(message)
      end
    end
  end
end
