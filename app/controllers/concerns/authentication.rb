module Authentication
  extend ActiveSupport::Concern

  included do
    before_action :require_authentication
    helper_method :authenticated?
  end

  class_methods do
    def allow_unauthenticated_access(**options)
      skip_before_action :require_authentication, **options
    end
  end

  private
    def authenticated?
      resume_session
    end

    def require_authentication
      resume_session || request_authentication
      reject_deactivated_user
    end

    def reject_deactivated_user
      return unless Current.user&.deactivated?

      terminate_session
      return reject_offline_replay if offline_workout_replay?

      redirect_to new_session_path, alert: 'Your account has been deactivated.'
    end

    def resume_session
      Current.session ||= find_session_by_cookie
    end

    def find_session_by_cookie
      Session.find_by(id: cookies.signed[:session_id]) if cookies.signed[:session_id]
    end

    def request_authentication
      return reject_offline_replay if offline_workout_replay?

      if request.get? && request.format.html? && !turbo_frame_request?
        cookies.delete(:haearn_workout_scope) if cookies[:haearn_workout_scope].present?
        session[:return_to_after_authenticating] = request.url
      end
      redirect_to new_session_path
    end

    def offline_workout_replay?
      request.headers['X-Haearn-Offline-Replay'] == '1'
    end

    def reject_offline_replay
      response.headers['Cache-Control'] = 'no-store'
      head :unauthorized
    end

    def after_authentication_url
      session.delete(:return_to_after_authenticating) || root_url
    end

    def start_new_session_for(user)
      user.sessions.create!(user_agent: request.user_agent, ip_address: request.remote_ip).tap do |session|
        set_browser_session(session)
      end
    end

    def set_browser_session(browser_session)
      Current.session = browser_session
      cookies.signed.permanent[:session_id] = { value: browser_session.id, httponly: true, same_site: :lax }
      # The worker may read this cache scope. Rails authenticates only with the signed session cookie.
      cookies.permanent[:haearn_workout_scope] = {
        value: workout_cache_scope, secure: request.ssl?, same_site: :lax, httponly: false
      }
    end

    def workout_cache_scope
      key = Rails.application.key_generator.generate_key('haearn-offline-workout-scope', 32)
      OpenSSL::HMAC.hexdigest('SHA256', key, Current.session.id.to_s)
    end

    def terminate_session
      Current.session.destroy
      cookies.delete(:session_id)
      cookies.delete(:haearn_workout_scope)
    end
end
