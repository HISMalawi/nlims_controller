# frozen_string_literal: true

module SampleDispatches
  # Combines the date sent (YYYY-MM-DD) with the optional time sent (HH:MM or HH:MM:SS, anything after the
  # seconds is ignored). Without a time, the current time is used, as in v1.
  module DispatchTime
    CLOCK = /\A\d{1,2}:\d{2}(:\d{2})?\z/

    module_function

    # 'YYYY-MM-DD HH:MM:SS', or nil when the date or time cannot be read
    def parse(date, time = nil)
      day = Date.iso8601(date.to_s.strip)
      clock = time.to_s.strip[0..7].presence || Time.current.strftime('%H:%M:%S')
      return nil unless clock.match?(CLOCK)

      Time.zone.parse("#{day.iso8601} #{clock}")&.strftime('%Y-%m-%d %H:%M:%S')
    rescue ArgumentError # Date::Error is an ArgumentError
      nil
    end
  end
end
