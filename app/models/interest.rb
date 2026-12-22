# frozen_string_literal: true

# A visitor's early-access enquiry submitted from the public landing page.
class Interest < ApplicationRecord
  validates :name, presence: true, length: { maximum: 120 }
  validates :email, presence: true, length: { maximum: 254 },
                    format: { with: URI::MailTo::EMAIL_REGEXP }
  validates :organization, :role, length: { maximum: 160 }
  validates :message, length: { maximum: 2000 }
end
