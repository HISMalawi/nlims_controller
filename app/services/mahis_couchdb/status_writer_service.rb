# frozen_string_literal: true

module MahisCouchdb
  # Writes NLiMS statuses onto the matching tests in the MaHIS patient CouchDB
  # doc, so devices see them through replication even when the MaHIS API is
  # unreachable. The REST push to the EMR still runs and keeps MySQL in step;
  # the next MaHIS lab-data rebuild writes the same trails back from MySQL.
  #
  # Statuses are kept per test, as in IBLIS/NLIMS: a test status goes on its own
  # test; a specimen status (drawn, accepted, rejected... — no test_id) applies to
  # every test on the order, so it goes on each of them. The order-level status
  # is not written.
  #
  # Reuses ResultWriterService's patient-doc, order and test lookup.
  class StatusWriterService < ResultWriterService
    def call(tracking_number:, status:, status_time:, test_id: nil)
      attempts = 0
      return false unless client.enabled?

      specimen = Speciman.find_by(tracking_number:)
      return false unless self.class.mahis_couchdb_order?(specimen)

      begin
        doc = find_patient_doc(specimen)
        order = doc && matching_order(doc, specimen)
        unless order
          log_warn("[MaHIS CouchDB Status] Order not found in patient doc for accession=#{tracking_number}")
          return false
        end

        tests = target_tests(order, test_id)
        if tests.empty?
          # A test the order does not have will not appear by retrying.
          log_warn("[MaHIS CouchDB Status] No matching test for accession=#{tracking_number} test_id=#{test_id}")
          return true
        end

        changed = tests.map { |test| apply_status!(test, status, status_time) }.any?
        return true unless changed

        client.put_doc(doc)
        log_info("[MaHIS CouchDB Status] Wrote status=#{status} accession=#{tracking_number} " \
                 "tests=#{tests.size} patient_doc=#{doc['_id']}")
        true
      rescue RestClient::Conflict
        attempts += 1
        retry if attempts < 3

        log_warn("[MaHIS CouchDB Status] 409 Conflict writing status=#{status} accession=#{tracking_number}")
        false
      end
    rescue StandardError => e
      log_warn("[MaHIS CouchDB Status] Write failed for accession=#{tracking_number}: #{e.message}")
      false
    end

    private

    def target_tests(order, test_id)
      tests = Array.wrap(order['tests']).filter { |test| test.is_a?(Hash) }
      return tests if test_id.blank?

      nlims_test = Test.find_by(id: test_id)
      return [] unless nlims_test

      # By uuid only when NLIMS has one (two blanks are not a match), else by name.
      uuid = nlims_test.uuid.presence
      names = [nlims_test.test_type&.name, nlims_test.test_type&.preferred_name].compact.map { |n| normalize_name(n) }
      match = tests.find do |test|
        (uuid && [test['uuid'], test['test_uuid']].include?(uuid)) ||
          names.include?(normalize_name(test['name'] || test['test_name']))
      end
      match ? [match] : []
    end

    # Same entry shape as MaHIS's Lab::LabOrderSerializer.serialize_status_obs.
    def apply_status!(test, status, status_time)
      time = Time.zone.parse(status_time.to_s) || Time.current
      trail = (test['test_status_trail'] = Array.wrap(test['test_status_trail']).filter { |e| e.is_a?(Hash) })
      return false if trail.any? { |entry| entry['status'].to_s == status.to_s && entry_time(entry) == time }

      trail << { 'status_id' => 0, 'status' => status, 'timestamp' => time.iso8601(3), 'updated_by' => {} }
      test['test_status'] = trail.max_by { |entry| entry_time(entry) || Time.zone.at(0) }
      true
    end

    def entry_time(entry)
      Time.zone.parse(entry['timestamp'].to_s)
    rescue ArgumentError
      nil
    end
  end
end
