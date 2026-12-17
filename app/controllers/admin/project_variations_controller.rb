# frozen_string_literal: true

module Admin
  # Approved additions and variations: description, signed cost, the window its cost
  # spreads over and whether it holds or extends the project's PC date. Editing is
  # for admins and members; clients see the list read-only.
  class ProjectVariationsController < BaseController
    include LoadsVariationPage

    skip_before_action :require_staff
    before_action :require_organization
    before_action :require_project_member_or_staff
    before_action :set_project
    before_action :set_variation, only: %i[ show edit update destroy ]
    # Clients may read a variation's page; changing it is for editors.
    before_action :require_project_editor, except: :show

    def show
      load_variation_page
    end

    def create
      variation = @project.project_variations.new(variation_params)
      unless assign_amount(variation)
        return redirect_to after_variation_path, alert: variation.errors.full_messages.to_sentence
      end

      if variation.save
        redirect_to after_variation_path,
                    notice: "Variation '#{variation.description}' added — #{variation.effect_label}."
      else
        redirect_to after_variation_path, alert: variation.errors.full_messages.to_sentence
      end
    end

    def edit
      @amount = format_amount(@variation.amount_cents)
    end

    def update
      attributes = variation_params
      if @variation.has_activities?
        # The amount and window come from the activities; only the description and
        # the PC-date effect are edited here.
        @variation.assign_attributes(attributes.except(:starts_on, :finishes_on))
        if @variation.save
          redirect_to after_variation_path, notice: "Variation '#{@variation.description}' updated."
        else
          render :edit, status: :unprocessable_entity
        end
        return
      end

      @variation.assign_attributes(attributes)
      unless assign_amount(@variation)
        @amount = params.dig(:project_variation, :amount)
        render :edit, status: :unprocessable_entity
        return
      end

      if @variation.save
        redirect_to after_variation_path, notice: "Variation '#{@variation.description}' updated."
      else
        @amount = format_amount(@variation.amount_cents)
        render :edit, status: :unprocessable_entity
      end
    end

    def destroy
      description = @variation.description
      @variation.destroy
      redirect_to after_variation_path, notice: "Variation '#{description}' removed — the forecast no longer includes it."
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
      @variation = @project.project_variations.find(params[:id])
    end

    def variation_params
      params.require(:project_variation).permit(:description, :starts_on, :finishes_on, :effect)
    end

    # The form sends the amount as typed ("85,000" or "-12,500.50"); parse it to
    # cents here and let the model validate it from there.
    def assign_amount(variation)
      cents = MoneySplitter.to_cents(params.dig(:project_variation, :amount))
      if cents.nil?
        variation.errors.add(:base, "The amount could not be read — enter a number such as 85,000 " \
                                    "(negative for an omission or credit).")
        return false
      end

      variation.amount_cents = cents
      true
    end

    def after_variation_path
      project_home_path(open: "variations", anchor: "variations")
    end

    def format_amount(cents)
      format("%.2f", cents.to_i / 100.0)
    end
  end
end
