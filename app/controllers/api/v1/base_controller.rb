module Api
  module V1
    class BaseController < ActionController::API
      before_action :prevent_caching
      before_action :require_json, if: -> { request.post? || request.patch? || request.put? }
      before_action :authenticate_mobile

      rescue_from ActiveRecord::RecordNotFound do
        render_error(:not_found, 'not_found')
      end
      rescue_from ActionController::ParameterMissing do
        render_error(:bad_request, 'invalid_request')
      end
      rescue_from ActiveRecord::RecordInvalid do |error|
        render json: { error: 'validation_failed', details: error.record.errors.full_messages }, status: :unprocessable_entity
      end

      private

      attr_reader :mobile_session

      def mobile_user
        mobile_session.user
      end

      def authenticate_mobile
        token = request.authorization&.match(/\ABearer ([A-Za-z0-9_-]{43})\z/i)&.captures&.first
        @mobile_session = MobileCredential.access_session(token)
        render_error(:unauthorized, 'unauthorized') unless @mobile_session
      end

      def prevent_caching
        response.headers['Cache-Control'] = 'no-store'
      end

      def require_json
        render_error(:unsupported_media_type, 'json_required') unless request.media_type == 'application/json'
      end

      def render_error(status, code)
        render json: { error: code }, status: status
      end
    end
  end
end
