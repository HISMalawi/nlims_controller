# frozen_string_literal: true

module MahisCouchdb
  # Adds a test the lab (IBLIS) put on an order to the MaHIS patient CouchDB doc,
  # so devices see it through replication even when the MaHIS API is
  # unreachable. MaHIS's LIMS pull worker creates it in MySQL; the MaHIS
  # lab-data rebuild that follows writes it back from there.
  #
  # Reuses StatusWriterService's doc, order and test lookup and its test entry.
  class AddedTestWriterService < StatusWriterService
    def call(tracking_number:, test_id:)
      attempts = 0
      return false unless client.enabled?

      specimen = Speciman.find_by(tracking_number:)
      return false unless self.class.mahis_couchdb_order?(specimen)

      nlims_test = Test.find_by(id: test_id)
      return true unless nlims_test # gone from NLIMS; retrying will not bring it back

      begin
        doc = find_patient_doc(specimen)
        order = doc && matching_order(doc, specimen)
        unless order
          log_warn("[MaHIS CouchDB Added Test] Order not found in patient doc for accession=#{tracking_number}")
          return false
        end
        return true if target_tests(order, test_id).any?

        add_test_entry!(order, nlims_test)
        client.put_doc(doc)
        log_info("[MaHIS CouchDB Added Test] Added #{nlims_test.test_type&.name} to accession=#{tracking_number} " \
                 "patient_doc=#{doc['_id']}")
        true
      rescue RestClient::Conflict
        attempts += 1
        retry if attempts < 3

        log_warn("[MaHIS CouchDB Added Test] 409 Conflict adding test_id=#{test_id} accession=#{tracking_number}")
        false
      end
    rescue StandardError => e
      log_warn("[MaHIS CouchDB Added Test] Write failed for accession=#{tracking_number}: #{e.message}")
      false
    end
  end
end
