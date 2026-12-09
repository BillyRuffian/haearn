module Api
  module V1
    class ProgressPhotosController < BaseController
      rescue_from PrivatePhotoImage::InvalidImage do
        render_error(:unprocessable_entity, 'invalid_progress_photo')
      end
      rescue_from ActiveStorage::FileNotFoundError do
        render_error(:not_found, 'not_found')
      end

      def index
        records = mobile_user.progress_photos.joins(:photo_attachment)
        if params[:category].present?
          return render_error(:bad_request, 'invalid_request') unless ProgressPhoto::CATEGORIES.include?(params[:category])

          records = records.by_category(params[:category])
        end
        if params[:before_id].present?
          previous = records.find(params[:before_id])
          records = records.where('taken_at < :taken OR (taken_at = :taken AND progress_photos.id < :id)',
            taken: previous.taken_at, id: previous.id)
        end
        page = records.ordered.order(id: :desc).limit(51).to_a
        render json: { photos: page.first(50).map { |photo| payload(photo) }, next_before_id: page.size > 50 ? page[49].id : nil }
      end

      def create
        input = params.expect(progress_photo: %i[taken_at category notes image_base64])
        return render_error(:bad_request, 'invalid_request') unless input[:taken_at].is_a?(String)
        notes = input[:notes]
        unless notes.nil? || (notes.is_a?(String) && notes.length <= 2_000)
          return render_error(:bad_request, 'invalid_request')
        end

        taken_at = parse_taken_at(input[:taken_at])
        bytes = PrivatePhotoImage.from_upload(input[:image_base64])
        photo = mobile_user.progress_photos.create!(input.slice(:category, :notes).merge(
          taken_at: taken_at, photo: { io: StringIO.new(bytes), filename: 'progress.jpg', content_type: 'image/jpeg' }
        ))
        render json: payload(photo), status: :created
      end

      def image
        photo = mobile_user.progress_photos.find(params[:id])
        bytes = PrivatePhotoImage.for_display(photo.photo)
        return render_error(:not_found, 'not_found') unless bytes

        render json: { image_base64: Base64.strict_encode64(bytes) }
      end

      def destroy
        mobile_user.progress_photos.find(params[:id]).destroy!
        head :no_content
      end

      private

      def parse_taken_at(value)
        Time.iso8601(value)
      rescue ArgumentError
        raise ActionController::ParameterMissing.new(:taken_at)
      end

      def payload(photo)
        { id: photo.id, taken_at: photo.taken_at.iso8601, category: photo.category, notes: photo.notes }
      end
    end
  end
end
