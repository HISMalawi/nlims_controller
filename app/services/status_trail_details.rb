# frozen_string_literal: true

# Who set a status and, for rejections, why (and, for issued blood, who
# collected it and when) — for the EMR push and the MaHIS CouchDB write, in the
# status-trail shape TestSerializer uses.
module StatusTrailDetails
  def self.for(tracking_number, status, test_id)
    trail = if test_id.present?
              TestStatusTrail.joins(:test_status).where(test_id:, test_statuses: { name: status }).last
            else
              SpecimenStatusTrail.joins(:specimen_status)
                                 .where(specimen_id: Speciman.find_by(tracking_number:)&.id,
                                        specimen_statuses: { name: status }).last
            end
    return {} unless trail

    {
      status_reason: trail.status_reason,
      person_talked_to: trail.person_talked_to,
      collected_by: trail.try(:collected_by),
      collection_time: trail.try(:collection_time),
      updated_by: {
        first_name: trail.who_updated_name&.split(' ')&.first,
        last_name: trail.who_updated_name&.split(' ')&.last,
        id: trail.who_updated_id,
        phone_number: trail.who_updated_phone_number
      }
    }.compact
  end
end
