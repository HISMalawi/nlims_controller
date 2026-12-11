# frozen_string_literal: true

module SampleDispatches
  # Records one sample movement, once: a sample is dispatched at most once per site and dispatch type
  module Dispatcher
    module_function

    # details: { dispatcher:, date_dispatched:, delivery_location: }
    # :dispatched when recorded now, :already_dispatched when it was recorded before
    def dispatch(tracking_number:, site:, dispatch_type:, details:)
      key = { tracking_number:, site_id: site.id, dispatcher_type_id: dispatch_type.id }
      return :already_dispatched if SpecimenDispatch.exists?(key)

      SpecimenDispatch.create!(key.merge(details.slice(:dispatcher, :date_dispatched, :delivery_location)))
      :dispatched
    rescue ActiveRecord::RecordNotUnique
      # lost a race with a concurrent request for the same sample
      :already_dispatched
    end
  end
end
