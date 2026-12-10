# frozen_string_literal: true

#  OrderService module
module OrderService
  def self.create_order(params, tracking_number)
    ActiveRecord::Base.transaction do
      params[:tests].each do |tst|
        tst = NameMapping.actual_name_of(tst)
        tst =  check_test_name(tst)
        return [false, 'test name not available in nlims'] if tst == false
      end
      if !tests_allowed?(params[:tests].map { |tst| NameMapping.actual_name_of(tst) }) && !Config.local_nlims?
        return [false, 'test name not allowed for v1 endpoint, use v2 endpoint']
      end
      params[:sample_type] = NameMapping.actual_name_of(params[:sample_type])
      spc = SpecimenType.find_by(name: params[:sample_type]) || SpecimenType.find_by(preferred_name: params[:sample_type])
      return [false, 'specimen type not available in nlims'] if spc.blank?

      spc = SpecimenStatus.find_by(name: params[:sample_status])
      return [false, 'specimen status not available in nlims'] if spc.blank?

      npid = params[:national_patient_id]
      patient_obj = Patient.where(patient_number: npid)
      patient_obj = patient_obj.first unless patient_obj.blank?
      if patient_obj.blank?
        patient_obj = patient_obj.create(
          patient_number: npid,
          name: "#{params[:first_name]} #{params[:last_name]}",
          email: '',
          dob: params[:date_of_birth],
          gender: params[:gender],
          phone_number: params[:phone_number],
          address: '',
          external_patient_number: ''
        )
      else
        patient_obj.dob = params[:date_of_birth]
        patient_obj.update(name: "#{params[:first_name]} #{params[:last_name]}")
        patient_obj.save
      end
      time = params[:date_sample_drawn].blank? ? Date.today : params[:date_sample_drawn]

      sample_type_id = SpecimenType.get_specimen_type_id(params[:sample_type])
      params[:sample_status] = 'specimen_accepted' if params[:sample_status] == 'specimen-accepted'
      params[:sample_status] = 'specimen_accepted' if params[:status] == 'specimen-accepted'
      sample_status_id = SpecimenStatus.get_specimen_status_id(params[:sample_status])
      order_ward = Ward.get_ward_id(NameMapping.actual_name_of(params[:order_location]))
      sp_obj = Speciman.create(
        tracking_number:,
        specimen_type_id: sample_type_id,
        specimen_status_id: sample_status_id,
        couch_id: params[:couch_id] || SecureRandom.uuid,
        ward_id: order_ward,
        priority: params[:sample_priority],
        drawn_by_id: params[:who_order_test_id],
        drawn_by_name: "#{params[:who_order_test_first_name]} #{params[:who_order_test_last_name]}",
        drawn_by_phone_number: params[:who_order_test_phone_number],
        target_lab: params[:target_lab],
        art_start_date: params[:art_start_date],
        sending_facility: params[:health_facility_name],
        requested_by: params[:requesting_clinician],
        district: params[:district],
        date_created: time,
        arv_number: params[:arv_number] || 'N/A',
        art_regimen: params[:art_regimen] || 'N/A'
      )
      res = Visit.create(
        patient_id: npid,
        visit_type_id: '',
        ward_id: order_ward
      )
      params[:tests].each do |tst|
        tst = NameMapping.actual_name_of(tst)
        tst = check_test_name(tst)
        status = check_test(tst)
        if status == false
          rst = TestType.get_test_type_id(tst)
          rst2 = TestStatus.get_test_status_id('drawn')
          Test.create(
            specimen_id: sp_obj.id,
            test_type_id: rst,
            patient_id: patient_obj.id,
            created_by: "#{params[:who_order_test_first_name]} #{params[:who_order_test_last_name]}",
            panel_id: '',
            time_created: time,
            test_status_id: rst2
          )
        else
          pa_id = PanelType.where(name: tst)&.first || PanelType.where(preferred_name: tst)&.first
          res = TestType.find_by_sql("SELECT test_types.id FROM test_types INNER JOIN panels
                                                            ON panels.test_type_id = test_types.id
                                                            INNER JOIN panel_types ON panel_types.id = panels.panel_type_id
                                                            WHERE panel_types.id ='#{pa_id.id}'")
          res.each do |tt|
            rst2 = TestStatus.get_test_status_id('drawn')
            Test.create(
              specimen_id: sp_obj.id,
              test_type_id: tt.id,
              patient_id: patient_obj.id,
              created_by: "#{params[:who_order_test_first_name]} #{params[:who_order_test_last_name]}",
              panel_id: '',
              time_created: time,
              test_status_id: rst2
            )
          end
        end
      end
    end

    [true, tracking_number]
  end

  def self.v1_allowed_tests
    ['HIV Viral Load', 'Viral Load', 'Early Infant Diagnosis']
  end

  def self.tests_allowed?(tests)
    tests.all? { |test| v1_allowed_tests.map(&:downcase).include?(test.downcase) }
  end

  def self.check_order(tracking_number)
    Speciman.where(tracking_number:).exists?
  end

  def self.query_order_by_tracking_number_v2(tracking_number, test_name, couch_id)
    test_name = NameMapping.actual_name_of(test_name)
    couch_id_condition = couch_id.blank? ? '' : "AND specimen.couch_id='#{couch_id}'"
    res = Speciman.find_by_sql("SELECT specimen_types.name AS sample_type, specimen_statuses.name AS specimen_status,
                        wards.name AS order_location, specimen.date_created AS date_created, specimen.priority AS priority,
                        specimen.drawn_by_id AS drawer_id, specimen.drawn_by_name AS drawer_name,
                        specimen.drawn_by_phone_number AS drawe_number, specimen.target_lab AS target_lab,
                        specimen.sending_facility AS health_facility, specimen.requested_by AS requested_by,
                        specimen.date_created AS date_drawn,
                        patients.patient_number AS pat_id, patients.name AS pat_name,
                        patients.dob AS dob, patients.gender AS sex,
                        art_regimen AS art_regi, arv_number AS arv_number,
                        art_start_date AS art_start_date
                        FROM specimen INNER JOIN specimen_statuses ON specimen_statuses.id = specimen.specimen_status_id
                        LEFT JOIN specimen_types ON specimen_types.id = specimen.specimen_type_id
                        INNER JOIN tests ON tests.specimen_id = specimen.id
                        INNER JOIN patients ON patients.id = tests.patient_id
                        LEFT JOIN wards ON specimen.ward_id = wards.id
                        WHERE specimen.tracking_number ='#{tracking_number}' #{couch_id_condition}")
    tsts = {}
    result_status = false
    result_measures = {}
    result_val = {}
    if !res.empty?
      site_code_number = get_site_code_number(tracking_number)
      res = res[0]
      tst = Test.find_by_sql("SELECT test_types.name AS test_name, test_types.preferred_name, test_statuses.name AS test_status,
                              tests.id  AS test_id
                              FROM tests
                              INNER JOIN specimen ON specimen.id = tests.specimen_id
                              INNER JOIN test_types ON test_types.id = tests.test_type_id
                              INNER JOIN test_statuses ON test_statuses.id = tests.test_status_id
                              WHERE specimen.tracking_number ='#{tracking_number}' AND (test_types.name='#{test_name}' OR test_types.preferred_name='#{test_name}')")
      unless tst.empty?
        tst.each do |t|
          updater_trailer = {}
          trail = TestStatusTrail.find_by_sql("SELECT test_statuses.name AS test_status,test_status_trails.time_updated,test_status_trails.who_updated_name,
							test_status_trails.who_updated_id FROM test_status_trails
							 INNER JOIN test_statuses ON test_status_trails.test_status_id = test_statuses.id
							WHERE test_id='#{t.test_id}' order by test_status_trails.id desc limit 1")
          unless trail.blank?
            updater_trailer = {
              "updater_name": trail[0]['who_updated_name'],
              "updater_id": trail[0]['who_updated_id'],
              "time_updated": trail[0]['time_updated'],
              "status": trail[0]['test_status']
            }
          end
          tsts[t.preferred_name] = { "status": t['test_status'], "update_details": updater_trailer } if t.test_name&.downcase == 'hiv viral load'
          tsts[t.test_name] = { "status": t['test_status'], "update_details": updater_trailer } unless t.test_name&.downcase == 'hiv viral load'
          result_got = TestResult.find_by_sql("SELECT * FROM test_results WHERE test_id='#{t.test_id}'")
          next if result_got.blank?

          result_got.each do |reslt|
            result_value = reslt['result']
            result_measure = Measure.find_by(id: reslt['measure_id'])['name']
            result_measures[result_measure] =
              { 'result': result_value, 'result_date': reslt['time_entered'] }
          end
          result_val[t.preferred_name] = result_measures if t.test_name&.downcase == 'hiv viral load'
          result_val[t.test_name] = result_measures unless t.test_name&.downcase == 'hiv viral load'
          result_measures = {}
          result_status = true
        end
      end
      arv_number = ''
      arv_number = res.arv_number.split('-') unless res.arv_number.blank?
      arv_number = arv_number[arv_number.length - 1] unless arv_number.blank?
      if result_status == true
        {
          gen_details: {
            sample_type: res.sample_type,
            specimen_status: res.specimen_status,
            order_location: res.order_location,
            date_created: res.date_created,
            priority: res.priority,
            art_regimen: res.art_regi,
            arv_number:,
            site_code_number:,
            art_start_date: res.art_start_date,
            sample_created_by: {
              id: res.drawe_number,
              name: res.drawer_name,
              phone: res.drawe_number
            },
            patient: {
              id: res.pat_id,
              name: res.pat_name,
              gender: res.sex,
              dob: res.dob
            },
            receiving_lab: res.target_lab,
            sending_lab: res.health_facility,
            sending_lab_code: site_code_number,
            requested_by: res.requested_by,
            tracking_number:,
            results: result_val
          },
          tests: tsts

        }
      else
        {
          gen_details: {
            sample_type: res.sample_type,
            specimen_status: res.specimen_status,
            order_location: res.order_location,
            date_created: res.date_created,
            priority: res.priority,
            art_regimen: res.art_regi,
            arv_number:,
            site_code_number:,
            art_start_date: res.art_start_date,
            sample_created_by: {
              id: res.drawe_number,
              name: res.drawer_name,
              phone: res.drawe_number
            },
            patient: {
              id: res.pat_id,
              name: res.pat_name,
              gender: res.sex,
              dob: res.dob
            },
            receiving_lab: res.target_lab,
            sending_lab: res.health_facility,
            sending_lab_code: site_code_number,
            requested_by: res.requested_by,
            tracking_number:
          },
          tests: tsts
        }
      end
    else
      false
    end
  end

  def self.get_site_code_number(site_code_alpha)
    site_code_number = ''
    return site_code_number if site_code_alpha.blank?

    site_code_number = site_code_number_by_facility(site_code_alpha)
    return site_code_number if site_code_number.present?

    if site_code_alpha[0..0].upcase == 'L' || site_code_alpha[0..0] == '0'
      site_code_number = site_code_number_by_facility(site_code_alpha)
    else
      match = site_code_alpha[/^[A-Za-z]+/]
      code_alpha = match && match.upcase.start_with?('X') ? match[1..-1] : match
      site_code_number = Site.find_by(site_code: code_alpha)&.site_code_number
      site_code_number ||= site_code_number_by_facility(site_code_alpha)
      site_code_number = site_code_number_by_facility(site_code_alpha) if code_alpha == 'KCH'
    end
    site_code_number
  end

  def self.site_code_number_by_facility(tracking_number)
    sending_facility = Speciman.find_by(tracking_number:)&.sending_facility
    Site.find_by(name: sending_facility)&.site_code_number || ''
  end

  def self.check_test_name(test_name)
    test_type = TestType.find_by(name: test_name) || TestType.find_by(preferred_name: test_name)
    return test_type.name if test_type.present?

    FailedTestType.find_or_create_by(test_type: test_name, reason: 'Test Type not avail in NLIMS')
    false
  end

  def self.get_order_by_tracking_number_sql(tracking_number, arv_number)
    arv_number = arv_number&.to_s&.split('-')&.last
    order = if arv_number.present?
              Speciman.where(tracking_number:).where("arv_number LIKE '%#{arv_number}%'").first
            else
              Speciman.find_by(tracking_number:)
            end
    order || false
  end

  def self.query_results_by_npid(npid)
    ord = Speciman.find_by_sql("SELECT specimen.id AS trc, specimen.tracking_number AS track,
																specimen_types.name AS spec_name FROM specimen
																INNER JOIN specimen_types ON specimen_types.id = specimen.specimen_type_id
																INNER JOIN tests ON tests.specimen_id = specimen.id
																INNER JOIN patients ON patients.id = tests.patient_id
																WHERE patients.patient_number='#{npid}'")
    info = {}
    if !ord.empty?
      checker = false
      ord.each do |ord_lo|
        r = Test.find_by_sql("SELECT test_types.name AS tst_type, tests.id AS tst_id FROM test_types
															INNER JOIN tests ON test_types.id = tests.test_type_id
															INNER JOIN specimen ON specimen.id = tests.specimen_id
															WHERE specimen.id ='#{ord_lo.trc}'")
        unless r.empty?
          test_re = {}
          r.each do |te|
            res = Speciman.find_by_sql("SELECT measures.name AS measure_name, test_results.result AS result,
																				tests.id AS tstt_id
																				FROM specimen INNER JOIN tests ON tests.specimen_id = specimen.id
																				INNER JOIN test_results ON test_results.test_id = tests.id
																				INNER JOIN measures ON measures.id = test_results.measure_id
																				WHERE specimen.id  = '#{ord_lo.trc}' AND
																				test_results.test_id ='#{te.tst_id}'")
            results = {}
            if !res.empty?
              res.each do |re|
                results[re.measure_name] = re.result
              end
              ts_name_ = TestStatusTrail.find_by_sql("SELECT max(test_status_trails.created_at),
																									test_statuses.name AS st_name
																									FROM test_statuses
																									INNER JOIN test_status_trails
																									ON test_status_trails.test_status_id =
																									test_statuses.id
																									INNER JOIN tests ON tests.id =
																									test_status_trails.test_id
																									WHERE tests.id='#{te.tst_id}' GROUP BY test_statuses.name
																									")
              ts_name_ = ts_name_[0].st_name
              test_re[te.tst_type] = {
                'test_result': results,
                'test_status': ts_name_
              }
              checker = true
            else
              test_re[te.tst_type] = {}
            end
          end

        end
        info[ord_lo.track] = {
          'sample_type': ord_lo.spec_name,
          'tests': test_re
        }
      end
      if checker == true
        info
      else
        checker
      end
    else
      false
    end
  end

  def self.query_results_by_tracking_number(tracking_number)
    r = Test.find_by_sql("SELECT test_types.name AS tst_type, tests.id AS tst_id FROM test_types
													INNER JOIN tests ON test_types.id = tests.test_type_id
													INNER JOIN specimen ON specimen.id = tests.specimen_id
													WHERE specimen.tracking_number ='#{tracking_number}'")
    checker = false
    r_date = ''
    if !r.empty?
      test_re = {}
      r.each do |te|
        res = Speciman.find_by_sql("SELECT measures.name AS measure_name, test_results.result AS result,
																		test_results.time_entered AS time_entered
																		FROM specimen INNER JOIN tests ON tests.specimen_id = specimen.id
																		INNER JOIN test_results ON test_results.test_id = tests.id
																		INNER JOIN measures ON measures.id = test_results.measure_id
																		WHERE specimen.tracking_number  = '#{tracking_number}' AND
																		test_results.test_id ='#{te.tst_id}'")
        results = {}
        if res.length > 0
          res.each do |re|
            results[re.measure_name] = re.result
            r_date = re.time_entered
          end
          results['result_date'] = begin
            r_date.to_date
          rescue StandardError
            nil
          end
          test_re[te.tst_type] = results
          checker = true
        else
          test_re[te.tst_type] = {}
        end
      end
      if checker == true
        test_re
      else
        checker
      end
    else
      false
    end
  end

  def self.retrieve_undispatched_samples(facilities)
    master_facility = {}
    return [true, master_facility] if facilities.blank?

    ActiveRecord::Base.connection.execute(
      "SET SESSION sql_mode = 'STRICT_TRANS_TABLES,NO_ENGINE_SUBSTITUTION'"
    )

    site_rows = Site.find_by_sql(
      ["SELECT id, name AS site_name, district FROM sites WHERE id IN (?)", facilities]
    )
    site_by_facility_id = site_rows.index_by { |s| s.id.to_s }

    valid_facilities = facilities.select { |f| site_by_facility_id.key?(f.to_s) }
    return [true, master_facility] if valid_facilities.empty?

    site_names = site_by_facility_id.values.map(&:site_name).uniq

    cutoff_date = 6.months.ago.beginning_of_day

    specimen_rows = Speciman.find_by_sql(
      ["SELECT specimen.tracking_number AS tracking_number,
              specimen_types.name AS sample_type, specimen_types.preferred_name AS sample_type_preferred_name,
              specimen_statuses.name AS specimen_status,
              wards.name AS order_location, specimen.date_created AS date_created,
              specimen.priority AS priority,
              specimen.drawn_by_id AS drawer_id, specimen.drawn_by_name AS drawer_name,
              specimen.drawn_by_phone_number AS drawe_number, specimen.target_lab AS target_lab,
              specimen.sending_facility AS health_facility, specimen.requested_by AS requested_by,
              specimen.date_created AS date_drawn,
              patients.patient_number AS pat_id, patients.name AS pat_name,
              patients.dob AS dob, patients.gender AS sex,
              specimen.arv_number AS arv_number
        FROM specimen
        INNER JOIN specimen_statuses ON specimen_statuses.id = specimen.specimen_status_id
        LEFT JOIN specimen_types ON specimen_types.id = specimen.specimen_type_id
        INNER JOIN tests ON tests.specimen_id = specimen.id
        INNER JOIN patients ON patients.id = tests.patient_id
        LEFT JOIN wards ON specimen.ward_id = wards.id
        WHERE specimen.sending_facility IN (?)
        AND specimen.date_created >= ?
        AND specimen.tracking_number NOT IN (SELECT tracking_number FROM specimen_dispatches)
        GROUP BY specimen.id ORDER BY specimen.id DESC", site_names, cutoff_date]
    )

    specimens_by_site_name = Hash.new { |h, k| h[k] = [] }
    specimen_rows.each do |row|
      list = specimens_by_site_name[row.health_facility]
      list << row if list.size < 500
    end

    tracking_numbers = specimen_rows.map(&:tracking_number).uniq
    tests_by_tracking_number = Hash.new { |h, k| h[k] = [] }
    if tracking_numbers.any?
      Test.find_by_sql(
        ["SELECT specimen.tracking_number AS tracking_number,
                test_types.name AS test_name, test_types.preferred_name, test_statuses.name AS test_status
          FROM tests
          INNER JOIN specimen ON specimen.id = tests.specimen_id
          INNER JOIN test_types ON test_types.id = tests.test_type_id
          INNER JOIN test_statuses ON test_statuses.id = tests.test_status_id
          WHERE specimen.tracking_number IN (?)", tracking_numbers]
      ).each { |t| tests_by_tracking_number[t.tracking_number] << t }
    end

    valid_facilities.each do |facility|
      site = site_by_facility_id[facility.to_s]
      rows = specimens_by_site_name[site.site_name] || []

      facility_samples = rows.map do |ress|
        tsts = {}
        tests_by_tracking_number[ress.tracking_number].each do |t|
          tsts[t.preferred_name] = t['test_status'] if t.test_name&.downcase == 'hiv viral load'
          tsts[t.test_name] = t['test_status'] unless t.test_name&.downcase == 'hiv viral load'
        end

        {
          tracking_number: ress.tracking_number,
          sample_type: ress.sample_type == "Venous Whole Blood" ? ress.sample_type_preferred_name : ress.sample_type,
          specimen_status: ress.specimen_status,
          order_location: ress.order_location,
          date_created: ress.date_created,
          priority: ress.priority,
          receiving_lab: ress.target_lab,
          sending_lab: ress.health_facility,
          requested_by: ress.requested_by,
          sample_created_by: {
            id: ress.drawe_number,
            name: ress.drawer_name,
            phone: ress.drawe_number
          },
          patient: {
            id: ress.pat_id,
            name: ress.pat_name,
            gender: ress.sex,
            dob: ress.dob,
            arv_number: ress.arv_number,
            site_code_number: get_site_code_number(ress.tracking_number)
          },
          tests: tsts
        }
      end

      master_facility[facility.to_s] = facility_samples
    end

    [true, master_facility]
  end

  def self.retrieve_samples(date, date_from, region)
    orders = Speciman.find_by_sql("SELECT specimen_types.name AS sample_type, specimen_types.preferred_name AS sample_type_preferred_name, specimen_statuses.name AS specimen_status,
                  specimen.tracking_number AS tracking_number,
                  wards.name AS order_location, specimen.date_created AS date_created, specimen.priority AS priority,
                  specimen.drawn_by_id AS drawer_id, specimen.drawn_by_name AS drawer_name,
                  specimen.drawn_by_phone_number AS drawe_number, specimen.target_lab AS target_lab,
                  specimen.sending_facility AS health_facility, specimen.requested_by AS requested_by,
                  specimen.date_created AS date_drawn,
                  patients.patient_number AS pat_id, patients.name AS pat_name,
                  patients.dob AS dob, patients.gender AS sex,
                  art_regimen AS art_regi, arv_number AS arv_number,
                  art_start_date AS art_start_date,
                  sites.site_code_number AS site_code_number
                  FROM specimen INNER JOIN specimen_statuses ON specimen_statuses.id = specimen.specimen_status_id
                  LEFT JOIN specimen_types ON specimen_types.id = specimen.specimen_type_id
                  INNER JOIN tests ON tests.specimen_id = specimen.id
                  INNER JOIN patients ON patients.id = tests.patient_id
                  LEFT JOIN wards ON specimen.ward_id = wards.id
                  INNER JOIN test_types ON test_types.id = tests.test_type_id
                  INNER JOIN sites ON sites.name = specimen.sending_facility
            WHERE (DATE(specimen.created_at) BETWEEN '#{date_from}' AND '#{date}')
            AND ((test_types.name ='HIV Viral Load' OR test_types.preferred_name ='Viral Load') AND sites.region='#{region}') ORDER BY specimen.id DESC limit 35000")
    tsts = {}
    data = []
    counter = 0
    if orders.length > 0
      orders.each do |res|
        tracking_number = res.tracking_number
        # site_code_number = get_site_code_number(tracking_number)
        tst = Test.find_by_sql("SELECT test_types.name AS test_name, test_types.preferred_name, test_statuses.name AS test_status
                                                FROM tests
                                                INNER JOIN specimen ON specimen.id = tests.specimen_id
                                                INNER JOIN test_types ON test_types.id = tests.test_type_id
                                                INNER JOIN test_statuses ON test_statuses.id = tests.test_status_id
                                                WHERE specimen.tracking_number ='#{tracking_number}'")
        if tst.length > 0
          tst.each do |t|
            tsts[t.preferred_name] = t['test_status'] if t.test_name&.downcase == 'hiv viral load'
            tsts[t.test_name] = t['test_status'] unless t.test_name&.downcase == 'hiv viral load'
          end
        end
        patient_name = res.pat_name.gsub("'", ' ')
        drawer_name = res.drawer_name.gsub("'", ' ')
        arv_number = res.arv_number
        if arv_number.present?
          arv_number = arv_number.split('-')
          arv_number = arv_number[arv_number.length - 1]
        end
        next if tracking_number[0..4] == 'XCHSU'

        data[counter] = { sample_type: res.sample_type == "Venous Whole Blood" ? res.sample_type_preferred_name : res.sample_type,
                          tracking_number:,
                          specimen_status: res.specimen_status,
                          order_location: res.order_location,
                          date_created: res.date_created,
                          priority: res.priority,
                          art_regimen: res.art_regi,
                          arv_number:,
                          site_code_number: res.site_code_number.present? ? res.site_code_number : '',
                          art_start_date: res.art_start_date,
                          sample_created_by: {
                            id: res.drawe_number,
                            name: drawer_name,
                            phone: res.drawe_number
                          },
                          patient: {
                            id: res.pat_id,
                            name: patient_name,
                            gender: res.sex,
                            dob: res.dob
                          },
                          receiving_lab: res.target_lab,
                          sending_lab: res.health_facility,
                          sending_lab_code: res.site_code_number.present? ? res.site_code_number : '',
                          requested_by: res.requested_by,
                          tests: tsts }
        counter += 1
      end
      counter = 0
      data
    else
      false
    end
  end

  def self.dispatch_sample(tracking_n, dispatcher, date_dispatched, dispatcher_type_id, delivery_location = 'pickup')
    tracking_number = tracking_n.strip
    return true if check_if_dispatched(tracking_number, dispatcher_type_id)

    tracking_number = tracking_number.encode('UTF-8', 'ISO-8859-1')
    SpecimenDispatch.find_or_create_by(tracking_number:, dispatcher_type_id:)
                    .update(dispatcher:, date_dispatched:, delivery_location:)
    true
  end

  def self.check_if_dispatched(tracking_number, dispatcher_type_id)
    tracking_number = tracking_number.encode('UTF-8', 'ISO-8859-1')
    SpecimenDispatch.find_by(tracking_number:, dispatcher_type_id:).present?
  end

  def self.request_order(params, tracking_number)
    ActiveRecord::Base.transaction do
      npid = params[:national_patient_id]
      patient_obj = Patient.where(patient_number: npid)
      patient_obj = patient_obj.first unless patient_obj.blank?
      if patient_obj.blank?
        patient_obj = patient_obj.create(
          patient_number: npid,
          name: "#{params[:first_name]} #{params[:last_name]}",
          email: '',
          dob: params[:date_of_birth],
          gender: params[:gender],
          phone_number: params[:phone_number],
          address: '',
          external_patient_number: ''
        )

      else
        patient_obj.dob = params[:date_of_birth]
        patient_obj.name = "#{params[:first_name]} #{params[:last_name]}"
        patient_obj.save
      end
      time = params[:date_sample_drawn].blank? ? Date.today : params[:date_sample_drawn]
      sample_status_id = SpecimenStatus.get_specimen_status_id('specimen_not_collected')
      sp_obj = Speciman.create(
        tracking_number:,
        specimen_type_id: 0,
        specimen_status_id: sample_status_id,
        couch_id: SecureRandom.uuid,
        ward_id: Ward.get_ward_id(params[:order_location]),
        priority: params[:sample_priority],
        drawn_by_id: params[:who_order_test_id],
        drawn_by_name: "#{params[:who_order_test_first_name]} #{params[:who_order_test_last_name]}",
        drawn_by_phone_number: params[:who_order_test_phone_number],
        target_lab: params[:target_lab],
        art_start_date: params[:art_start_date] || '',
        sending_facility: params[:health_facility_name],
        requested_by: params[:requesting_clinician],
        district: params[:district],
        date_created: time,
        arv_number: params[:arv_number] || 'N/A',
        art_regimen: params[:art_regimen] || 'N/A'
      )
      res = Visit.create(
        patient_id: npid,
        visit_type_id: '',
        ward_id: Ward.get_ward_id(params[:order_location])
      )
      params[:tests].each do |tst|
        tst = NameMapping.actual_name_of(tst)
        status = check_test(tst)
        if status == false
          rst = TestType.get_test_type_id(tst)
          rst2 = TestStatus.get_test_status_id('drawn')
          Test.create(
            specimen_id: sp_obj.id,
            test_type_id: rst,
            patient_id: patient_obj.id,
            created_by: "#{params[:who_order_test_first_name]} #{params[:who_order_test_last_name]}",
            panel_id: '',
            time_created: time,
            test_status_id: rst2
          )
        else
          pa_id = PanelType.where(name: tst).first
          res = TestType.find_by_sql("SELECT test_types.id FROM test_types INNER JOIN panels
																			ON panels.test_type_id = test_types.id
																			INNER JOIN panel_types ON panel_types.id = panels.panel_type_id
																			WHERE panel_types.id ='#{pa_id.id}'")
          res.each do |tt|
            rst2 = TestStatus.get_test_status_id('drawn')
            Test.create(
              specimen_id: sp_obj.id,
              test_type_id: tt.id,
              patient_id: patient_obj.id,
              created_by: "#{params[:who_order_test_first_name]} #{params[:who_order_test_last_name]}",
              panel_id: '',
              time_created: time,
              test_status_id: rst2
            )
          end
        end
      end
    end
    sp = Speciman.find_by(tracking_number:)
    [true, tracking_number, sp&.couch_id]
  end

  def self.confirm_order_request(params)
    order = Speciman.find_by(tracking_number: params['tracking_number'])
    specimen_type = SpecimenType.find_by(name: params['specimen_type'])
    order.update(
      specimen_type_id: specimen_type.id,
      specimen_status_id: SpecimenStatus.get_specimen_status_id('specimen_collected'),
      target_lab: params['target_lab']
    )
  end

  def self.query_requested_order_by_npid(npid)
    r = Speciman.find_by_sql("SELECT distinct(specimen.id) FROM specimen
															INNER JOIN tests ON specimen.id = tests.specimen_id
															INNER JOIN patients ON patients.id = tests.patient_id
															WHERE patients.patient_number = '#{npid}'")
    if !r.empty?
      counter = 0
      details = []
      det = {}
      checker = []
      tste = []
      r.each do |data|
        tra_num = data['id']
        next if checker.include?(tra_num)

        da = Speciman.find_by_sql("SELECT * FROM specimen WHERE id='#{tra_num}'")
        checker.push(tra_num)
        tst = Test.find_by_sql("SELECT * FROM tests
																INNER JOIN test_types ON tests.test_type_id = test_types.id
																WHERE tests.specimen_id='#{data['id']}'")
        unless tst.empty?
          tst.each do |t_name|
            tste.push(t_name['name'])
          end
        end
        set_specimen_type_id = da[0]['specimen_type_id'].to_i
        set_specimen_type_id = 'not-assigned' if set_specimen_type_id.zero?
        begin
          if set_specimen_type_id != 'not-assigned' && !set_specimen_type_id.blank?
            spc_type = SpecimenType.find_by_sql("SELECT name FROM specimen_types
																								WHERE id ='#{set_specimen_type_id}'")[0]['name']
          end
          spc_type = 'not-assigned' if set_specimen_type_id == 'not-assigned' || set_specimen_type_id.blank?
        rescue StandardError
          next
        end
        det = {
          requested_by: da[0]['requested_by'],
          date_created: da[0]['date_created'],
          specimen_type: spc_type,
          tracking_number: da[0]['tracking_number'],
          tests: tste
        }
        details[counter] = det
        det = {}
        tste = []
        counter += 1
      end
      details
    else
      false
    end
  end

  def self.query_order_by_npid(npid)
    res = Speciman.find_by_sql("SELECT specimen_types.name AS spc_type, specimen.tracking_number AS track_number,
		 														specimen.id AS _id,specimen.date_created AS dat_created
																FROM specimen INNER JOIN specimen_types
																ON specimen_types.id = specimen.specimen_type_id")

    counter = 0
    details = []
    det = {}
    tste = []
    got_tsts = false

    if !res.empty?
      res.each do |gde|
        specimen_id = gde['_id']
        tst = Speciman.find_by_sql("SELECT test_types.name AS tst_name FROM test_types
																		INNER JOIN tests ON tests.test_type_id = test_types.id
																		INNER JOIN specimen  ON specimen.id = tests.specimen_id
																		INNER JOIN patients ON patients.id = tests.patient_id
																		WHERE tests.specimen_id ='#{specimen_id}' AND patients.patient_number ='#{npid}'")
        tst.each do |ty|
          tste.push(ty['tst_name'])
          got_tsts = true
        end
        next unless got_tsts == true

        det = {
          specimen_type: gde['spc_type'],
          tracking_number: gde['track_number'],
          date_created: gde['dat_created'],
          tests: tste
        }
        details[counter] = det
        counter += 1
        tste = []
        got_tsts = false
      end
      counter = 0
      details
    else
      false
    end
  end

  def self.check_test(tst)
    res = PanelType.find_by_sql("SELECT * FROM panel_types WHERE name ='#{tst}'")
    !res.empty?
  end

  def self.check_if_order_updated?(tracking_number, status_id)
    obj = Speciman.find_by(tracking_number:, specimen_status_id: status_id)
    if !obj.blank?
      true
    else
      false
    end
  end

  def self.update_order(params)
    return [false, 'no tracking number'] if params['tracking_number'].blank?

    specimen_status = SpecimenStatus.find_by(name: params['status'])
    return [false, 'wrong parameter for specimen status'] if specimen_status.blank?

    order = Speciman.find_by(tracking_number: params['tracking_number'])
    ActiveRecord::Base.transaction do
      unless params['specimen_type'].blank?
        specimen_type = SpecimenType.find_by(name: params['specimen_type'])
        return [false, 'wrong parameter for specimen type'] if specimen_type.blank?

        order.update!(specimen_type_id: specimen_type.id)
      end
      SpecimenStatusUpdaterService.call(order, specimen_status)
      return [true, ''] if SpecimenStatusTrail.exists?(specimen_id: order.id, specimen_status_id: specimen_status.id)

      who_updated = params['who_updated'].present? ? params['who_updated'] : {}
      SpecimenStatusTrail.create!(
        specimen_id: order.id,
        specimen_status_id: specimen_status.id,
        time_updated: params['time_updated'].blank? ? Time.new.strftime('%Y%m%d%H%M%S') : params['time_updated'],
        who_updated_id: who_updated['id'],
        who_updated_name: "#{who_updated['first_name']} #{who_updated['last_name']}",
        who_updated_phone_number: who_updated['phone_number']
      )
      [true, '']
    end
  end

  def self.query_order_by_tracking_number(tracking_number)
    res = Speciman.find_by_sql("SELECT specimen_types.name AS sample_type, specimen_types.preferred_name AS sample_type_preferred_name, specimen_statuses.name AS specimen_status,
                              wards.name AS order_location, specimen.date_created AS date_created, specimen.priority AS priority,
                              specimen.drawn_by_id AS drawer_id, specimen.drawn_by_name AS drawer_name,
                              specimen.drawn_by_phone_number AS drawe_number, specimen.target_lab AS target_lab,
                              specimen.sending_facility AS health_facility, specimen.requested_by AS requested_by,
                              specimen.date_created AS date_drawn,
                              patients.patient_number AS pat_id, patients.name AS pat_name,
                              patients.dob AS dob, patients.gender AS sex,
                              art_regimen AS art_regi, arv_number AS arv_number,
                              art_start_date AS art_start_date
                              FROM specimen INNER JOIN specimen_statuses ON specimen_statuses.id = specimen.specimen_status_id
                              LEFT JOIN specimen_types ON specimen_types.id = specimen.specimen_type_id
                              INNER JOIN tests ON tests.specimen_id = specimen.id
                              INNER JOIN patients ON patients.id = tests.patient_id
                              LEFT JOIN wards ON specimen.ward_id = wards.id
                              WHERE specimen.tracking_number ='#{tracking_number}' ")
    tsts = {}
    if !res.empty?
      site_code_number = get_site_code_number(tracking_number)
      res = res[0]
      tst = Test.find_by_sql("SELECT test_types.name AS test_name, test_types.preferred_name, test_statuses.name AS test_status
															FROM tests
															INNER JOIN specimen ON specimen.id = tests.specimen_id
															INNER JOIN test_types ON test_types.id = tests.test_type_id
                              INNER JOIN test_statuses ON test_statuses.id = tests.test_status_id
															WHERE specimen.tracking_number ='#{tracking_number}'")
      unless tst.empty?
        tst.each do |t|
          tsts[t.preferred_name] = t['test_status'] if t.test_name&.downcase == 'hiv viral load'
          tsts[t.test_name] = t['test_status'] unless t.test_name&.downcase == 'hiv viral load'
        end
      end
      arv_number = res.arv_number
      if arv_number.present?
        arv_number = arv_number.split('-')
        arv_number = arv_number[arv_number.length - 1]
      end
      {
        gen_details: {
          sample_type: res.sample_type == "Venous Whole Blood" ? res.sample_type_preferred_name : res.sample_type,
          specimen_status: res.specimen_status,
          order_location: res.order_location,
          date_created: res.date_created,
          priority: res.priority,
          art_regimen: res.art_regi,
          arv_number:,
          site_code_number:,
          art_start_date: res.art_start_date,
          sample_created_by: {
            id: res.drawe_number,
            name: res.drawer_name,
            phone: res.drawe_number
          },
          patient: {
            id: res.pat_id,
            name: res.pat_name,
            gender: res.sex,
            dob: res.dob
          },
          receiving_lab: res.target_lab,
          sending_lab: res.health_facility,
          sending_lab_code: site_code_number,
          requested_by: res.requested_by
        },
        tests: tsts
      }
    else
      false
    end
  end

  def self.create_specimen(params)
    sample_status_id = SpecimenStatus.get_specimen_status_id(params[:sample_status][:name]&.gsub('-', '_'))
    order_ward = Ward.get_ward_id(NameMapping.actual_name_of(params[:order_location]))
    order = Speciman.create!(
      couch_id: params[:uuid] || SecureRandom.uuid,
      tracking_number: params[:tracking_number],
      specimen_type_id: SpecimenType.find_by(nlims_code: params.dig(:sample_type, :nlims_code))&.id,
      specimen_status_id: sample_status_id,
      ward_id: order_ward,
      date_created: params[:date_created] || Date.today,
      priority: params[:priority],
      drawn_by_id: params[:drawn_by][:id],
      drawn_by_name: params[:drawn_by][:name],
      drawn_by_phone_number: params[:drawn_by][:phone_number],
      target_lab: params[:target_lab],
      sending_facility: params[:sending_facility],
      district: params[:district],
      requested_by: params[:requested_by],
      art_start_date: params[:art_start_date],
      arv_number: params[:arv_number] || 'N/A',
      art_regimen: params[:art_regimen] || 'N/A',
      clinical_history: params[:clinical_history],
      lab_location: params[:lab_location],
      source_system: params[:source_system]
    )
    if params[:status_trail].present?
      params[:status_trail].each do |trail|
        specimen_status = SpecimenStatus.find_by(name: trail[:status])
        next unless specimen_status.present?
        next if SpecimenStatusTrail.exists?(specimen_id: order.id, specimen_status_id: specimen_status.id)

        SpecimenStatusTrail.create!(
          specimen_id: order.id,
          time_updated: trail[:timestamp],
          specimen_status_id: specimen_status.id,
          who_updated_id: trail[:updated_by]['id'].to_s,
          who_updated_name: "#{trail[:updated_by]['first_name']} #{trail[:updated_by]['last_name']}",
          who_updated_phone_number: trail[:updated_by]['phone_number'].to_s
        )
      end
    end
    order
  end

  def self.create_test(patient, specimen, testype_id, time_created, test_status_id, created_by, panel_id = nil)
    Test.create!(
      specimen_id: specimen.id,
      test_type_id: testype_id,
      patient_id: patient.id,
      created_by: created_by,
      panel_id: panel_id,
      time_created: time_created,
      test_status_id: test_status_id
    )
  end

  def self.create_patient(params)
    npid = params[:national_patient_id]
    name = "#{params[:first_name]} #{params[:last_name]}"
    patient_obj = Patient.find_by(patient_number: npid)
    if patient_obj.present?
      patient_obj.dob = params[:date_of_birth]
      patient_obj.update!(name:)
      patient_obj.save!
    else
      patient_obj = Patient.create!(
        patient_number: npid,
        name:,
        email: params[:email],
        dob: params[:date_of_birth],
        gender: params[:gender],
        phone_number: params[:phone_number],
        address: params[:address],
        external_patient_number: ''
      )
    end
    patient_obj
  end

  def self.create_order_v2(params)
    ActiveRecord::Base.transaction do
      params[:tests].each do |tst|
        test_name = TestType.find_by(nlims_code: tst.dig(:test_type, :nlims_code))
        return [false, "test name not available in nlims for #{tst.dig(:test_type, :nlims_code)}"] unless test_name.present?
      end
      specimen_type = SpecimenType.find_by(nlims_code: params[:order].dig(:sample_type, :nlims_code))
      return [false, "specimen type not available in nlims for #{params[:order].dig(:sample_type, :nlims_code)}"] if specimen_type.blank?

      if params[:order][:sample_status].present?
        specimen_status = SpecimenStatus.find_by(name: params[:order][:sample_status][:name]&.gsub('-', '_'))
        return [false, 'specimen status not available in nlims'] if specimen_status.blank?
      end

      patient = create_patient(params[:patient])
      specimen = create_specimen(params[:order])
      Visit.create(
        patient_id: patient.id,
        visit_type_id: '',
        ward_id: Ward.get_ward_id(NameMapping.actual_name_of(params[:order][:order_location]))
      )
      params[:tests].each do |lab_test|
        time_created = params[:order][:date_created] || Date.today
        test_status_id = TestStatus.get_test_status_id('drawn')
        created_by = params[:order][:drawn_by][:name]
        if PanelType.find_by(name: lab_test.dig(:test_type, :name)).blank?
          create_test(
            patient,
            specimen,
            TestType.find_by(nlims_code: lab_test.dig(:test_type, :nlims_code))&.id,
            time_created,
            test_status_id,
            created_by,
            panel_id = nil
          )
        else
          panel = PanelType.find_by(name: lab_test)
          test_types = panel&.test_types || []
          test_types.each do |test_type|
            create_test(
              patient,
              specimen,
              test_type.id,
              time_created,
              test_status_id,
              created_by,
              panel_id = panel.id
            )
          end
        end
      end
    end
    [true, params[:order][:tracking_number]]
  rescue StandardError => e
    [false, e.message]
  end

  def self.update_tests(params)
    order, lab_test, test_status = validate_test_update_params(params)
    return [false, lab_test] if order == false

    ActiveRecord::Base.transaction do
      params[:status_trail].each do |trail|
        trail_status = TestStatus.find_by(name: trail[:status])
        next unless trail_status.present?
        next if TestStatusTrail.exists?(test_id: lab_test.id, test_status_id: trail_status.id)

        TestStatusTrail.create!(
          test_id: lab_test.id,
          time_updated: trail[:timestamp],
          test_status_id: trail_status.id,
          who_updated_id: trail[:updated_by]['id'].to_s,
          who_updated_name: "#{trail[:updated_by]['first_name']} #{trail[:updated_by]['last_name']}",
          who_updated_phone_number: trail[:updated_by]['phone_number'].to_s
        )
      end
      TestStatusUpdaterService.call(lab_test.id, test_status)
      if params[:test_results].present? && test_status&.id == TestStatus.get_test_status_id('verified')
        TestService.add_test_results(params, lab_test.id)
      end
      [true, 'test updated successfuly']
    rescue StandardError => e
      [false, e.message]
    end
  end

  def self.validate_test_update_params(params)
    return [false, 'tracking number not provided'] if params[:tracking_number].blank?
    return [false, 'test status not provided'] if params[:test_status].blank?
    return [false, 'test type not provided'] if params.dig(:test_type, :nlims_code).blank?
    return [false, 'time updated not provided'] if params[:time_updated].blank?

    order = OrderService.get_order_by_tracking_number_sql(params[:tracking_number], nil)
    return [false, 'order not available'] unless order

    lab_test = Test.find_for_update(specimen_id: order.id, nlims_code: params.dig(:test_type, :nlims_code),
                                    test_uuid: params[:test_uuid])
    return [false, 'order with such test not available'] unless lab_test

    test_status = TestStatus.find_by(name: params[:test_status])
    unless test_status
      return [false, "test status provided, not within scope of tests statuses available:#{TestStatus.all.pluck(:name)}"]
    end

    state, error_message = TestService.validate_time_updated(params[:time_updated], order)
    unless state
      failed_test_update = FailedTestUpdate.find_or_create_by(tracking_number: params[:tracking_number], test_name: params.dig(:test_type, :name), failed_step_status: test_status&.name)
      failed_test_update.update(error_message: error_message, time_from_source: params[:time_updated])
      return [false, error_message]
    end

    [order, lab_test, test_status]
  end

  def self.nlims_local_orders(start_date, end_date, concept, sending_facility: nil)
    start_date = start_date.present? ? start_date.to_date.beginning_of_day : Date.today.beginning_of_day
    end_date = end_date.present? ? end_date.to_date.end_of_day : Date.today.end_of_day
    test_type = concept_test_types(concept)
    if sending_facility.present?
      sp = Speciman.where('date_created >= ? AND date_created <= ? AND sending_facility = ?', start_date, end_date, sending_facility)
    else
      sp = Speciman.where('date_created >= ? AND date_created <= ?', start_date, end_date)
    end
    return sp if test_type.blank?

    tests = Test.where(specimen_id: sp.pluck(:id), test_type_id: test_type&.ids)
                .where.not(test_status_id: TestStatus.get_test_status_id('voided'))
    return Speciman.where(id: tests.pluck(:specimen_id)) if sending_facility.present?

    Speciman.where(id: tests.pluck(:specimen_id))
  end

  def self.concept_test_types(concept)
    TestType.where('name LIKE ?', "%#{TestType.sanitize_sql_like(concept[:name].to_s)}%")
  end

  # Same counting rules as nlims_local_orders(...).count, for many facilities in one query.
  # Returns { sending_facility => count }; facilities without orders are absent.
  def self.nlims_orders_count_by_facility(start_date, end_date, concept, facilities)
    return {} if facilities.blank?

    start_date = start_date.to_date.beginning_of_day
    end_date = end_date.to_date.end_of_day
    scope = Speciman.where(date_created: start_date..end_date, sending_facility: facilities)
    test_type_ids = concept_test_types(concept).ids
    if test_type_ids.any?
      scope = scope.joins(:tests)
                   .where(tests: { test_type_id: test_type_ids })
                   .where.not(tests: { test_status_id: TestStatus.get_test_status_id('voided') })
    end
    scope.group(:sending_facility).distinct.count(:id)
  end

  def self.order_summary_remark(emr_orders, nlims_orders, nlims_chsu: nil)
    if nlims_chsu.present?
      if emr_orders[:remark] == 'URL for Order Summary not available in EMR'
        'URL for Order Summary not available in EMR - Update EMR-API to version >=5.6.1'
      elsif emr_orders[:remark] == 'Connection to EMR refused - EMR down'
        'Connection to EMR refused - EMR down - Check EMR API'
      elsif emr_orders[:count].zero? && nlims_orders[:count].zero? && nlims_chsu[:count].zero?
        'No orders drawn in EMR and no orders synched to NLIMS'
      elsif emr_orders[:count] == nlims_orders[:count] && emr_orders[:count] == nlims_chsu[:count]
        'All orders drawn in EMR are synched to NLIMS'
      elsif (emr_orders[:count] > nlims_chsu[:count]) && (emr_orders[:count] > nlims_orders[:count])
        'Some orders drawn in EMR are not synched to NLIMS'
      elsif (nlims_orders[:count] > emr_orders[:count]) && nlims_orders[:count] == nlims_chsu[:count]
        'Some orders synched to NLIMS were not drawn in EMR or were voided in EMR'
      elsif (nlims_chsu[:count] < nlims_orders[:count])
        'Some orders synched to NLIMS Local were not synched to NLIMS CHSU'
      else
        'Some orders synched to NLIMS were not drawn in EMR or were voided in EMR'
      end
    else
      if emr_orders[:count].zero? && nlims_orders[:count].zero?
        'No orders drawn in EMR and no orders synched to NLIMS'
      elsif emr_orders[:count] == nlims_orders[:count]
        'All orders drawn in EMR are synched to NLIMS'
      elsif emr_orders[:count] > nlims_orders[:count]
        'Some orders drawn in EMR are not synched to NLIMS'
      else
        'Some orders synched to NLIMS were not drawn in EMR or were voided in EMR'
      end
    end
  end
end
