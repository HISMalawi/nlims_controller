# frozen_string_literal: true

module SampleDispatches
  # Samples or results were delivered to a hub, a molecular lab or a facility. The samples are grouped into
  # shipments, one per facility the samples belong to. Each sample is handled on its own, so one bad shipment or
  # sample does not stop the others; the response reports what happened to each.
  class Delivery < Base
    REQUIRED_PARAMS = {
      date_of_delivery: 'date of delivery not provided',
      delivery_type: 'delivery type not provided'
    }.freeze
    SHIPMENTS_MESSAGE = 'shipments not provided, send a list of { facility_code, tracking_numbers }'
    DEFAULT_DISPATCHER = Pickup::DISPATCHER

    def call
      error = validation_error
      return rejected(error) if error

      summarize(shipments.each_with_object(empty_summary) { |shipment, summary| deliver(shipment, summary) })
    end

    private

    def validation_error
      missing_message(REQUIRED_PARAMS) ||
        (date_dispatched ? nil : 'date of delivery is not a valid date, use YYYY-MM-DD') ||
        (type ? nil : 'delivery type not recognised') ||
        (shipments.empty? ? SHIPMENTS_MESSAGE : nil)
    end

    def date_dispatched
      @date_dispatched ||= DispatchTime.parse(text(:date_of_delivery), text(:time_of_delivery))
    end

    def type
      @type ||= dispatch_type(text(:delivery_type))
    end

    def shipments
      @shipments ||= Array.wrap(@properties[:shipments]).select { |shipment| shipment.respond_to?(:key?) }
    end

    def details
      @details ||= { dispatcher: text(:dispatcher).presence || DEFAULT_DISPATCHER, date_dispatched:,
                     delivery_location: text(:delivery_location).presence }
    end

    def empty_summary
      { dispatched: [], already_dispatched: [], rejected: [] }
    end

    def deliver(shipment, summary)
      tracking_numbers = tracking_numbers_of(shipment)
      code = text(:facility_code, shipment)
      site = find_site(code)
      reason = shipment_problem(code, site, tracking_numbers)
      return summary[:rejected] << { facility_code: facility_id(code), tracking_numbers:, reason: } if reason

      tracking_numbers.each do |tracking_number|
        outcome = Dispatcher.dispatch(tracking_number:, site:, dispatch_type: type, details:)
        summary[outcome] << { tracking_number:, facility_code: site.id }
      end
    end

    def shipment_problem(code, site, tracking_numbers)
      return FACILITY_CODE_MISSING if code.blank?
      return FACILITY_CODE_UNKNOWN unless site

      'tracking numbers not provided' if tracking_numbers.empty?
    end

    # Sent as a list; a space separated string, as in v1, is accepted too
    def tracking_numbers_of(shipment)
      Array.wrap(shipment[:tracking_numbers]).flat_map { |value| value.to_s.split }.uniq
    end

    # A repeat is not an error: only a delivery where nothing was dispatched and some shipment was rejected is
    def summarize(summary)
      return ServiceResult.success(summary_message(summary), summary, OK) if summary[:dispatched].any?
      return ServiceResult.success(ALREADY_DISPATCHED_MESSAGE, summary, OK) if summary[:rejected].empty?

      rejected("no samples dispatched: #{summary_message(summary)}", summary)
    end

    def summary_message(summary)
      "#{summary[:dispatched].size} dispatched, #{summary[:already_dispatched].size} already dispatched, " \
        "#{summary[:rejected].size} shipment(s) rejected"
    end
  end
end
