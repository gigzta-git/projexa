# frozen_string_literal: true

# The public XML sitemap: the landing page is the only indexable page; the
# signed-in application is private and marked noindex.
class SitemapsController < ApplicationController
  skip_before_action :authenticate, :store_location

  def show
    host = ENV["APP_HOST"].to_s.strip.presence || "www.doshdeck.com"
    @site_url = "https://#{host}"
    @lastmod = Date.current.iso8601
    @urls = [
      { path: "/", changefreq: "weekly", priority: "1.0" },
      { path: "/demo/cash-flow-report", changefreq: "monthly", priority: "0.7" },
      { path: "/demo/monthly-cash-flow-forecast", changefreq: "monthly", priority: "0.7" },
      { path: "/demo/schedule-gantt", changefreq: "monthly", priority: "0.7" },
      { path: "/terms", changefreq: "yearly", priority: "0.3" },
      { path: "/privacy", changefreq: "yearly", priority: "0.3" },
      { path: "/refunds", changefreq: "yearly", priority: "0.3" },
      { path: "/contact", changefreq: "yearly", priority: "0.4" }
    ]
    render layout: false, formats: :xml
  end
end
