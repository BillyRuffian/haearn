module Api
  module V1
    class PushRegistrationsController < BaseController
      rate_limit to: 30, within: 5.minutes, by: -> { mobile_session.id },
        with: -> { render_error(:too_many_requests, 'slow_down') }

      def update
        input = params.expect(registration: %i[device_token environment])
        token = input[:device_token]
        environment = input[:environment]
        unless token.is_a?(String) && token.match?(MobilePushRegistration::TOKEN_PATTERN) &&
            MobilePushRegistration::ENVIRONMENTS.include?(environment)
          return render_error(:bad_request, 'invalid_request')
        end

        registration = MobilePushRegistration.register!(session: mobile_session, token: token, environment: environment)
        return render_error(:unauthorized, 'unauthorized') unless registration

        render json: { binding: registration.binding }
      end

      def destroy
        MobilePushRegistration.where(mobile_session: mobile_session).delete_all
        head :no_content
      end
    end
  end
end
