# frozen_string_literal: true

module SampleDispatches
  # Entry point: hands the payload to the handler for its case type, 'Sample' (a pickup) or 'delivery'
  class DispatchService
    NO_DETAILS_MESSAGE = 'dispatching details not available'
    CASE_TYPE_MESSAGE = 'case type not provided or not supported, use Sample or delivery'

    def self.call(properties)
      return ServiceResult.failure(NO_DETAILS_MESSAGE, INVALID) unless details?(properties)

      handler = handler_for(properties[:case_type])
      return ServiceResult.failure(CASE_TYPE_MESSAGE, INVALID) unless handler

      handler.call(properties)
    end

    def self.details?(properties)
      properties.respond_to?(:key?) && properties.present?
    end

    def self.handler_for(case_type)
      case case_type.to_s.strip.downcase
      when 'sample' then Pickup
      when 'delivery' then Delivery
      end
    end
  end
end
