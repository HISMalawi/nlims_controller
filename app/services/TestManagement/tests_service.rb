# frozen_string_literal: true

# TestManagement module
module TestManagement
  # TestsService class
  class TestsService
    def self.update_tests(order, params)
      order, lab_test, test_status = validate_test_update_params(order, params)
      return [false, lab_test] if order == false

      ActiveRecord::Base.transaction do
        params[:status_trail].each do |trail|
          trail_status = TestStatus.find_by(name: trail[:status])
          next unless trail_status.present?

          existing_trail = TestStatusTrail.find_by(test_id: lab_test.id, test_status_id: trail_status.id)
          if existing_trail
            fill_status_reason(existing_trail, trail)
            fill_blood_issue_details(existing_trail, trail)
            next
          end

          TestStatusTrail.create!(
            test_id: lab_test.id,
            test_uuid: trail[:test_uuid],
            uuid: trail[:trail_uuid],
            time_updated: trail[:timestamp],
            test_status_id: trail_status.id,
            who_updated_id: trail[:updated_by]['id'].to_s,
            who_updated_name: "#{trail[:updated_by]['first_name']} #{trail[:updated_by]['last_name']}",
            who_updated_phone_number: trail[:updated_by]['phone_number'].to_s,
            status_reason: trail[:status_reason].presence,
            person_talked_to: trail[:person_talked_to].presence,
            collected_by: trail[:collected_by].presence,
            collection_time: trail[:collection_time].presence
          )
        end
        TestManagement::TestStatusUpdaterService.call(lab_test.id, test_status)
        lab_test.update_columns(remarks: params[:remarks].presence) if params.key?(:remarks) && lab_test.remarks != params[:remarks].presence
        if test_status&.id == TestStatus.get_test_status_id('verified')
          results_synced = params[:test_results].present? && add_test_results(params, lab_test.id, order)
          if save_culture(lab_test, params[:culture]) && !results_synced
            result_sync_tracker(order.tracking_number, lab_test.id, force_create: true)
          end
        end
        [true, 'test updated successfuly']
      rescue StandardError => e
        [false, e.message]
      end
    end

    # IBLIS can attach the reason (and who was told) after the status row was
    # first synced; fill it in on the row NLIMS already has.
    def self.fill_status_reason(existing_trail, trail)
      reason = trail[:status_reason].presence
      talked_to = trail[:person_talked_to].presence
      return if reason.blank? && talked_to.blank?
      return if existing_trail.status_reason == reason && existing_trail.person_talked_to == talked_to

      existing_trail.update!(status_reason: reason || existing_trail.status_reason,
                             person_talked_to: talked_to || existing_trail.person_talked_to)
    end

    # Who collected an issued cross-match's blood and when, for a row first synced without them
    def self.fill_blood_issue_details(existing_trail, trail)
      collected_by = trail[:collected_by].presence
      return if collected_by.blank? || existing_trail.collected_by.present?

      existing_trail.update!(collected_by:, collection_time: trail[:collection_time].presence)
    end

    def self.range_attributes(result_params)
      range = result_params[:reference_range] || {}
      {
        range_lower: range[:lower],
        range_upper: range[:upper],
        range_value: range[:value].presence,
        range_interpretation: range[:interpretation].presence
      }
    end

    # Organisms grown and their AST. IBLIS sends the full set each time, so the
    # stored set is replaced when it differs. Returns true when something changed.
    def self.save_culture(lab_test, culture)
      return false if culture.blank?

      rows = Array(culture[:organisms]).flat_map { |organism| culture_rows(organism) }.compact
      stored_rows = DrugSusceptibility.where(test_id: lab_test.id)
                                      .pluck(:organisms_id, :drug_id, :zone, :mic, :interpretation)
      return false if rows.map { |r| r.map(&:to_s) }.sort == stored_rows.map { |r| r.map(&:to_s) }.sort

      DrugSusceptibility.where(test_id: lab_test.id).delete_all
      rows.each do |organism_id, drug_id, zone, mic, interpretation|
        DrugSusceptibility.create!(test_id: lab_test.id, organisms_id: organism_id, drug_id:, zone:, mic:,
                                   interpretation:)
      end
      true
    end

    def self.culture_rows(organism_params)
      organism = Organism.find_by(nlims_code: organism_params[:nlims_code].presence) ||
                 Organism.find_by(name: organism_params[:name])
      unless organism
        Rails.logger.warn("Culture: unknown organism #{organism_params[:nlims_code]} #{organism_params[:name]}")
        return []
      end

      drugs = Array(organism_params[:drugs])
      return [[organism.id, nil, nil, nil, nil]] if drugs.empty?

      drugs.map do |drug_params|
        drug = Drug.find_by(nlims_code: drug_params[:nlims_code].presence) || Drug.find_by(name: drug_params[:name])
        unless drug
          Rails.logger.warn("Culture: unknown drug #{drug_params[:nlims_code]} #{drug_params[:name]}")
          next
        end

        [organism.id, drug.id, drug_params[:zone].presence, drug_params[:mic].presence,
         drug_params[:interpretation].presence]
      end
    end

    # Returns true when a result was created or changed (and queued for sync).
    def self.add_test_results(params, lab_test_id, order)
      synced = false
      params[:test_results].each do |test_result|
        measures = Measure.where(nlims_code: test_result[:measure][:nlims_code]) || Measure.where(name: test_result[:measure][:name])
        measure = TesttypeMeasure.where(test_type_id: Test.find_by(id: lab_test_id)&.test_type_id,
                                        measure_id: measures&.ids)&.first&.measure
        result_params = test_result[:result]
        next if measure.blank?
        next if result_params[:value] == 'Failed'
        next unless result_params[:value].present?

        # Handle special case for Viral Load to remove commas
        result_value = if measure.nlims_code == 'NLIMS_TT_0071_MWI'
                         result_params[:value].gsub(',',
                                                    '')
                       else
                         result_params[:value]
                       end
        if result_already_available?(lab_test_id, measure.id, result_value)
          # Same value: still record unit/range a lab system sent later.
          details = {}
          details.merge!(range_attributes(result_params)) if result_params.key?(:reference_range)
          details[:unit] = result_params[:unit] if result_params.key?(:unit)
          TestResult.find_by(test_id: lab_test_id, measure_id: measure.id).update!(details) if details.any?
          next
        end

        synced = true
        previous_result = TestResult.find_by(test_id: lab_test_id, measure_id: measure.id)
        device_name = "#{result_params[:platform]} #{result_params[:platformserial]}".strip
        if previous_result.present?
          TestResultTrail.create!(
            uuid: test_result[:uuid],
            measure_id: measure.id,
            test_id: lab_test_id,
            test_uuid: Test.find_by(id: lab_test_id)&.test_uuid,
            old_result: previous_result.result,
            new_result: result_value,
            old_device_name: previous_result.device_name,
            new_device_name: device_name,
            old_time_entered: previous_result.time_entered,
            new_time_entered: result_params[:result_date]
          )
          previous_result.update!(result: result_value, time_entered: result_params[:result_date],
                                  unit: result_params[:unit], **range_attributes(result_params))
          test_status_trail = TestStatusTrail.where(test_id: lab_test_id, test_status_id: 5).first
          test_status_trail.update!(time_updated: result_params[:result_date]) unless test_status_trail.blank?
          result_sync_tracker(order.tracking_number, lab_test_id, force_create: true)
        else
          TestResult.create!(
            measure_id: measure.id,
            test_id: lab_test_id,
            result: result_value,
            device_name: device_name,
            time_entered: result_params[:result_date],
            unit: result_params[:unit],
            **range_attributes(result_params)
          )
          result_sync_tracker(order.tracking_number, lab_test_id)
        end
      end
      synced
    end

    def self.add_test_to_order(order, params)
      test_type = TestType.find_by(nlims_code: params.dig(:test_type, :nlims_code))
      return [false, 'test type not found'] unless test_type.present?

      return [true, 'test already exists for order'] if Test.exists?(specimen_id: order.id, test_type_id: test_type.id)

      patient_id = order.tests.first&.patient_id
      return [false, 'patient not associated with order'] unless patient_id.present?

      # Get created_by from pending status in status_trail
      pending_status = params[:status_trail]&.find { |trail| trail[:status] == 'pending' }
      created_by = if pending_status
                     "#{pending_status[:updated_by]['first_name']} #{pending_status[:updated_by]['last_name']}"
                   else
                     order.tests.first&.created_by || 'system'
                   end

      ActiveRecord::Base.transaction do
        new_test = Test.create!(
          specimen_id: order.id,
          test_type_id: test_type.id,
          patient_id: patient_id,
          created_by: created_by,
          panel_id: nil,
          time_created: Time.now,
          test_status_id: TestStatus.get_test_status_id('drawn')
        )

        # Track test addition for syncing to master NLIMS
        track_added_test(order.tracking_number, new_test.id)
        # ...and into the MaHIS patient CouchDB doc (MaHIS's LIMS pull worker
        # adds it to MySQL)
        track_added_test_for_mahis_couchdb(order, new_test.id)

        [true, 'test added successfully']
      end
    end

    def self.result_already_available?(test_id, measure_id, value)
      test_result = TestResult.find_by(test_id:, measure_id:)
      return false if test_result.blank?

      test_result&.result == value
    end

    def self.result_sync_tracker(tracking_number, test_id, force_create: false)
      if !Config.local_nlims? && !Config.same_source?(tracking_number) && Config.host_valid?(tracking_number) && !ResultSyncTracker.exists?(
        tracking_number:, test_id:, app: 'nlims'
      )
        ResultSyncTracker.create(tracking_number:, test_id:, app: 'nlims')
      end
      return unless Config.local_nlims?

      if (Config.master_update_source?(tracking_number) || !Config.same_source?(tracking_number)) && !ResultSyncTracker.exists?(
        tracking_number:, test_id:, app: 'emr'
      )
        ResultSyncTracker.create(tracking_number:, test_id:, app: 'emr')
      end
      return if Config.master_update_source?(tracking_number)

      results_exists = ResultSyncTracker.exists?(tracking_number:, test_id:, app: 'nlims')
      return if results_exists && !force_create

      # Create a new ResultSyncTracker record
      ResultSyncTracker.create(tracking_number:, test_id:, app: 'nlims')
    end

    def self.track_added_test(tracking_number, test_id)
      return unless Config.local_nlims?
      return if Config.master_update_source?(tracking_number)
      return if Config.same_source?(tracking_number)
      return if AddedTestSyncTracker.exists?(tracking_number:, test_id:, app: 'nlims')

      AddedTestSyncTracker.create(tracking_number:, test_id:, app: 'nlims')
    end

    # Offline MaHIS devices only see what is in CouchDB, so a test the lab added
    # to an order that came from there is written into the patient doc too.
    def self.track_added_test_for_mahis_couchdb(order, test_id)
      tracking_number = order.tracking_number
      return unless Config.local_nlims?
      return unless MahisCouchdb::ResultWriterService.mahis_couchdb_order?(order)
      return if AddedTestSyncTracker.exists?(tracking_number:, test_id:, app: 'emr')

      AddedTestSyncTracker.create(tracking_number:, test_id:, app: 'emr')
    end

    def self.validate_test_update_params(order, params)
      return [false, 'test status not provided'] if params[:test_status].blank?
      return [false, 'test type not provided'] if params.dig(:test_type, :nlims_code).blank?
      return [false, 'time updated not provided'] if params[:time_updated].blank?

      lab_test = Test.joins(:test_type)
                     .where(
                       specimen_id: order.id,
                       test_types: { nlims_code: params.dig(:test_type, :nlims_code) }
                     ).first
      return [false, 'order with such test not available'] unless lab_test

      test_status = TestStatus.find_by(name: params[:test_status])
      unless test_status
        return [false,
                "test status provided, not within scope of tests statuses available:#{TestStatus.all.pluck(:name)}"]
      end

      state, error_message = OrderManagement::OrdersService.validate_time_updated(params[:time_updated], order)
      unless state
        failed_test_update = FailedTestUpdate.find_or_create_by(tracking_number: order.tracking_number,
                                                                test_name: params.dig(:test_type, :name), failed_step_status: test_status&.name)
        failed_test_update.update(error_message: error_message, time_from_source: params[:time_updated])
        return [false, error_message]
      end

      [order, lab_test, test_status]
    end

    def self.acknowledge_test_results_receipt(order, params)
      recipient_type = TestResultRecepientType.find_by(name: params[:recipient_type])
      unless recipient_type.present?
        return [false,
                "recipient type not found - available types are #{TestResultRecepientType.all.pluck(:name)}"]
      end

      test_type = TestType.find_by(nlims_code: params.dig(:test_type, :nlims_code))
      return [false, 'test type not found in nlims'] unless test_type.present?

      lab_test = Test.find_by(specimen_id: order.id, test_type_id: test_type.id)
      return [false, 'test not found for order'] unless lab_test.present?

      return [false, 'date acknowledged not provided'] if params[:date_acknowledged].blank?

      electronically_acknowledged = TestResultRecepientType.find_by(id: lab_test.test_result_receipent_types)&.name == 'test_results_delivered_to_site_electronically'
      if electronically_acknowledged && lab_test.result_given == true
        return [true, 'test result already acknowledged electronically at facility']
      end

      ActiveRecord::Base.transaction do
        lab_test.test_result_receipent_types = recipient_type.id
        lab_test.result_given = true
        lab_test.date_result_given = params[:date_acknowledged]
        lab_test.save!

        ack = ResultsAcknwoledge.find_by(
          tracking_number: order.tracking_number,
          test_id: lab_test.id,
          acknwoledged_by: params[:acknowledged_by]
        )
        if Config.local_nlims? && ack.nil?
          ResultsAcknwoledge.create!(
            tracking_number: order.tracking_number,
            test_id: lab_test.id,
            acknwoledged_at: Time.new.strftime('%Y%m%d%H%M%S'),
            result_date: params[:date_acknowledged],
            acknwoledged_by: params[:acknowledged_by],
            acknwoledged_to_nlims: false,
            acknowledgment_level: recipient_type.id
          )
        end
        [true, 'test result acknowledged successfully']
      end
    end
  end
end
