module Api
  module V1
    class PreferencesController < BaseController
      def show
        render_preferences
      end

      def update
        attributes = params.expect(preferences: %i[
          name preferred_unit default_rest_seconds default_gym_id weekly_summary_email strength_scoring_sex notify_ai_analysis_push
        ])
        if attributes[:default_gym_id].present?
          attributes[:default_gym_id] = mobile_user.gyms.find(attributes[:default_gym_id]).id
        elsif attributes.key?(:default_gym_id)
          attributes[:default_gym_id] = nil
        end
        attributes[:strength_scoring_sex] = nil if attributes.key?(:strength_scoring_sex) && attributes[:strength_scoring_sex].blank?
        mobile_user.update!(attributes)
        render_preferences
      end

      private

      def render_preferences
        render json: {
          name: mobile_user.name, preferred_unit: mobile_user.preferred_unit,
          default_rest_seconds: mobile_user.default_rest_seconds, default_gym_id: mobile_user.default_gym_id,
          weekly_summary_email: mobile_user.weekly_summary_email?, strength_scoring_sex: mobile_user.strength_scoring_sex,
          notify_ai_analysis_push: mobile_user.notify_ai_analysis_push?
        }
      end
    end
  end
end
