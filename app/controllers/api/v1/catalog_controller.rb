module Api
  module V1
    class CatalogController < BaseController
      def gyms
        render json: mobile_user.gyms.ordered.map { |gym| { id: gym.id, name: gym.name } }
      end

      def exercises
        records = Exercise.for_user(mobile_user).ordered
        if params[:q].is_a?(String) && params[:q].present?
          query = Exercise.sanitize_sql_like(params[:q].first(100).downcase)
          records = records.where('LOWER(name) LIKE ?', "%#{query}%")
        end
        render json: records.limit(100).map { |exercise| { id: exercise.id, name: exercise.name } }
      end

      def template_equipment
        render json: Machine.where(gym_id: mobile_user.gym_ids).includes(:gym).ordered.map { |machine|
          { id: machine.id, name: "#{machine.name} · #{machine.gym.name}" }
        }
      end
    end
  end
end
