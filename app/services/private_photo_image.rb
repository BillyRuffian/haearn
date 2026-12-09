class PrivatePhotoImage
  class InvalidImage < StandardError; end

  MAX_UPLOAD_BYTES = 2_500_000
  MAX_SOURCE_BYTES = 20_000_000
  MAX_PIXELS = 24_000_000
  SOURCE_TYPES = %w[image/jpeg image/png image/webp image/heic image/heif].freeze

  def self.from_upload(encoded)
    raise InvalidImage unless encoded.is_a?(String) && encoded.bytesize <= 4 * ((MAX_UPLOAD_BYTES + 2) / 3)

    bytes = Base64.strict_decode64(encoded)
    raise InvalidImage unless bytes.bytesize <= MAX_UPLOAD_BYTES

    normalized_jpeg(bytes)
  rescue ArgumentError
    raise InvalidImage
  end

  def self.for_display(attachment, thumbnail: false, max_pixels: MAX_PIXELS)
    blob = attachment.blob
    return unless blob
    raise InvalidImage if blob.byte_size > MAX_SOURCE_BYTES

    normalized_jpeg(blob.download, thumbnail: thumbnail, max_pixels: max_pixels)
  end

  def self.normalized_jpeg(bytes, thumbnail: false, max_pixels: MAX_PIXELS)
    raise InvalidImage if bytes.bytesize > MAX_SOURCE_BYTES || !SOURCE_TYPES.include?(Marcel::MimeType.for(StringIO.new(bytes)))

    image = Vips::Image.new_from_buffer(bytes, '', fail_on: :warning)
    raise InvalidImage if image.width * image.height > max_pixels

    limit = thumbnail ? 400 : 1_600
    result = image.autorot.thumbnail_image(limit, height: limit, size: :down).jpegsave_buffer(Q: 82, strip: true)
    raise InvalidImage if result.bytesize > MAX_UPLOAD_BYTES

    result
  rescue Vips::Error
    raise InvalidImage
  end

  private_class_method :normalized_jpeg
end
