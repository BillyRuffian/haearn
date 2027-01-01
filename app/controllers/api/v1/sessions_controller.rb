module Api
  module V1
    class SessionsController < BaseController
      skip_before_action :authenticate_mobile, only: %i[challenge verify refresh redeem_watch]
      rate_limit to: 15, within: 3.minutes, only: :challenge, name: 'mobile-challenge',
        with: -> { render_error(:too_many_requests, 'slow_down') }
      rate_limit to: 8, within: 5.minutes, only: :challenge, name: 'mobile-challenge-account',
        by: -> { email_bucket }, with: -> { render_error(:too_many_requests, 'slow_down') }
      rate_limit to: 50, within: 3.minutes, only: :verify, name: 'mobile-verify',
        with: -> { render_error(:too_many_requests, 'slow_down') }

      rate_limit to: 8, within: 3.minutes, only: :approve_watch, name: 'approve-watch',
        by: -> { mobile_session.id }, with: -> { render_error(:too_many_requests, 'slow_down') }
      rate_limit to: 30, within: 3.minutes, only: :redeem_watch, name: 'redeem-watch',
        with: -> { render_error(:too_many_requests, 'slow_down') }

      def approve_watch
        code = mobile_session.approve_watch(params[:watch_challenge], params[:refresh_token])
        return render_error(:forbidden, 'watch_approval_failed') unless code

        render json: { watch_code: code }, status: :created
      end

      def redeem_watch
        tokens = MobileSession.redeem_watch(params[:watch_code], params[:watch_verifier])
        return render_error(:unauthorized, 'invalid_watch_code') unless tokens

        render json: tokens, status: :created
      end

      def challenge
        email = params[:email_address]
        password = params[:password]
        if email.is_a?(String) && email.bytesize <= 254 && password.is_a?(String) &&
            password.present? && password.bytesize <= 72
          user = User.authenticate_by(email_address: email, password: password)
          challenge = MobileSignInChallenge.issue(user) if user
          MobileSignInMailer.with(challenge: challenge).code.deliver_later if challenge
        end

        render json: { challenge_id: challenge&.public_id || SecureRandom.uuid }, status: :accepted
      end

      def verify
        public_id = params[:challenge_id]
        challenge = MobileSignInChallenge.find_by(public_id: public_id) if public_id.is_a?(String) && public_id.bytesize == 36
        tokens = challenge&.redeem(params[:verification_code])
        return render_error(:unauthorized, 'invalid_code') unless tokens

        render json: tokens, status: :created
      end

      def refresh
        tokens = MobileCredential.refresh(params[:refresh_token])
        return render_error(:unauthorized, 'unauthorized') unless tokens

        render json: tokens
      end

      def show
        render json: {
          id: mobile_user.id, name: mobile_user.name, preferred_unit: mobile_user.preferred_unit,
          default_rest_seconds: mobile_user.default_rest_seconds, rest_alerts: mobile_user.notify_rest_timer_push?, admin: mobile_user.admin?
        }
      end

      def destroy
        mobile_user.with_lock { mobile_session.reload.revoke }
        head :no_content
      end

      private

      def email_bucket
        email = params[:email_address]
        return 'invalid' unless email.is_a?(String) && email.bytesize <= 254

        OpenSSL::Digest::SHA256.hexdigest(email.strip.downcase)
      end
    end
  end
end
