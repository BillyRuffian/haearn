# frozen_string_literal: true

module Api
  module V1
    class EquipmentPhotosController < BaseController
      before_action :find_machine
      rescue_from PrivatePhotoImage::InvalidImage do
        render_error(:unprocessable_entity, 'invalid_equipment_photo')
      end
      rescue_from ActiveStorage::FileNotFoundError do
        render_error(:not_found, 'not_found')
      end

      def index
        records = @machine.photos_attachments.reorder(id: :desc)
        if params.key?(:before_id)
          before_id = params[:before_id]
          return render_error(:bad_request, 'invalid_request') unless before_id.is_a?(String) && before_id.match?(/\A[1-9]\d{0,18}\z/)

          previous = records.find(before_id)
          records = records.where(id: ...previous.id)
        end
        page = records.limit(26).to_a
        render json: { photos: page.first(25).map { |photo| payload(photo) }, next_before_id: page.size > 25 ? page[24].id : nil }
      end

      def create
        input = params.expect(equipment_photo: [ :image_base64 ])
        bytes = PrivatePhotoImage.from_upload(input[:image_base64])
        checksum = Digest::MD5.base64digest(bytes)
        upload_key = nil
        photo = @machine.with_lock do
          existing = @machine.photos_attachments.joins(:blob).find_by(active_storage_blobs: { checksum: checksum })
          next existing if existing

          upload_key = SecureRandom.base58(28)
          blob = ActiveStorage::Blob.create_and_upload!(key: upload_key, io: StringIO.new(bytes),
            filename: 'equipment.jpg', content_type: 'image/jpeg')
          @machine.photos_attachments.create!(blob: blob)
        end
        render json: payload(photo), status: :created
      rescue StandardError
        ActiveStorage::Blob.service.delete(upload_key) if upload_key && !ActiveStorage::Blob.exists?(key: upload_key)
        raise
      end

      def image
        render_image(thumbnail: false)
      end

      def thumbnail
        render_image(thumbnail: true)
      end

      def destroy
        @machine.with_lock { @machine.photos_attachments.find(params[:id]).purge_later }
        head :no_content
      end

      private

      def render_image(thumbnail:)
        photo = @machine.photos_attachments.find(params[:id])
        bytes = PrivatePhotoImage.for_display(photo, thumbnail: thumbnail, max_pixels: Machine::MAX_PHOTO_PIXELS)
        render json: { image_base64: Base64.strict_encode64(bytes) }
      end

      def find_machine
        @machine = Machine.where(gym_id: mobile_user.gym_ids).find(params[:machine_id])
      end

      def payload(photo)
        { id: photo.id, created_at: photo.created_at.iso8601 }
      end
    end
  end
end
