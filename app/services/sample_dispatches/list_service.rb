# frozen_string_literal: true

module SampleDispatches
  # Lists the recorded dispatches (pickups and deliveries) whose dispatch date falls in a period of at most a month,
  # the current month unless dates are given, optionally narrowed by any combination of filters, newest first and a
  # page at a time. A tracking number sent without dates is searched across all dates, to follow one sample.
  class ListService < Base
    # request param => column on specimen_dispatches; facility_code and dispatch_type are looked up first
    TEXT_FILTERS = { tracking_number: :tracking_number, dispatcher: :dispatcher,
                     delivery_location: :delivery_location }.freeze
    DEFAULT_PER_PAGE = 500
    MAX_PER_PAGE = 1000

    def call
      error = validation_error
      return rejected(error) if error

      scope = filtered
      ServiceResult.success('dispatched samples retrieved successfully', response_data(scope), OK)
    end

    private

    def validation_error
      return period.error if period && !period.valid?

      facility_error || dispatch_type_error || paging_error
    end

    # nil when a tracking number is followed across all dates
    def period
      return @period if defined?(@period)

      all_dates = text(:tracking_number).present? && text(:start_date).blank? && text(:end_date).blank?
      @period = all_dates ? nil : DatePeriod.new(text(:start_date), text(:end_date))
    end

    def facility_error
      return if text(:facility_code).blank?
      return 'facility code must be a whole number (the NLIMS site ID)' unless facility_id(text(:facility_code))

      FACILITY_CODE_UNKNOWN unless site
    end

    def dispatch_type_error
      'dispatch type not recognised' if text(:dispatch_type).present? && !type
    end

    def paging_error
      return 'page must be a whole number from 1' unless page
      return "per_page must be a whole number from 1 to #{MAX_PER_PAGE}" unless per_page

      nil
    end

    def site
      return @site if defined?(@site)

      @site = text(:facility_code).present? ? find_site(text(:facility_code)) : nil
    end

    def type
      return @type if defined?(@type)

      @type = text(:dispatch_type).present? ? dispatch_type(text(:dispatch_type)) : nil
    end

    def page
      @page ||= whole_number(:page, 1)
    end

    def per_page
      @per_page ||= whole_number(:per_page, DEFAULT_PER_PAGE)&.then { |value| value <= MAX_PER_PAGE ? value : nil }
    end

    # The number sent, the default when nothing is sent, or nil when it is not a whole number from 1
    def whole_number(key, default)
      value = text(key)
      return default if value.blank?

      value.match?(/\A\d+\z/) && value.to_i.positive? ? value.to_i : nil
    end

    def filtered
      SpecimenDispatch.where(conditions)
    end

    # Validation has already made sure a facility code or dispatch type that was sent matches a site or type
    def conditions
      TEXT_FILTERS.to_h { |key, column| [column, text(key)] }.compact_blank
                  .merge({ date_dispatched: period&.range, site_id: site&.id, dispatcher_type_id: type&.id }.compact)
    end

    # The filters as applied: facility_code as the site ID number, the others as sent (trimmed)
    def applied_filters
      filters = (TEXT_FILTERS.keys + %i[dispatch_type]).index_with { |key| text(key) }.compact_blank
      filters[:facility_code] = site.id if text(:facility_code).present?
      filters
    end

    def response_data(scope)
      { period: period&.to_h, filters: applied_filters, page:, per_page:, total: scope.count,
        dispatches: page_of(scope).map { |dispatch| serialize(dispatch) } }
    end

    # Newest dispatch first
    def page_of(scope)
      scope.includes(:site, :specimen_dispatch_types).order(date_dispatched: :desc, id: :desc)
           .offset((page - 1) * per_page).limit(per_page)
    end

    def serialize(dispatch)
      {
        tracking_number: dispatch.tracking_number, facility_code: dispatch.site_id,
        facility_name: dispatch.site&.name, dispatch_type: dispatch.specimen_dispatch_types&.name,
        dispatcher: dispatch.dispatcher, date_dispatched: dispatch.date_dispatched&.in_time_zone&.iso8601,
        delivery_location: dispatch.delivery_location, recorded_at: dispatch.created_at.in_time_zone.iso8601
      }
    end
  end
end
