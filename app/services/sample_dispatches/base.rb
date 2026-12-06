# frozen_string_literal: true

module SampleDispatches
  # What pickups and deliveries share: reading and validating the payload, and finding the site and dispatch type
  class Base
    FACILITY_CODE_MISSING = 'facility code not provided'
    FACILITY_CODE_UNKNOWN = 'facility code does not match any site in nlims'

    def self.call(properties)
      new(properties).call
    end

    def initialize(properties)
      @properties = properties
    end

    private

    def text(key, source = @properties)
      source[key].to_s.strip
    end

    # The message for the first required parameter that is missing or blank, checked in the order given
    def missing_message(required, source = @properties)
      required.each { |key, message| return message if text(key, source).blank? }
      nil
    end

    # The facility code is the id of the site in nlims, sent as a number or as text made of digits.
    # As a number, or nil when it is missing or not a whole number; responses always carry it in this form.
    def facility_id(code)
      code = code.to_s.strip
      code.match?(/\A\d+\z/) ? code.to_i : nil
    end

    # nil when the code is not a whole number or matches no site
    def find_site(code)
      id = facility_id(code)
      id && Site.find_by(id:)
    end

    def dispatch_type(name)
      SpecimenDispatchType.find_by(name:)
    end

    def rejected(message, data = {})
      ServiceResult.failure(message, INVALID, data)
    end
  end
end
