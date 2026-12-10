# frozen_string_literal: true

# TestSerializer class for serializing tests
module TestSerializer
  class << self
    def serialize(test)
      {
        tracking_number: test&.speciman&.tracking_number,
        order_uuid: test&.speciman&.couch_id,
        test_uuid: test&.uuid,
        arv_number:test&.speciman&.arv_number,
        test_status: test&.test_status&.name,
        time_updated: test&.test_status_trail&.where(test_status_id: test&.test_status_id)&.first&.time_updated || test&.updated_at,
        test_type: (test&.test_type&.attributes || {}).merge(
          method_of_testing: test&.method_of_testing
        ),
        status_trail: test&.test_status_trail&.map do |trail|
          {
            status_id: trail&.test_status_id,
            trail_uuid: trail&.uuid,
            test_uuid: trail&.test_uuid,
            status: trail&.test_status&.name,
            timestamp: trail&.time_updated,
            status_reason: trail&.status_reason,
            person_talked_to: trail&.person_talked_to,
            collected_by: trail&.collected_by,
            collection_time: trail&.collection_time,
            updated_by: {
              first_name: trail&.who_updated_name&.split(' ')&.first,
              last_name: trail&.who_updated_name&.split(' ')&.last,
              id: trail&.who_updated_id,
              phone_number: trail&.who_updated_phone_number
            }
          }
        end,
        test_results: test&.test_results&.where&.not(result: '')&.where&.not(result: nil)&.map do |result|
          {
            uuid: result&.uuid,
            test_uuid: result&.test_uuid,
            measure: {
              name: result&.measure&.name,
              nlims_code: result&.measure&.nlims_code,
              moh_code: result&.measure&.moh_code,
              loinc_code: result&.measure&.loinc_code,
              preferred_name: result&.measure&.preferred_name,
              scientific_name: result&.measure&.scientific_name,
              short_name: result&.measure&.short_name,
              measure_type: result&.measure&.measure_type&.name
            },
            result: {
              value: result&.result,
              unit: result&.unit,
              reference_range: reference_range(result),
              result_date: result&.time_entered,
              platform: result&.device_name,
              platformserial: ''
            }
          }
        end,
        remarks: test&.remarks,
        culture: culture(test)
      }
    end

    def reference_range(result)
      range = {
        lower: result&.range_lower&.to_f,
        upper: result&.range_upper&.to_f,
        value: result&.range_value,
        interpretation: result&.range_interpretation
      }.compact
      range.presence
    end

    # Same shape the lab system sends (see TestsService.save_culture)
    def culture(test)
      susceptibilities = test&.drug_susceptibilities&.includes(:organism, :drug).to_a
      return nil if susceptibilities.empty?

      {
        organisms: susceptibilities.group_by(&:organism).map do |organism, rows|
          {
            name: organism&.name,
            nlims_code: organism&.nlims_code,
            drugs: rows.select(&:drug).map do |row|
              { name: row.drug.name, nlims_code: row.drug.nlims_code, zone: row.zone, mic: row.mic,
                interpretation: row.interpretation }
            end
          }
        end
      }
    end
  end
end
