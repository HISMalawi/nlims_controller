# frozen_string_literal: true

module SampleDispatches
  # A courier picked up one sample at the facility it belongs to
  class Pickup < Base
    REQUIRED_PARAMS = {
      tracking_number: 'tracking number not provided',
      date_sample_picked_up_by_courier: 'date sample picked up by courier not provided',
      facility_code: FACILITY_CODE_MISSING
    }.freeze
    DISPATCH_TYPE = 'sample_dispatched_from_facility'
    DISPATCHER = 'R4H'
    DELIVERY_LOCATION = 'pickup'

    def call
      error = validation_error
      return rejected(error) if error

      site = find_site(text(:facility_code))
      return rejected(FACILITY_CODE_UNKNOWN) unless site

      outcome = Dispatcher.dispatch(tracking_number:, site:, dispatch_type: dispatch_type(DISPATCH_TYPE), details:)
      message = outcome == :already_dispatched ? ALREADY_DISPATCHED_MESSAGE : 'sample dispatched successfully'
      ServiceResult.success(message, { tracking_number:, facility_code: site.id }, OK)
    end

    private

    def validation_error
      missing_message(REQUIRED_PARAMS) ||
        (date_dispatched ? nil : 'date sample picked up by courier is not a valid date, use YYYY-MM-DD')
    end

    def tracking_number
      text(:tracking_number)
    end

    def date_dispatched
      @date_dispatched ||= DispatchTime.parse(text(:date_sample_picked_up_by_courier), text(:time_of_sample_collected))
    end

    def details
      { dispatcher: DISPATCHER, date_dispatched:, delivery_location: DELIVERY_LOCATION }
    end
  end
end
