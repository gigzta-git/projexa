# app/models/concerns/image_validatable.rb
module ImageValidatable
  extend ActiveSupport::Concern

  DEFAULT_MAX_SIZE = 10.megabytes
  ALLOWED_TYPES = %w[image/jpeg image/png image/webp].freeze

  class_methods do
    def validates_image(attachment_name, max_size: DEFAULT_MAX_SIZE, allowed_types: ALLOWED_TYPES, message: nil)
      validate -> { validate_image_attachment(attachment_name, max_size, allowed_types, message: message) }
    end
  end

  private

  def validate_image_attachment(name, max_size, allowed_types, message: nil)
    attachment = send(name)
    return unless attachment.attached?

    # Size check
    if attachment.byte_size > max_size
      formatted_size = ActiveSupport::NumberHelper.number_to_human_size(max_size).gsub(" ", "")
      msg = message || "size must be less than #{formatted_size} for web display"
      errors.add(name, msg)
    end

    # Format check (Security)
    unless allowed_types.include?(attachment.blob.content_type)
      errors.add(name, "must be a valid image format (JPEG, PNG, or WEBP)")
    end
  end
end
