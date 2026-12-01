module Api
  module V1
    class AdministrationController < BaseController
      before_action :require_admin
      rate_limit to: 10, within: 5.minutes, by: -> { mobile_user.id }, only: %i[registration change_user],
        name: 'mobile-admin-password', with: -> { render_error(:too_many_requests, 'slow_down') }

      def overview
        render json: {
          registrations_enabled: SiteSetting.current.registrations_enabled?,
          users: User.count, workouts: Workout.count, sets: ExerciseSet.count,
          global_exercises: Exercise.global.count
        }
      end

      def users
        unless params[:q].is_a?(String) && params[:q].strip.length.between?(2, 100)
          return render_error(:bad_request, 'invalid_request')
        end

        search = "%#{User.sanitize_sql_like(params[:q].strip)}%"
        records = User.where('name LIKE ? OR email_address LIKE ?', search, search).order(:name, :id).limit(25)
        render json: records.map { |user| user_data(user) }
      end

      def audit
        logs = AdminAuditLog.recent.includes(:admin_user, :target_user).limit(50)
        render json: logs.map { |log|
          { id: log.id, action: log.action, actor: log.admin_user.name, target: log.target_user&.name, created_at: log.created_at.iso8601 }
        }
      end

      def registration
        enabled = params[:enabled]
        return render_error(:bad_request, 'invalid_request') unless [ true, false ].include?(enabled)

        changed = mobile_user.with_lock do
          next false unless verified_admin?

          setting = SiteSetting.current
          setting.with_lock do
            previous = setting.registrations_enabled?
            if previous != enabled
              setting.update!(registrations_enabled: enabled)
              log_action('update_registration_settings', resource: setting,
                metadata: { registrations_enabled: enabled, previous_registrations_enabled: previous })
            end
          end
          true
        end
        return render_error(:unprocessable_entity, 'incorrect_password') unless changed

        overview
      end

      def change_user
        action = params[:operation]
        policy_action = { 'deactivate' => :deactivate?, 'reactivate' => :reactivate?, 'change_role' => :toggle_admin? }[action]
        return render_error(:bad_request, 'invalid_request') unless policy_action

        target = User.find(params[:id])
        return render_error(:forbidden, 'forbidden') if target.id == mobile_user.id

        result = User.transaction do
          records = User.where(id: [ mobile_user.id, target.id ]).order(:id).lock.index_by(&:id)
          actor = records.fetch(mobile_user.id)
          target = records.fetch(target.id)
          next :incorrect_password unless verified_admin?(actor)
          next :forbidden unless UserPolicy.new(actor, target).public_send(policy_action)

          case action
          when 'deactivate'
            if target.active?
              target.update!(deactivated_at: Time.current)
              target.sessions.destroy_all
              log_action('deactivate_user', target)
            end
          when 'reactivate'
            if target.deactivated?
              target.update!(deactivated_at: nil)
              log_action('reactivate_user', target)
            end
          when 'change_role'
            desired = params[:admin]
            next :invalid_request unless [ true, false ].include?(desired)

            if target.admin? != desired
              target.update!(admin: desired)
              log_action(desired ? 'promote_to_admin' : 'demote_from_admin', target)
            end
          end
          user_data(target)
        end
        case result
        when :incorrect_password then render_error(:unprocessable_entity, 'incorrect_password')
        when :forbidden then render_error(:forbidden, 'forbidden')
        when :invalid_request then render_error(:bad_request, 'invalid_request')
        else render json: result
        end
      end

      private

      def require_admin
        render_error(:forbidden, 'forbidden') unless AdminDashboardPolicy.new(mobile_user, :admin_dashboard).index?
      end

      def verified_admin?(actor = mobile_user)
        password = params[:current_password]
        actor.active? && actor.admin? && mobile_session.reload.current? &&
          password.is_a?(String) && password.present? && password.bytesize <= 72 && actor.authenticate(password)
      end

      def user_data(user)
        { id: user.id, name: user.name, email_address: user.email_address, admin: user.admin?, active: user.active? }
      end

      def log_action(action, user = nil, resource: nil, metadata: nil)
        AdminAuditLog.create!(action: action, admin_user: mobile_user, target_user: user, resource: resource,
          metadata: metadata, ip_address: request.remote_ip)
      end
    end
  end
end
