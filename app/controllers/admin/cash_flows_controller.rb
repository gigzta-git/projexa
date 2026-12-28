# frozen_string_literal: true

module Admin
  # A project's cash flows: named views of the shared plan, each with its own
  # forecast stance. One is the default; the last one cannot be removed. Clients see
  # them read-only, like the rest of a project.
  class CashFlowsController < BaseController
    include ProjectSummaryGrid
    include LoadsProjectView

    skip_before_action :require_staff
    before_action :require_organization
    before_action :require_project_member_or_staff
    before_action :set_project
    before_action :set_cash_flow,
                  only: %i[ show summary cash_flow edit update destroy confirm_destroy make_default duplicate setup ]
    before_action :require_project_editor, except: %i[ show summary cash_flow ]
    before_action :require_cash_flow_manager, only: %i[ edit update destroy confirm_destroy make_default ]

    # The cash flow's own view: the whole project in this stance, with every detail
    # (trades, delays, variations, imports, reports) contained in it.
    def show
      remember_cash_flow(@cash_flow)
      load_project_view(@cash_flow)
    end

    # The trade × month Summary grid, scoped to this cash flow.
    def summary
      remember_cash_flow(@cash_flow)
      @summary_nested = true
      @percent = summary_percent_view?
      load_summary(params[:side] == "baseline" ? :baseline : :forecast)
      render "admin/projects/summary"
    end

    # The cash flow as a document: PDF for the client, CSV for a spreadsheet.
    def cash_flow
      remember_cash_flow(@cash_flow)
      result = CashFlowForecast.new(@project).call

      respond_to do |format|
        format.pdf do
          _timeframe, charts = Reporting::ChartRegistry.for_params(@project, params, cash_flow: @cash_flow, result: result)
          report = CashFlowReport.new(@project, cash_flow: @cash_flow, charts: charts, result: result)
          send_data report.render,
                    filename: report.filename,
                    type: "application/pdf",
                    disposition: "inline"
        end
        format.csv do
          send_data CashFlowCsv.generate(result),
                    filename: "#{@project.name.parameterize}-#{@cash_flow.name.parameterize}-cash-flow.csv",
                    type: "text/csv"
        end
      end
    end

    def new
      source = visible_cash_flows.ordered.first
      @first_cash_flow = visible_cash_flows.none?
      @wizard = @first_cash_flow
      @copy_from_cash_flows = visible_cash_flows.ordered.to_a
      @cash_flow = @project.cash_flows.new(
        forecast_stance: source&.forecast_stance || "balanced",
        contingency_pct: source ? source.contingency_pct : 2.5,
        include_provisional_sums: source ? source.include_provisional_sums : true
      )
    end

    def create
      @first_cash_flow = visible_cash_flows.none?
      @wizard = @first_cash_flow && params.dig(:cash_flow, :copy_from_cash_flow_id).blank?
      @copy_from_cash_flows = visible_cash_flows.ordered.to_a
      copy_from_id = params.dig(:cash_flow, :copy_from_cash_flow_id).presence
      @cash_flow = @project.cash_flows.new(cash_flow_params.merge(owner: Current.user))
      if @cash_flow.save
        if copy_from_id.present? && (source = visible_cash_flows.find_by(id: copy_from_id))
          CashFlowCopier.new(source: source, target: @cash_flow).call
        end
        audit!(@cash_flow, :created)
        if @wizard
          redirect_to setup_project_cash_flow_path(@project, @cash_flow, step: "workbook"),
                      notice: "Cash flow '#{@cash_flow.name}' created — next, import the trade list + budget."
        else
          redirect_to summary_project_cash_flow_path(@project, @cash_flow),
                      notice: "Cash flow '#{@cash_flow.name}' created — #{@cash_flow.stance_label}."
        end
      else
        render :new, status: :unprocessable_entity
      end
    end

    # One step of the guided setup for a new project's first cash flow: the workbook
    # (trade list + budget), then the project schedule. Both can be skipped and
    # imported later from the empty cash flow view or the Imports page.
    def setup
      @step = params[:step].to_s
      unless %w[workbook schedule].include?(@step)
        return redirect_to project_cash_flow_path(@project, @cash_flow), alert: "Unknown setup step."
      end

      remember_cash_flow(@cash_flow)
    end

    def update
      if @cash_flow.update(cash_flow_params)
        audit!(@cash_flow, :updated, metadata: audit_metadata)
        redirect_to summary_project_cash_flow_path(@project, @cash_flow),
                    notice: "Cash flow '#{@cash_flow.name}' updated."
      else
        render :edit, status: :unprocessable_entity
      end
    end

    # Copy this cash flow's plan into a new cash flow owned by the current user so a
    # shared/view-only flow can be edited independently.
    def duplicate
      source = @cash_flow
      copy = @project.cash_flows.new(
        name: unique_copy_name(source), forecast_stance: source.forecast_stance,
        contingency_pct: source.contingency_pct, include_provisional_sums: source.include_provisional_sums,
        owner: Current.user
      )
      CashFlow.transaction do
        copy.save!
        CashFlowCopier.new(source: source, target: copy).call
        audit!(copy, :created, metadata: { "duplicated_from_id" => source.id, "duplicated_from" => source.name })
      end
      remember_cash_flow(copy)
      redirect_to summary_project_cash_flow_path(@project, copy),
                  notice: "Duplicated '#{source.name}' as '#{copy.name}' — this copy is yours to edit."
    rescue ActiveRecord::RecordInvalid => e
      redirect_to project_cash_flow_path(@project, @cash_flow), alert: e.record.errors.full_messages.to_sentence
    end

    # Asking for the name to be typed makes deleting a deliberate act — nothing is
    # removed until it matches.
    def confirm_destroy
      @confirmation = ""
    end

    def destroy
      name = @cash_flow.name
      was_default = @cash_flow.default?
      @confirmation = params[:confirmation].to_s.strip
      unless @confirmation == name
        @confirmation_error = "Type \"#{name}\" exactly to confirm — nothing was deleted."
        return render :confirm_destroy, status: :unprocessable_entity
      end

      audit_metadata_for_delete = audit_metadata.merge("label" => @cash_flow.name)
      @cash_flow.destroy
      session.delete(:cash_flow_id) if session[:cash_flow_id].to_i == @cash_flow.id
      Current.cash_flow = nil
      AuditEvent.record!(auditable: @cash_flow, kind: :deleted, user: Current.user, metadata: audit_metadata_for_delete)
      remaining = visible_cash_flows.ordered.to_a
      message = "Cash flow '#{name}' removed."
      if remaining.empty?
        message += " Its plan data was removed with it — create a cash flow to start again."
      elsif was_default && (promoted = remaining.find(&:default?))
        message += " '#{promoted.name}' is now the default."
      end
      redirect_to project_path(@project), notice: message
    end

    def make_default
      @cash_flow.make_default!
      audit!(@cash_flow, :updated, metadata: audit_metadata.merge("default" => true))
      redirect_to summary_project_cash_flow_path(@project, @cash_flow),
                  notice: "'#{@cash_flow.name}' is now the default cash flow."
    end

    private

    def require_organization
      return if current_organization

      redirect_to admin_root_path, alert: "Projects belong to an organization."
    end

    def set_project
      @project = accessible_projects.find(params[:project_id])
    end

    def set_cash_flow
      @cash_flow = visible_cash_flows.find(params[:id])
    end

    def unique_copy_name(source)
      base = "#{source.name} (copy)"
      name = base
      counter = 2
      while CashFlow.where(project_id: @project.id, owner_id: Current.user.id, name: name).exists?
        name = "#{source.name} (copy #{counter})"
        counter += 1
      end
      name
    end

    def require_cash_flow_manager
      return if @cash_flow.shareable_by?(Current.user)

      redirect_to project_cash_flow_path(@project, @cash_flow),
                  alert: "Only the cash flow's owner or an admin can change it."
    end

    def cash_flow_params
      params.require(:cash_flow).permit(:name, :forecast_stance, :contingency_pct, :include_provisional_sums)
    end

    def audit_metadata
      meta = { "owner_id" => @cash_flow.owner_id }
      if Current.user&.staff? && @cash_flow.owner_id != Current.user.id
        meta["admin_override"] = true
        meta["owner_username"] = @cash_flow.owner&.username
      end
      meta
    end
  end
end
