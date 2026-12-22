# frozen_string_literal: true

# The public XML sitemap: the landing page is the only indexable page; the
# signed-in application is private and marked noindex.
class SitemapsController < ApplicationController
  skip_before_action :authenticate, :store_location

  def show
    host = ENV["APP_HOST"].to_s.strip.presence || "www.doshdeck.com"
    @site_url = "https://#{host}"
    @lastmod = Date.current.iso8601
    render layout: false, formats: :xml
  end
end
