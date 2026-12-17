# frozen_string_literal: true

module Admin
  # The variation's own costed, dated activities: its amount is their total (the
  # variation's sign decides addition or omission) and its window spans their dates.
  # Clients see them read-only, like the variation.
  class VariationActivitiesController < BaseController
    include LoadsVariationPage

    skip_before_action :require_staff
    before_action :require_organization
    before_action :require_project_member_or_staff
    before_action :set_project
    before_action :set_variation
    before_action :set_activity, only: %i[ edit update destroy ]
    before_action :require_project_editor

    def create
      @variation_activity = @variation.variation_activities.new(activity_params)
      if assign_amount(@variation_activity) && @variation_activity.save
        audit!(@variation_activity, :created)
        redirect_to project_variation_path(@project, @variation),
                    notice: "Activity '#{@variation_activity.name}' added to this variation."
      else
        load_variation_page
        render "admin/project_variations/show", status: :unprocessable_entity
      end
    end

    def update
      @variation_activity.assign_attributes(activity_params)
      unless assign_amount(@variation_activity)
        render :edit, status: :unprocessable_entity
        return
      end

      if @variation_activity.save
        audit!(@variation_activity, :updated)
        redirect_to project_variation_path(@project, @variation), notice: "Activity '#{@variation_activity.name}' updated."
      else
        render :edit, status: :unprocessable_entity
      end
    end

    def destroy
      name = @variation_activity.name
      audit!(@variation_activity, :deleted)
      @variation_activity.destroy!
      redirect_to project_variation_path(@project, @variation), notice: "Activity '#{name}' removed."
    end

    private

    def require_organization
      return if current_organization

      redirect_to admin_root_path, alert: "Projects belong to an organization."
    end

    def set_project
      @project = accessible_projects.find(params[:project_id])
    end

    def set_variation
      @variation = @project.project_variations.find(params[:variation_id])
    end

    def set_activity
      @variation_activity = @variation.variation_activities.find(params[:id])
    end

    def activity_params
      params.require(:variation_activity).permit(:name, :starts_on, :finishes_on, :spread, :occurs_on)
    end

    # The form sends the cost as typed ("1,250,000"); parse it to cents here and let
    # the model validate it from there.
    def assign_amount(activity)
      raw = params.dig(:variation_activity, :amount)
      activity.amount = raw.to_s
      cents = MoneySplitter.to_cents(raw)
      if cents.nil?
        activity.errors.add(:base, "The cost could not be read — enter a number such as 1,250,000.")
        return false
      end

      activity.amount_cents = cents
      true
    end
  end
end
