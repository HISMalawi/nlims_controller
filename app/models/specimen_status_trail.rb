# frozen_string_literal: true

# Model class for specimen status trail
class SpecimenStatusTrail < ApplicationRecord
  belongs_to :specimen_status, class_name: 'SpecimenStatus', foreign_key: 'specimen_status_id'

  after_commit :push_status_to_master_nlims, on: %i[create], if: :local_nlims?
  after_commit :push_status_to_local_nlims, on: %i[create], unless: :local_nlims?
  after_commit :push_status_to_emr, on: %i[create], if: :local_nlims?

  private

  def local_nlims?
    Config.local_nlims?
  end

  # Specimen statuses (accepted/rejected in the lab) are order-level, so they go
  # to the EMR's order_status endpoint like test statuses, tracked without a test_id.
  def push_status_to_emr
    tracking_number = self.tracking_number
    return if !Config.master_update_source?(tracking_number) && Config.same_source?(tracking_number)
    return if Speciman.find_by(tracking_number:)&.source_system&.downcase == 'iblis'

    status = self.status
    return if EmrSyncService.emr_originated_status?(status)
    return if StatusSyncTracker.exists?(tracking_number:, test_id: nil, status:, app: 'emr')

    status_time = time_updated || updated_at
    StatusSyncTracker.create(tracking_number:, test_id: nil, status:, app: 'emr', time_updated: status_time)
    SyncWithEmrJob.perform_async({
      tracking_number:,
      status:,
      test_id: nil,
      action: 'status_update'
    }.stringify_keys)
    MahisCouchdbStatusSyncJob.enqueue_for(tracking_number, status, status_time)
  end

  def push_status_to_master_nlims
    return if Config.master_update_source?(tracking_number)
    return if OrderStatusSyncTracker.exists?(tracking_number:, status:)

    OrderStatusSyncTracker.create(tracking_number:, status:)
    SyncWithNlimsJob.perform_async({
      identifier: tracking_number,
      type: 'order',
      action: 'status_update'
    }.stringify_keys)
  end

  def push_status_to_local_nlims
    return if Config.same_source?(tracking_number)
    return if !local_nlims? && !Config.host_valid?(tracking_number)
    return if OrderStatusSyncTracker.exists?(tracking_number:, status:)

    OrderStatusSyncTracker.create(tracking_number:, status:)
    SyncWithNlimsJob.perform_async({
      identifier: tracking_number,
      type: 'order',
      action: 'status_update'
    }.stringify_keys)
  end

  def tracking_number
    Speciman.find_by(id: specimen_id)&.tracking_number
  end

  def status
    SpecimenStatus.find_by(id: specimen_status_id)&.name
  end
end
