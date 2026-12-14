# frozen_string_literal: true

module Admin
  # Recorded delays on a project: weather days actually lost, and later other kinds.
  class ProjectDelaysController < BaseController
    before_action :require_organization
    before_action :set_project

    def create
      delay = @project.delays.new(delay_params)

      if delay.save
        redirect_to admin_project_path(@project),
                    notice: "#{delay.kind_label} delay recorded: #{delay.days_label} — the forecast now reflects it."
      else
        redirect_to admin_project_path(@project), alert: delay.errors.full_messages.to_sentence
      end
    end

    def destroy
      delay = @project.delays.find(params[:id])
      delay.destroy
      redirect_to admin_project_path(@project), notice: "Delay removed — the forecast is back to the baseline."
    end

    private

    def require_organization
      return if current_organization

      redirect_to admin_root_path, alert: "Projects belong to an organization."
    end

    def set_project
      @project = current_organization.projects.find(params[:project_id])
    end

    def delay_params
      params.require(:project_delay)
            .permit(:kind, :label, :starts_on, :finishes_on, :days_lost, :scope, :trade_discipline_id, :method)
    end
  end
end
