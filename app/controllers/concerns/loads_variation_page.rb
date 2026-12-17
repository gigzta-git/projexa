# frozen_string_literal: true

# Everything a variation's page shows: its activities and the add form. Shared by
# ProjectVariationsController#show and the activity form, which re-renders the page
# with its errors.
module LoadsVariationPage
  extend ActiveSupport::Concern

  private

  def load_variation_page
    @activities = @variation.variation_activities.order(:starts_on, :id).to_a
    @variation_activity ||= @variation.variation_activities.new(activity_defaults)
  end

  # The first activity starts from the variation's own amount (as a positive cost) and
  # window, so adding it changes nothing until edited; later ones start at zero cost
  # in the same window.
  def activity_defaults
    first = VariationActivity.where(project_variation_id: @variation.id).none?
    starts = @variation.starts_on || Date.current
    {
      name: nil,
      amount_cents: first ? @variation.amount_cents.to_i.abs : 0,
      starts_on: starts,
      finishes_on: @variation.finishes_on || starts,
      spread: "even"
    }
  end
end
