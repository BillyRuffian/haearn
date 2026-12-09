module ApplicationCable
  class Connection < ActionCable::Connection::Base
    MOBILE_COACHING_PATH = '/api/v1/coaching-events'.freeze

    identified_by :current_user, :mobile_credential_id

    def connect
      if request.path == MOBILE_COACHING_PATH
        establish_mobile_connection || reject_unauthorized_connection
      else
        set_current_user || reject_unauthorized_connection
      end
    end

    def handle_channel_command(payload)
      return super unless mobile_credential_id
      return close(reason: 'invalid_request', reconnect: false) unless mobile_subscription?(payload)

      super
    end

    private

    def establish_mobile_connection
      token = request.authorization&.match(/\ABearer ([A-Za-z0-9_-]{43})\z/i)&.captures&.first
      if (credential = MobileCredential.access_credential(token))
        self.mobile_credential_id = credential.id
        self.current_user = credential.mobile_session.user
      end
    end

    def mobile_subscription?(payload)
      return false unless payload.is_a?(Hash) && payload['command'] == 'subscribe' && subscriptions.identifiers.empty?

      identifier = payload['identifier']
      return false unless identifier.is_a?(String) && identifier.bytesize <= 200

      options = JSON.parse(identifier)
      options.is_a?(Hash) && options['channel'] == 'MobileCoachingChannel' &&
        options['workout_id'].is_a?(Integer) && options['workout_id'].positive?
    rescue JSON::ParserError
      false
    end

    def set_current_user
      if session = Session.find_by(id: cookies.signed[:session_id])
        self.current_user = session.user
      end
    end
  end
end
