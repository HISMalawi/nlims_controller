# frozen_string_literal: true

class NlimsSyncUtilsService
  attr_reader :address, :token

  def initialize(tracking_number, action_type: nil)
    config = nlims_configs(tracking_number)
    @username = config['username']
    @password = config['password']['main']
    @default_password = config['password']['default']
    @address = "#{config['address']}:#{config['port']}"
    @token = token_valid(@username) || authenticate_with_nlims if action_type.nil?
    @token = default_authentication if action_type == 'account_creation'
  end

  def order_status_payload(order_id, status)
    order = Speciman.find_by(id: order_id)
    if status.nil?
      status = OrderStatusSyncTracker.find_by(tracking_number: order&.tracking_number, sync_status: false)&.status
    end
    specimen_status_id = SpecimenStatus.find_by(name: status)&.id
    order_status_trail = SpecimenStatusTrail.find_by(specimen_id: order&.id, specimen_status_id:)
    return nil if order_status_trail.nil?

    {
      tracking_number: order&.tracking_number,
      status: status,
      time_updated: order_status_trail&.time_updated,
      status_trail: order&.specimen_status_trail&.map do |trail|
        {
          status: trail&.specimen_status&.name,
          timestamp: trail&.time_updated,
          status_reason: trail&.status_reason,
          person_talked_to: trail&.person_talked_to,
          updated_by: who_updated(trail)
        }
      end
    }
  end

  def push_order_update_to_nlims(order_id, status: nil)
    payload = order_status_payload(order_id, status)
    return true if payload.nil?

    url = "#{@address}/api/v2/orders/#{payload[:tracking_number]}/"
    response = JSON.parse(RestClient::Request.execute(
                            method: :put,
                            url:,
                            timeout: 10,
                            payload: payload.to_json,
                            content_type: :json,
                            headers: { content_type: :json, accept: :json, token: @token }
                          ))
    if response['error'] == false && response['message'] == 'order updated successfully'
      puts 'Order actions pushed to Local NLIMS successfully'
      OrderStatusSyncTracker.find_by(
        tracking_number: payload[:tracking_number],
        status: payload[:status]
      )&.update(sync_status: true)
      return true
    end
    if response['error'] == false && response['message'] == 'order not available'
      OrderStatusSyncTracker.find_by(
        tracking_number: payload[:tracking_number],
        status: payload[:status]
      )&.update(sync_status: true)
      return true
    end
    SyncUtilService.log_error(
      error_message: response['message'],
      custom_message: "Failed to push order actions to Local NLIMS @ #{@address}",
      payload:
    )
    false
  rescue StandardError => e
    puts "Error: #{JSON.parse(e.response)} ==> Local NLIMS Order Push"
    SyncUtilService.log_error(
      error_message: e.response,
      custom_message: "Failed to push order actions to Local NLIMS @ #{@address}",
      payload:
    )
    false
  end

  def push_test_actions_to_nlims(test_id: nil, action: 'status_update')
    test_record = Test.find_by(id: test_id)
    order = test_record&.speciman
    payload = TestSerializer.serialize(test_record)
    return true if payload.nil?

    # Determine endpoint based on action
    endpoint = action == 'add_test' ? 'add_test_to_order' : ''

    url = if Config.local_nlims? || order&.couch_id.nil?
            "#{@address}/api/v2/tests/#{order&.tracking_number}/#{endpoint}"
          else
            "#{@address}/api/v2/tests/#{order&.tracking_number}/#{endpoint}?couch_id=#{order&.couch_id}"
          end

    method = action == 'add_test' ? :post : :put

    response = JSON.parse(RestClient::Request.execute(
                            method:,
                            url:,
                            timeout: 10,
                            payload: payload.to_json,
                            content_type: :json,
                            headers: { content_type: :json, accept: :json, token: @token }
                          ))

    success_messages = ['test updated successfuly', 'order already updated with such state', 'test added successfully']

    if success_messages.include?(response['message'])
      Rails.logger.info("Test actions pushed to Local NLIMS successfully for test_id: #{test_id} with action: #{action} and response message: #{response['message']}")
      if action == 'add_test'
        AddedTestSyncTracker.find_by(tracking_number: order&.tracking_number, test_id:,
                                     app: 'nlims')&.update(sync_status: true)
      elsif action != 'status_update'
        ResultSyncTracker.where(
          tracking_number: order&.tracking_number,
          test_id:,
          app: 'nlims'
        )&.update_all(sync_status: true)
        StatusSyncTracker.where(
          tracking_number: order&.tracking_number,
          test_id:,
          app: 'nlims'
        )&.update_all(sync_status: true)
      end

      if payload[:test_status] == 'verified'
        StatusSyncTracker.where(
          tracking_number: order&.tracking_number,
          test_id:,
          app: 'nlims'
        )&.update_all(sync_status: true)
      else
        StatusSyncTracker.where(
          tracking_number: order&.tracking_number,
          test_id:,
          status: payload[:test_status],
          app: 'nlims'
        )&.update_all(sync_status: true)
      end
      true
    else
      false
    end
  rescue StandardError => e
    puts "Error: #{JSON.parse(e.response)} ==> NLIMS test actions Push"
    SyncUtilService.log_error(
      error_message: e.response,
      custom_message: "Failed to push test actions to NLIMS @ #{@address}",
      payload:
    )
    false
  end

  def who_updated(test_status_trail)
    return { first_name: '', last_name: '', id: '' } if test_status_trail.blank?

    who_updated_name = test_status_trail&.who_updated_name
    return { first_name: '', last_name: '', id: '' } if who_updated_name.blank?

    who_updated_name = who_updated_name.split(' ')
    return { first_name: who_updated_name[0], last_name: who_updated_name[0], id: '' } if who_updated_name.length == 1

    {
      first_name: who_updated_name[0],
      last_name: who_updated_name[1],
      id: test_status_trail&.who_updated_id,
      phone_number: test_status_trail&.who_updated_phone_number
    }
  end

  def push_order_to_master_nlims(tracking_number, once_off = false)
    order = Speciman.find_by(tracking_number:)
    return false if order.nil?
    return false if order.specimen_type_id == SpecimenType.get_specimen_type_id('not_specified')

    payload = OrderSerializer.serialize(order)
    return false if payload.nil?
    return true if payload[:tests].empty?

    url = once_off ? "#{@address}/api/v2/create_order_once_off/" : "#{@address}/api/v2/orders/"
    response = JSON.parse(RestClient::Request.execute(
                            method: :post,
                            url:,
                            timeout: 10,
                            payload: payload.to_json,
                            content_type: :json,
                            headers: { content_type: :json, accept: :json, token: @token }
                          ))
    if response['error'] == false && ['order created successfully',
                                      'order already available'].include?(response['message'])
      OrderSyncTracker.find_by(tracking_number:)&.update(synced: true)
      StatusSyncTracker.where(tracking_number:)&.update(sync_status: true)
      puts "Order pushed to Master NLIMS successfully for tracking number: #{tracking_number}"
      return true
    end
    SyncUtilService.log_error(
      error_message: response['message'],
      custom_message: "NLIMS Push Order to Master NLIMS @ #{@address}",
      payload:
    )
    false
  rescue StandardError => e
    puts "Error: #{JSON.parse(e.response)} ==> NLIMS Push Order to Master NLIMS"
    SyncUtilService.log_error(
      error_message: e.response,
      custom_message: "NLIMS Push Order to Master NLIMS @ #{@address}",
      payload:
    )
    false
  end

  def once_off_push_orders_to_master_nlims(tracking_number, once_off: false)
    push_order_to_master_nlims(tracking_number, once_off: once_off)
  end

  def push_acknwoledgement_to_master_nlims(pending_acks: nil, created_at_cutoff: 30.days.ago)
    pending_acks ||= ResultsAcknwoledge.where(acknwoledged_to_nlims: false)
                                       .where('created_at >= ?', created_at_cutoff)
    return if pending_acks.empty?

    pending_acks.each do |ack|
      payload = buid_acknowledment_to_master_data(ack)
      url = "#{@address}/api/v2/tests/#{ack&.tracking_number}/acknowledge_test_results_receipt"
      response = JSON.parse(RestClient::Request.execute(
                              method: :post,
                              url:,
                              timeout: 10,
                              payload:,
                              content_type: :json,
                              headers: { content_type: :json, accept: :json, token: @token }
                            ))
      if response['error'] == true
        SyncUtilService.log_error(
          error_message: response['message'],
          custom_message: "NLIMS Push Acknowledgement to Master NLIMS @ #{@address}",
          payload:
        )
      end

      ack.update(acknwoledged_to_nlims: true)
      puts "Pushed acknowledgments for tracking number: #{ack.tracking_number} to Master NLIMS"
    rescue StandardError => e
      puts "Error: #{JSON.parse(e.response)} ==> NLIMS Push Acknowledgement to Master NLIMS"
      next
    end
  end

  ##
  # Fetches an order from master NLIMS with timeout handling
  # Returns the order data if found, nil otherwise
  def fetch_order_from_master(tracking_number, couch_id: nil)
    return nil unless Config.local_nlims?

    url = if couch_id.present?
            "#{@address}/api/v2/orders/#{tracking_number}?couch_id=#{couch_id}"
          else
            "#{@address}/api/v2/orders/#{tracking_number}"
          end

    response = JSON.parse(RestClient::Request.execute(
                            method: :get,
                            url:,
                            timeout: 3,
                            headers: { content_type: :json, accept: :json, token: @token }
                          ))

    return nil if response['error'] == true || response['data'].blank?

    response['data']
  rescue RestClient::RequestTimeout, RestClient::Exceptions::OpenTimeout => e
    Rails.logger.warn("Timeout fetching order #{tracking_number} from master NLIMS: #{e.message}")
    nil
  rescue StandardError => e
    Rails.logger.error("Error fetching order #{tracking_number} from master NLIMS: #{e.message}")
    nil
  end

  ##
  # Creates an order locally from master NLIMS data
  # Returns [success, order] tuple
  def create_order_from_master_data(order_data)
    return [false, nil] if order_data.blank?

    # Transform the data to match the create_order params structure
    params = {
      order: order_data[:order],
      patient: order_data[:patient],
      tests: order_data[:tests]
    }

    # Create the order using the existing service
    status, response = OrderManagement::OrdersService.create_order(params)
    return [false, nil] unless status

    # Fetch the created order
    order = Speciman.find_by(tracking_number: response)
    return [false, nil] unless order

    # Update tests with their status trails and results from master
    update_tests_from_master(order, order_data[:tests])

    [true, order]
  rescue StandardError => e
    Rails.logger.error("Error creating order from master data: #{e.message}")
    [false, nil]
  end

  ##
  # Updates tests with status trails and results from master NLIMS data
  def update_tests_from_master(order, tests_data)
    return if tests_data.blank?

    tests_data.each do |test_data|
      # Skip if no status trail or results to update
      next if test_data[:status_trail].blank? && test_data[:test_results].blank?

      # Update test with status trails and results
      TestManagement::TestsService.update_tests(order, test_data)
    rescue StandardError => e
      Rails.logger.error("Error updating test from master data: #{e.message}")
      # Continue with other tests even if one fails
      next
    end
  end

  def buid_acknowledment_to_master_data(acknowledgement)
    test_to_ack = TestType.find(Test.find(acknowledgement&.test_id)&.test_type_id)
    level = begin
      TestResultRecepientType.find_by(id: acknowledgement&.acknwoledment_level)
    rescue StandardError
      nil
    end
    level ||= TestResultRecepientType.find_by(id: acknowledgement&.acknowledgment_level)
    {
      'tracking_number': acknowledgement&.tracking_number,
      'test_type': { name: test_to_ack&.name, nlims_code: test_to_ack&.nlims_code },
      'date_acknowledged': acknowledgement&.acknwoledged_at,
      'recipient_type': level&.name,
      'acknowledged_by': acknowledgement&.acknwoledged_by
    }
  end

  def register_order_source(tracking_number)
    url = "#{@address}/api/v1/register_order_source"
    JSON.parse(RestClient::Request.execute(
                 method: :post,
                 url:,
                 timeout: 10,
                 payload: { tracking_number: },
                 content_type: :json,
                 headers: { content_type: :json, accept: :json, token: @token }
               ))
    TrackingNumberHost.find_or_create_by(
      tracking_number:,
      source_host: Config.find_by(config_type: 'emr').configs['address'] || '127.0.0.1',
      source_app_uuid: User.find_by(app_name: 'EMR')&.app_uuid || User.last&.app_uuid
    )
    OrderSyncTracker.create(tracking_number: tracking_number)
    SyncWithNlimsJob.perform_async({
      identifier: tracking_number,
      type: 'order',
      action: 'order_create'
    }.stringify_keys)
  rescue StandardError => e
    puts "Error: #{e.message} ==> NLIMS Register Source to Master NLIMS"
  end

  def update_order_source_couch_id(tracking_number, sending_facility, couch_id)
    url = "#{@address}/api/v1/update_order_source_couch_id"
    response = JSON.parse(RestClient::Request.execute(
                            method: :post,
                            url:,
                            timeout: 10,
                            payload: { tracking_number:, sending_facility:, couch_id: },
                            content_type: :json,
                            headers: { content_type: :json, accept: :json, token: @token }
                          ))
    puts response
  rescue StandardError => e
    puts "Error: #{e.message} ==> NLIMS Update Order Source Couch ID to Master NLIMS"
  end

  def authenticate_with_nlims
    auth = RestClient::Request.execute(
      method: :get,
      url: "#{@address}/api/v1/re_authenticate/#{@username}/#{@password}",
      timeout: 5
    )
    handle_response(auth)
  rescue StandardError => e
    puts "Error: #{e.message} ==> NLIMS Authentication"
    handle_error(e)
  end

  def application_status
    url = "#{@address}/api/v1/ping"
    response = RestClient.get(
      url,
      content_type: 'application/json'
    )
    res = JSON.parse(response)
    res['ping']
  rescue StandardError => e
    puts "Error: #{e.message}"
    false
  end

  def default_authentication
    url = "#{@address}/api/v1/authenticate/admin/#{@default_password}"
    response = RestClient.get(
      url,
      content_type: 'application/json'
    )
    res = JSON.parse(response)
    res['status'] == 200 ? res['data']['token'] : ''
  rescue StandardError => e
    puts "Error: #{e.message} ==> NLIMS Authentication"
  end

  def create_account
    payload = {
      username: @username,
      password: @password,
      partner: 'EGPAF',
      app_name: 'Local NLIMS',
      location: 'Malawi',
      app_uuid: User.find_by(username: @username)&.app_uuid
    }
    response = JSON.parse(RestClient::Request.execute(
                            method: :post,
                            url: "#{@address}/api/v1/create_user",
                            timeout: 10,
                            payload:,
                            content_type: :json,
                            headers: { content_type: :json, accept: :json, token: @token }
                          ))
    puts response
  rescue StandardError => e
    puts "Error: #{e.message} ==> Failed to create user at master"
  end

  def handle_response(response)
    user = JSON.parse(response)
    if user['error']
      puts "NLIMS authentication failed: #{user['message']}"
      SyncErrorLog.create(
        error_message: user['message'],
        error_details: {
          message: "NLIMS Authentication @ #{@address}"
        }
      )
      ''
    else
      puts 'NLIMS authentication successful'
      TokenTracker.find_or_create_by(username: @username)&.update(token: user['data']['token'])
      user['data']['token']
    end
  end

  def handle_error(error)
    puts "Error: #{error.message} ==> NLIMS Authentication"
    SyncErrorLog.create(
      error_message: error.message,
      error_details: {
        message: "NLIMS Authentication @ #{@address}"
      }
    )
    ''
  end

  def nlims_configs(tracking_number)
    configs = load_config
    return configs if Config.local_nlims? || tracking_number.nil?

    host = TrackingNumberHost.find_by(tracking_number:)
    address = host&.source_host
    address ||= host&.update_host
    configs['address'] = "http://#{address}"
    configs
  end

  def load_config
    settings = YAML.load_file("#{Rails.root}/config/settings.yml")
    config = if Config.local_nlims?
               Config.configurations('master_nlims')
             else
               Config.configurations('local_nlims')
             end
    config['password'] = Config.local_nlims? ? settings['local_nlims'] : settings['master_nlims']
    config
  rescue StandardError => e
    puts "Error: #{e.message}"
    SyncErrorLog.create(
      error_message: e.message,
      error_details: { message: 'NLIMS Configuration missing' }
    )
    exit
  end

  def order_tracking_numbers(order_id, limit: 50_000)
    JSON.parse(RestClient::Request.execute(
                 method: :get,
                 url: "#{@address}/api/v2/orders/tracking_numbers/all?order_id=#{order_id}&limit=#{limit}",
                 headers: { content_type: :json, accept: :json, token: @token }
               ), symbolize_names: true)
  rescue StandardError => e
    puts "Error: #{e.message} ==> Failed to get order tracking numbers to be logged"
    []
  end

  def token_valid(username)
    token = TokenTracker.find_by_username(username)&.token
    return nil if token.nil?

    response = JSON.parse(RestClient::Request.execute(
                            method: :get,
                            url: "#{@address}/api/v1/check_token_validity",
                            timeout: 10,
                            headers: { content_type: :json, accept: :json, token: }
                          ))
    response['error'] == false && response['message'] == 'token active' ? token : nil
  rescue StandardError => e
    puts "Error: #{e.message} ==> NLIMS Token Validity"
    nil
  end

  def get_test_catalog(version)
    response = RestClient::Request.execute(
      method: :get,
      url: "#{@address}/api/v2/test_catalog/#{version}",
      headers: { content_type: :json, accept: :json, 'token': @token }
    )
    if response.code == 200
      JSON.parse(response.body, symbolize_names: true)
    else
      {}
    end
  end

  def check_new_test_catalog_version(version)
    response = RestClient::Request.execute(
      method: :get,
      url: "#{@address}/api/v2/test_catalog/new_version/available?version=#{version}",
      headers: { content_type: :json, accept: :json, 'token': @token }
    )
    JSON.parse(response.body, symbolize_names: true)
  end
end
