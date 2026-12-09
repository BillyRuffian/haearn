module Api
  module V1
    class NotificationsController < BaseController
      def index
        render_feed
      end

      def show
        render json: payload(notifications.find(params[:id]))
      end

      def read
        notifications.find(params[:id]).mark_read!
        render_feed
      end

      def mark_all_read
        notifications.unread.update_all(read_at: Time.current, updated_at: Time.current)
        render_feed
      end

      private

      def notifications
        mobile_user.notifications.center
      end

      def render_feed
        render json: {
          unread_count: notifications.unread.count,
          notifications: notifications.recent.includes(:workout_analysis).limit(50).map { |record| payload(record) }
        }
      end

      def payload(record)
        { id: record.id, title: record.title, message: record.message, kind: record.kind,
          read: record.read?, created_at: record.created_at.iso8601,
          analysis_id: record.workout_analysis_id, workout_id: record.workout_analysis&.workout_id }
      end
    end
  end
end
