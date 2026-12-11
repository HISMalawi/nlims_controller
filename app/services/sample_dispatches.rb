# frozen_string_literal: true

# Records sample movements sent by the sample transport system (NASTIS): pickups from a facility and deliveries
# to a hub, a molecular lab or back to a facility. Unlike v1, every dispatch names the facility (site) the sample
# belongs to, because a tracking number alone is not unique across facilities.
module SampleDispatches
  # Response statuses, sent both as the HTTP status and as the status field in the body
  OK = 200
  UNAUTHORIZED = 401 # credentials missing or wrong
  INVALID = 422 # the payload is incomplete or not acceptable
  ALREADY_DISPATCHED_MESSAGE = 'sample already dispatched from the given location (dispatch type)'
end
