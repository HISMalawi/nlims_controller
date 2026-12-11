# frozen_string_literal: true

# Checks HTTP Basic credentials (Authorization: Basic base64(username:password)) against the NLIMS user accounts.
# Used by endpoints whose clients authenticate with a username and password instead of a token.
module BasicAuthenticatable
  extend ActiveSupport::Concern

  WRONG_CREDENTIALS = 'username or password incorrect'

  private

  # nil when the credentials are valid, otherwise why they were refused
  def basic_auth_error
    return 'authentication parameters not provided' if request.authorization.blank?
    return WRONG_CREDENTIALS unless ActionController::HttpAuthentication::Basic.has_basic_credentials?(request)

    username, password = ActionController::HttpAuthentication::Basic.user_name_and_password(request)
    return WRONG_CREDENTIALS unless storable?(username) && storable?(password)

    UserService.authenticate(username, password) ? nil : WRONG_CREDENTIALS
  end

  # The decoded credentials are raw bytes from the caller. The users table is latin1, so text that is not valid
  # UTF-8 or has no latin1 form makes MySQL fail the lookup; such credentials cannot belong to a user anyway.
  def storable?(value)
    return false if value.blank?

    value.dup.force_encoding(Encoding::UTF_8).encode(Encoding::ISO_8859_1)
    true
  rescue EncodingError
    false
  end
end
