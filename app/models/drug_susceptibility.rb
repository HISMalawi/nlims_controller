# frozen_string_literal: true

# One organism grown on a culture test and, when tested, its susceptibility to
# one drug. A row without a drug records growth with no AST.
class DrugSusceptibility < ApplicationRecord
  belongs_to :test
  belongs_to :organism, foreign_key: 'organisms_id'
  belongs_to :drug, optional: true
end
