# frozen_string_literal: true

# Test model
class Test < ApplicationRecord
  belongs_to :test_type, class_name: 'TestType', foreign_key: 'test_type_id'
  belongs_to :test_status, class_name: 'TestStatus', foreign_key: 'test_status_id'
  belongs_to :speciman, class_name: 'Speciman', foreign_key: 'specimen_id'
  belongs_to :patient, class_name: 'Patient', foreign_key: 'patient_id'
  has_many :test_status_trail, class_name: 'TestStatusTrail'
  has_many :test_results, class_name: 'TestResult'
  has_many :drug_susceptibilities, class_name: 'DrugSusceptibility'

  # The test on an order that an update is for. An order can carry the same test
  # type more than once (e.g. one Cross-match per blood pack), so the test's uuid
  # decides; the test type alone is only enough when it can't be mistaken.
  def self.find_for_update(specimen_id:, nlims_code:, test_uuid: nil)
    same_type = joins(:test_type).where(specimen_id:, test_types: { nlims_code: })
    return same_type.first if test_uuid.blank?

    same_type.find_by(uuid: test_uuid) ||
      same_type.where(uuid: [nil, '']).first ||
      (same_type.count == 1 ? same_type.first : nil)
  end
end
