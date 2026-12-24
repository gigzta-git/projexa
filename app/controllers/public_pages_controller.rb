# frozen_string_literal: true

# Simple public legal and contact pages linked from the landing footer.
class PublicPagesController < ApplicationController
  skip_before_action :authenticate, :store_location
  before_action :require_html_format

  def terms
  end

  def privacy
  end

  def refunds
  end

  def contact
  end
end
