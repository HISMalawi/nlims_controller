# frozen_string_literal: true

require 'rails_helper'

RSpec.describe SampleDispatches::DispatchTime do
  include ActiveSupport::Testing::TimeHelpers

  it 'combines the date with the time sent' do
    expect(described_class.parse('2022-03-31', '14:05:09')).to eq('2022-03-31 14:05:09')
  end

  it 'ignores anything after the seconds' do
    expect(described_class.parse('2022-03-31', '14:05:09.123+02:00')).to eq('2022-03-31 14:05:09')
  end

  it 'accepts a time without seconds' do
    expect(described_class.parse('2022-03-31', '14:05')).to eq('2022-03-31 14:05:00')
  end

  it 'uses the current time when no time is sent' do
    travel_to Time.zone.parse('2026-12-06 09:10:11') do
      expect(described_class.parse('2022-03-31', nil)).to eq('2022-03-31 09:10:11')
      expect(described_class.parse('2022-03-31', ' ')).to eq('2022-03-31 09:10:11')
    end
  end

  it 'returns nil for a date or time it cannot read' do
    expect(described_class.parse('garbage', '10:00:00')).to be_nil
    expect(described_class.parse('2022-13-45', nil)).to be_nil
    expect(described_class.parse('', nil)).to be_nil
    expect(described_class.parse('2022-03-31', 'noon')).to be_nil
    expect(described_class.parse('2022-03-31', '25:00:00')).to be_nil
  end
end
