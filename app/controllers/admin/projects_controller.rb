# frozen_string_literal: true

module Admin
  # A project's trade disciplines: the disciplines, the trades beneath them and the
  # money those trades carry. Org-scoped: an admin only ever sees their own.
  class ProjectsController < BaseController
    include Paginatable
    include ProjectSummaryGrid

    skip_before_action :require_staff
    before_action :require_organization
    before_action :require_project_member_or_staff
    before_action :require_admin_for_new_project, only: %i[ new create ]
    before_action :set_project, only: %i[ show overview edit update destroy confirm_destroy cash_flow import summary ]
    before_action :require_project_editor, only: %i[ edit update destroy import ]
    before_action :require_admin_for_project_settings, only: %i[ edit update ]
    before_action :require_admin_for_project_destroy, only: %i[ destroy confirm_destroy ]

    def index
      scope = accessible_projects.order(:name)
      @pagy, @projects = pagy(scope, page_key: "projects_page")
      project_ids = @projects.map(&:id)
      @cash_flows_by_project = CashFlow.where(project_id: project_ids)
                                       .visible_to(Current.user)
                                       .includes(:owner, cash_flow_shares: :user)
                                       .ordered.group_by(&:project_id)
      @cash_flow_counts = CashFlow.where(project_id: project_ids).group(:project_id).count
      @summaries = {}
      @projected_totals = {}
      @projects.each do |project|
        flows = @cash_flows_by_project[project.id] || []
        summary = flows.first ? flows.first.summary_data : {}
        @summaries[project] = summary
        @projected_totals[project.id] = flows.to_h do |cash_flow|
          [ cash_flow.id, ProjectForecast.projected_from_summary(cash_flow.summary_data, cash_flow) ]
        end
      end
    end

    # The project landing is the cash flow control overview: summarise the
    # current cash flow and send the PM to the report that needs attention, or
    # start the new-cash-flow wizard when there is none yet.
    def show
      visible_flow = remembered_cash_flow || visible_cash_flows(@project).ordered.first
      if visible_flow
        remember_cash_flow(visible_flow)
        redirect_to overview_project_path(@project)
      elsif Current.user.client?
        redirect_to projects_path, alert: "This project has no cash flow shared with you yet."
      else
        redirect_to new_project_cash_flow_path(@project)
      end
    end

    # Cash flow control: the read-only overview of the current cash flow — where
    # the forecast lands, the lowest cash point, the latest certificate and the
    # next actions worth checking.
    def overview
      @cash_flow = current_cash_flow
      if @cash_flow.nil?
        if Current.user.client?
          return redirect_to projects_path, alert: "This project has no cash flow shared with you yet."
        end
        return redirect_to new_project_cash_flow_path(@project)
      end
      remember_cash_flow(@cash_flow)
      @result = CashFlowForecast.new(@project).call
      @dashboard = CashFlowDashboard.new(@project, cash_flow: @cash_flow, result: @result)
    end

    def new
      @project = current_organization.projects.new(currency: current_organization.resolved_currency,
                                                  working_days: [ 1, 2, 3, 4, 5 ], data_date: Date.current)
    end

    def create
      @project = current_organization.projects.new(project_params)

      if @project.save
        audit!(@project, :created)
        redirect_to project_path(@project), notice: "Project '#{@project.name}' created with its standard trade disciplines."
      else
        render :new, status: :unprocessable_entity
      end
    end

    def edit
    end

    def update
      if @project.update(project_params)
        audit!(@project, :updated)
        redirect_to project_path(@project), notice: "Project updated."
      else
        render :edit, status: :unprocessable_entity
      end
    end

    # One import for the two files a client sends: the cash flow workbook (structure
    # and money) and the programme (dates). EITHER ORDER WORKS: the workbook is read
    # first when both arrive, and a programme that arrives before the workbook keeps
    # its activities until trades exist — the next workbook import dates them.
    # A file dropped in the wrong field is placed by its type rather than refused.
    def import
      if params[:setup_cash_flow_id].present?
        @setup_cash_flow = visible_cash_flows(@project).find_by(id: params[:setup_cash_flow_id])
      end
      @setup_step = params[:setup_step].presence_in(%w[workbook schedule]) || "workbook" if @setup_cash_flow

      if @setup_cash_flow
        workbook = params[:workbook]
        programme = params[:programme]
        moved = false
      else
        workbook, programme, moved = place_uploads(params[:workbook], params[:programme])
      end

      if workbook.blank? && programme.blank?
        if @setup_cash_flow
          return redirect_to import_landing_path, alert: "Choose the file for this step, or skip it for now."
        end
        return redirect_to import_landing_path,
                           alert: "Upload the cash flow workbook (.xlsx), the programme (.pdf or .xml), or both."
      end
      if workbook.present? && !workbook_file?(workbook)
        return redirect_to import_landing_path, alert: workbook_prompt(workbook)
      end
      if programme.present? && !programme_file?(programme)
        return redirect_to import_landing_path, alert: programme_prompt(programme)
      end

      # Everything the import writes happens in one transaction with the project row
      # locked: a bad file rolls the whole import back, and two imports cannot interleave.
      @project.with_lock { process_import(workbook, programme, moved) }
    rescue StandardError => e
      Rails.logger.warn "Import failed for project #{@project.id}: #{e.class}: #{e.message}"
      redirect_to import_landing_path, alert: "That file could not be read: #{e.message}"
    end

    def process_import(workbook, programme, moved)
      messages = []
      if workbook.present?
        result = TradeStructureImporter.from_xlsx(workbook.path, project: @project).result
        if result.trades.zero?
          return redirect_to import_landing_path,
                             alert: "That workbook had no trades in it — is it the cash flow workbook, with a " \
                                    "'Cash Flow' sheet?"
        end
        messages << "cash flow: #{result.trades} trades across " \
                    "#{@project.trade_disciplines.count} trade disciplines, " \
                    "total #{Money.new(@project.total_cents, @project.money_currency).format}"
      end

      if programme.present?
        result = ProgrammeImport.from_file(programme.path, project: @project.reload)
        if result.activities.zero?
          done = messages.any? ? "The cash flow was imported, but " : ""
          return redirect_to import_landing_path,
                             alert: "#{done}the programme had no tasks in it — is it the Microsoft Project " \
                                    "PDF printout or .xml export?"
        end
        if @project.trades.none?
          messages << "programme: #{result.activities} activities saved — import the cash flow workbook " \
                      "and the trades will be dated from it"
        else
          messages << "programme: #{result.activities} activities, " \
                      "#{result.dated_trades} of #{@project.trades.count} trades dated from the schedule"
        end
      elsif workbook.present? && @project.activities.dated.exists?
        # The programme was uploaded earlier; the trades exist now, so date them.
        linked = ProgrammeImport.link_existing(@project)
        if linked.dated_trades.positive?
          messages << "programme: #{linked.dated_trades} of #{@project.trades.count} trades dated from the " \
                      "programme already imported"
        end
      end

      report = record_import(workbook, programme)
      messages << "(files placed by their type)" if moved

      if report.uncorrelated?
        return redirect_to(@setup_cash_flow ? import_success_path : project_imports_path(@project),
                           alert: "Imported, but the programme could not be correlated with the cash flow: " \
                                  "none of the #{report.total_trades} trades matched an activity. " \
                                  "Give a trade a match pattern (Edit trade) or link activities by hand.")
      end

      notice = if @setup_cash_flow && @setup_step == "workbook" && workbook.present?
                 "Workbook imported — step 2 complete. Next, import the project schedule."
      else
                 "Imported — #{messages.join(' · ')}."
      end
      redirect_to import_success_path, notice: notice
    end
    private :process_import

    # Where a failed import returns to: the setup step during the wizard, else Imports.
    def import_landing_path
      if @setup_cash_flow
        setup_project_cash_flow_path(@project, @setup_cash_flow, step: @setup_step)
      else
        project_imports_path(@project)
      end
    end

    # A successful workbook step advances to the schedule step; the schedule step
    # finishes in the cash flow view. Without the wizard both land on Imports.
    def import_success_path
      if @setup_cash_flow
        if @setup_step == "workbook"
          setup_project_cash_flow_path(@project, @setup_cash_flow, step: "schedule")
        else
          summary_project_cash_flow_path(@project, @setup_cash_flow)
        end
      else
        project_imports_path(@project)
      end
    end

    # The trade × month cash flow grid: trades down the side, months across the
    # top, each cell the trade's money that month. Opens on the Forecast (delayed
    # trades, variations, confirmed certificates) with a Baseline switch where the
    # monthly values can be edited inline.
    def summary
      # No visible cash flow falls back to a neutral balanced view, never another
      # person's private cash flow settings.
      @cash_flow = current_cash_flow || CashFlow.new(name: CashFlow::DEFAULT_NAME, forecast_stance: "balanced")
      remember_cash_flow(@cash_flow)
      @summary_nested = false
      @percent = summary_percent_view?
      load_summary(params[:side] == "baseline" ? :baseline : :forecast)
    end

    # The cash flow as a document: PDF for the client, CSV for a spreadsheet.
    # The default cash flow's document; each cash flow has its own scoped copy.
    def cash_flow
      @cash_flow = current_cash_flow || CashFlow.new(name: CashFlow::DEFAULT_NAME, forecast_stance: "balanced")
      remember_cash_flow(@cash_flow)
      result = CashFlowForecast.new(@project).call

      respond_to do |format|
        format.pdf do
          report = CashFlowReport.new(@project, cash_flow: @cash_flow)
          send_data report.render,
                    filename: report.filename,
                    type: "application/pdf",
                    disposition: "inline"
        end
        format.csv do
          send_data CashFlowCsv.generate(result),
                    filename: "#{@project.name.parameterize}-cash-flow.csv",
                    type: "text/csv"
        end
      end
    end

    def confirm_destroy
      if CashFlow.where(project_id: @project.id).exists?
        return redirect_to edit_project_path(@project),
                           alert: "This project has cash flows — remove all of its cash flows before deleting the project."
      end

      @confirmation = ""
    end

    def destroy
      if CashFlow.where(project_id: @project.id).exists?
        return redirect_to edit_project_path(@project),
                           alert: "This project has cash flows — remove all of its cash flows before deleting the project."
      end

      name = @project.name
      @confirmation = params[:confirmation].to_s.strip
      unless @confirmation == name
        @confirmation_error = "Type \"#{name}\" exactly to confirm — nothing was deleted."
        return render :confirm_destroy, status: :unprocessable_entity
      end

      audit!(@project, :deleted)
      @project.destroy
      redirect_to projects_path, notice: "Project '#{name}' deleted."
    end

    private

    # A member works inside the projects shared with them; creating a brand-new
    # project stays with an organization admin.
    def require_admin_for_new_project
      return if Current.user&.staff?

      redirect_to projects_path, alert: "Only an organization admin can create projects."
    end

    # Project settings (name, client, currency, working days, forecast stance) are
    # the organization admin's; members keep working the project's trades, delays,
    # imports and certificates.
    def require_admin_for_project_settings
      return if Current.user&.staff?

      target = visible_cash_flows(@project).ordered.first
      redirect_to target ? project_cash_flow_path(@project, target) : projects_path,
                  alert: "Only an organization admin can change project settings."
    end

    def require_admin_for_project_destroy
      return if Current.user&.staff?

      redirect_to projects_path, alert: "Only an organization admin can remove projects."
    end

    # Projects belong to an organization; the platform super admin has none.
    def require_organization
      return if current_organization

      redirect_to admin_root_path, alert: "Projects belong to an organization — sign in as one of its admins."
    end

    def set_project
      @project = accessible_projects.find(params[:id])
    end

    # What the last upload did, kept so the project page can report it.
    def record_import(workbook, programme)
      trades = @project.trades.reload
      dated_ids = ActivityLink.distinct.pluck(:trade_id)
      unmatched = trades.where.not(id: dated_ids).order(:name).pluck(:name)

      import = @project.imports.create!(
        imported_by: Current.user,
        workbook_filename: workbook&.original_filename.to_s.presence,
        programme_filename: programme&.original_filename.to_s.presence,
        trades: workbook.present? ? trades.count : 0,
        activities: @project.activities.count,
        dated_trades: trades.where(id: dated_ids).count,
        total_trades: trades.count,
        unlinked_activities: programme.present? ? @project.activities.dated.where.missing(:activity_links).count : 0,
        unmatched_trades: unmatched,
        total_cents: @project.total_cents
      )
      attach_import_files(import, workbook, programme)
      import
    end

    # Keep the uploaded files on the import record, so the report can always be
    # traced back to the workbook and the programme it was read from.
    def attach_import_files(import, workbook, programme)
      attach_upload(import, :workbook, workbook) if workbook.present?
      attach_upload(import, :programme, programme) if programme.present?
    end

    def attach_upload(import, association, upload)
      import.public_send(association).attach(
        io: File.open(upload.path, "rb"),
        filename: upload.original_filename.to_s,
        content_type: upload.content_type.presence || "application/octet-stream"
      )
    end

    # Places each upload by its type when a swap is unambiguous — a programme in the
    # workbook field, a workbook in the programme field, or both swapped. Returns
    # [workbook, programme, moved].
    def place_uploads(workbook, programme)
      moved = false
      if workbook.present? && !workbook_file?(workbook) && programme.blank? && programme_file?(workbook)
        workbook, programme, moved = nil, workbook, true
      elsif programme.present? && !programme_file?(programme) && workbook.blank? && workbook_file?(programme)
        workbook, programme, moved = programme, nil, true
      elsif workbook.present? && programme.present? && programme_file?(workbook) && workbook_file?(programme)
        workbook, programme, moved = programme, workbook, true
      end
      [ workbook, programme, moved ]
    end

    def extension_of(upload)
      File.extname(upload.original_filename.to_s).downcase
    end

    def workbook_file?(upload) = extension_of(upload).in?(%w[.xlsx .xlsm])

    def programme_file?(upload) = extension_of(upload).in?(%w[.pdf .xml])

    # Says what the field wants and, when the file clearly belongs elsewhere, where.
    def workbook_prompt(upload)
      case extension_of(upload)
      when ".pdf", ".xml"
        "That file is a programme — put it in the Programme field. " \
          "The cash flow workbook has to be the .xlsx spreadsheet."
      else
        "The cash flow workbook has to be the .xlsx spreadsheet with the 'Cash Flow' sheet — " \
          "'#{upload.original_filename}' is not one."
      end
    end

    def programme_prompt(upload)
      if extension_of(upload).in?(%w[.xlsx .xlsm])
        "That file is a spreadsheet — put it in the Cash flow workbook field. " \
          "The programme has to be the .pdf printout or Microsoft Project .xml export."
      else
        "The programme has to be the .pdf printout or Microsoft Project .xml export — " \
          "'#{upload.original_filename}' is not one."
      end
    end

    def project_params
      permitted = params.require(:project).permit(:name, :client_name, :currency, :data_date, working_days: [])
      permitted[:working_days] = Array(permitted[:working_days]).reject(&:blank?).map(&:to_i)
      permitted
    end
  end
end
