module Api
  module V1
    class AccountsController < BaseController
      skip_before_action :authenticate_mobile, only: %i[capabilities request_registration register request_recovery recover]
      rate_limit to: 12, within: 5.minutes, only: %i[request_registration request_recovery request_email],
        with: -> { render_error(:too_many_requests, 'slow_down') }
      rate_limit to: 6, within: 15.minutes, only: %i[request_registration request_recovery request_email],
        by: -> { OpenSSL::Digest::SHA256.hexdigest(normalized_email || 'invalid') }, name: 'mobile-account-address',
        with: -> { render_error(:too_many_requests, 'slow_down') }
      rate_limit to: 30, within: 5.minutes, only: %i[register recover change_email change_password],
        name: 'mobile-account-verification', with: -> { render_error(:too_many_requests, 'slow_down') }

      def capabilities
        render json: { registration_enabled: registration_enabled? }
      end

      def request_registration
        return render_error(:forbidden, 'registration_closed') unless registration_enabled?

        email = normalized_email
        deliver('registration', email) if email && !User.exists?(email_address: email)
        challenge_response
      end

      def register
        return render_error(:forbidden, 'registration_closed') unless registration_enabled?
        return render_error(:bad_request, 'invalid_request') unless valid_password? && params[:name].is_a?(String) && params[:name].length.between?(1, 100)

        challenge = verified_challenge('registration')
        accepted = challenge&.redeem(params[:verification_code]) do
          next false if User.exists?(email_address: challenge.email_address)

          User.create!(email_address: challenge.email_address, name: params[:name].strip, password: params[:password])
          true
        end
        return render_error(:unauthorized, 'invalid_code') unless accepted

        head :no_content
      rescue ActiveRecord::RecordNotUnique
        render_error(:unauthorized, 'invalid_code')
      end

      def request_recovery
        email = normalized_email
        user = User.active.find_by(email_address: email) if email
        deliver('recovery', email, user) if user
        challenge_response
      end

      def recover
        return render_error(:bad_request, 'invalid_request') unless valid_password?

        challenge = verified_challenge('recovery')
        user = challenge&.user
        accepted = user&.with_lock do
          next false unless user.active? && user.email_address == challenge.email_address

          challenge.redeem(params[:verification_code]) do
            change_password_for(user)
            true
          end
        end
        return render_error(:unauthorized, 'invalid_code') unless accepted

        head :no_content
      end

      def request_email
        return render_error(:unprocessable_entity, 'incorrect_password') unless matches_current_password?

        email = normalized_email
        return render_error(:bad_request, 'invalid_request') unless email

        deliver('email', email, mobile_user) unless User.exists?(email_address: email)
        challenge_response
      end

      def change_email
        return render_error(:unprocessable_entity, 'incorrect_password') unless matches_current_password?

        challenge = verified_challenge('email', user: mobile_user)
        accepted = mobile_user.with_lock do
          next false unless challenge && mobile_session.reload.current? && matches_current_password?

          challenge.redeem(params[:verification_code]) do
            next false if User.exists?(email_address: challenge.email_address)

            mobile_user.update!(email_address: challenge.email_address)
            mobile_user.sessions.destroy_all
            true
          end
        end
        return render_error(:unprocessable_entity, 'invalid_code') unless accepted

        head :no_content
      rescue ActiveRecord::RecordNotUnique
        render_error(:unprocessable_entity, 'invalid_code')
      end

      def change_password
        return render_error(:unprocessable_entity, 'incorrect_password') unless matches_current_password?
        return render_error(:bad_request, 'invalid_request') unless valid_password?

        changed = mobile_user.with_lock do
          next false unless mobile_session.reload.current? && matches_current_password?

          change_password_for(mobile_user)
          true
        end
        return render_error(:unprocessable_entity, 'incorrect_password') unless changed

        head :no_content
      end

      def devices
        render json: mobile_user.mobile_sessions.where(revoked_at: nil).where('expires_at > ?', Time.current).order(created_at: :desc).map { |device|
          { id: device.id, current: device.id == mobile_session.id, created_at: device.created_at.iso8601, expires_at: device.expires_at.iso8601 }
        }
      end

      def revoke_device
        device = mobile_user.mobile_sessions.find(params[:id])
        return render_error(:conflict, 'sign_out_current_device') if device.id == mobile_session.id

        mobile_user.with_lock { device.reload.revoke }
        head :no_content
      end

      def export
        exporter = AccountDataExport.new(mobile_user)
        name, content = case params[:kind]
        when 'json' then [ "haearn-#{Date.current}.json", exporter.data.to_json ]
        when 'workouts' then [ "haearn-workouts-#{Date.current}.csv", exporter.generate_workouts_csv ]
        when 'records' then [ "haearn-records-#{Date.current}.csv", exporter.generate_prs_csv ]
        else return render_error(:not_found, 'not_found')
        end
        render json: { filename: name, content: content }
      end

      private

      def registration_enabled?
        SiteSetting.current.registrations_enabled?
      end

      def normalized_email
        value = params[:email_address]
        return unless value.is_a?(String) && value.bytesize <= 254

        email = value.strip.downcase
        email if URI::MailTo::EMAIL_REGEXP.match?(email)
      end

      def deliver(purpose, email, user = nil)
        @challenge = MobileAccountChallenge.issue(purpose: purpose, email: email, user: user)
        MobileAccountMailer.with(challenge: @challenge).code.deliver_later if @challenge
      rescue ActiveJob::EnqueueError
        Rails.logger.error('Unable to enqueue a mobile account code')
      end

      def challenge_response
        render json: { challenge_id: @challenge&.public_id || SecureRandom.uuid }, status: :accepted
      end

      def verified_challenge(purpose, user: nil)
        id = params[:challenge_id]
        return unless id.is_a?(String) && id.bytesize == 36

        scope = MobileAccountChallenge.where(public_id: id, purpose: purpose)
        scope = scope.where(user_id: user.id) if user
        scope.first
      end

      def valid_password?
        password = params[:password]
        password.is_a?(String) && password.length >= 8 && password.bytesize <= 72
      end

      def matches_current_password?
        password = params[:current_password]
        password.is_a?(String) && password.present? && password.bytesize <= 72 && mobile_user.authenticate(password)
      end

      def change_password_for(user)
        user.update!(password: params[:password])
        user.sessions.destroy_all
      end
    end
  end
end
