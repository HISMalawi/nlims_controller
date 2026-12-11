# frozen_string_literal: true

# # This is the model for the specimen dispatch table
class SpecimenDispatch < ApplicationRecord
  belongs_to :specimen_dispatch_types, class_name: 'SpecimenDispatchType', foreign_key: 'dispatcher_type_id'
  # Set by v2 dispatches; v1 dispatches have no site
  belongs_to :site, optional: true
end
