# frozen_string_literal: true

require 'rails_helper'

RSpec.describe SampleDispatches::Dispatcher do
  let(:site) { Site.create!(name: 'Area 18 Urban Health Centre', district: 'Lilongwe', enabled: true) }
  let(:other_site) { Site.create!(name: 'Chitipa District Hospital', district: 'Chitipa', enabled: true) }
  let(:dispatch_type) { SpecimenDispatchType.create!(name: 'sample_dispatched_from_facility') }

  def dispatch(tracking_number: 'X2578', at: site)
    described_class.dispatch(tracking_number:, site: at, dispatch_type:,
                             details: { dispatcher: 'R4H', date_dispatched: '2022-03-31 10:00:00',
                                        delivery_location: 'pickup' })
  end

  it 'records the dispatch with its site' do
    expect(dispatch).to eq(:dispatched)

    expect(SpecimenDispatch.last).to have_attributes(tracking_number: 'X2578', site_id: site.id,
                                                     dispatcher_type_id: dispatch_type.id, dispatcher: 'R4H',
                                                     delivery_location: 'pickup')
  end

  it 'records a sample once per site and dispatch type' do
    dispatch

    expect { expect(dispatch).to eq(:already_dispatched) }.not_to change(SpecimenDispatch, :count)
  end

  it 'records the same tracking number for a different site' do
    dispatch

    expect { expect(dispatch(at: other_site)).to eq(:dispatched) }.to change(SpecimenDispatch, :count).by(1)
  end

  it 'answers already dispatched when a concurrent request recorded it first' do
    dispatch
    allow(SpecimenDispatch).to receive(:exists?).and_return(false)

    expect(dispatch).to eq(:already_dispatched)
  end
end
