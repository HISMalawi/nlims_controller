# frozen_string_literal: true

# What a service call answers with: the message, the data and the HTTP status the controller should respond with
ServiceResult = Struct.new(:message, :data, :status, :error, keyword_init: true) do
  def self.success(message, data = {}, status = :ok)
    new(message:, data:, status:, error: false)
  end

  def self.failure(message, status = :unprocessable_content, data = {})
    new(message:, data:, status:, error: true)
  end
end
