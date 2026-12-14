# frozen_string_literal: true

module PaginationHelper
  # A compact prev/next pager with a result range, styled to match the app.
  # Renders nothing when there is at most one page, so short lists stay clean.
  #
  #   <%= pagination_nav @pagy, label: "intakes" %>
  def pagination_nav(pagy, label: "results")
    return if pagy.nil?

    last = pagy.last.to_i
    return if last <= 1

    content_tag(:nav, class: "flex flex-col sm:flex-row items-center justify-between gap-3 pt-4",
                aria: { label: "Pagination" }) do
      safe_join([
        content_tag(:p, "Showing #{pagy.from}–#{pagy.to} of #{pagy.count} #{label}",
                    class: "text-xs text-app-muted"),
        content_tag(:div, class: "flex items-center gap-1.5") do
          safe_join([
            page_link(pagy, pagy.previous, "← Prev"),
            content_tag(:span, "Page #{pagy.page} of #{last}", class: "px-2 text-xs font-semibold text-app-text"),
            page_link(pagy, pagy.next, "Next →")
          ])
        end
      ])
    end
  end

  private

  def page_link(pagy, page_number, text)
    classes = "px-3 py-1.5 rounded-lg text-xs font-semibold border transition"

    if page_number.present?
      link_to text, pagy.page_url(page_number),
              class: "#{classes} bg-app-surface border-app-border text-app-text hover:border-brand/40 hover:text-brand-strong"
    else
      content_tag(:span, text,
                  class: "#{classes} bg-app-bg border-app-border text-app-muted/60 cursor-not-allowed",
                  aria: { disabled: true })
    end
  end
end
