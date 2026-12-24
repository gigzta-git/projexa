# frozen_string_literal: true

module Admin
  # Lets an organization's admin manage settings for their OWN organization
  # (display timezone and logo). Scoped to the current user's org — an
  # organization admin can never touch another org.
  class OrganizationSettingsController < BaseController
    before_action :require_company_admin

    def edit
      @organization = current_organization
    end

    def update
      @organization = current_organization
      if @organization.update(organization_settings_params)
        audit!(@organization, :updated)
        redirect_to edit_admin_organization_settings_path, notice: "Settings updated."
      else
        render :edit, status: :unprocessable_entity
      end
    end

    private

    def organization_settings_params
      params.require(:organization).permit(:name, :time_zone, :currency, :logo, :remove_logo, :require_two_factor)
    end
  end
end
