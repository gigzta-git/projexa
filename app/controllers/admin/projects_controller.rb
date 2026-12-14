# frozen_string_literal: true

module Admin
  # A project's trade structure: the disciplines, the trades beneath them and the
  # money those trades carry. Org-scoped: an admin only ever sees their own.
  class ProjectsController < BaseController
    before_action :require_organization
    before_action :set_project, only: %i[ show edit update destroy cash_flow import ]

    def index
      @projects = current_organization.projects.order(:name).to_a
      @forecasts = @projects.index_with { |project| ProjectForecast.for(project, side: :forecast) }
    end

    def show
      @disciplines = @project.trade_disciplines.ordered
      @result = CashFlowForecast.new(@project).call
      @total_cents = @project.total_cents
      @delays = @project.delays.ordered_by_start
      @forecast = ProjectForecast.for(@project, result: @result, side: :forecast)
      @programme_trades = @project.trades.joins(:trade_activities).distinct.count
      @delay = @project.delays.new(kind: "weather", scope: "project", method: "stretch", days_lost: 1,
                                   starts_on: Date.current, finishes_on: Date.current)
      @last_import = @project.imports.first
    end

    def new
      @project = current_organization.projects.new(currency: "AUD", working_days: [ 1, 2, 3, 4, 5 ],
                                                  data_date: Date.current)
    end

    def create
      @project = current_organization.projects.new(project_params)

      if @project.save
        audit!(@project, :created)
        redirect_to admin_project_path(@project), notice: "Project '#{@project.name}' created with its standard trade disciplines."
      else
        render :new, status: :unprocessable_entity
      end
    end

    def edit
    end

    def update
      if @project.update(project_params)
        audit!(@project, :updated)
        redirect_to admin_project_path(@project), notice: "Project updated."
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
      workbook, programme, moved = place_uploads(params[:workbook], params[:programme])

      if workbook.blank? && programme.blank?
        return redirect_to admin_project_path(@project),
                           alert: "Upload the cash flow workbook (.xlsx), the programme (.pdf or .xml), or both."
      end
      if workbook.present? && !workbook_file?(workbook)
        return redirect_to admin_project_path(@project), alert: workbook_prompt(workbook)
      end
      if programme.present? && !programme_file?(programme)
        return redirect_to admin_project_path(@project), alert: programme_prompt(programme)
      end

      messages = []
      if workbook.present?
        result = TradeStructureImporter.from_xlsx(workbook.path, project: @project).result
        if result.trades.zero?
          return redirect_to admin_project_path(@project),
                             alert: "That workbook had no trades in it — is it the cash flow workbook, with a " \
                                    "'Cash Flow' sheet?"
        end
        messages << "cash flow: #{result.trades} trades across " \
                    "#{@project.trade_disciplines.count} trade disciplines, " \
                    "total #{Money.new(@project.total_cents, @project.currency).format}"
      end

      if programme.present?
        result = ProgrammeImport.from_file(programme.path, project: @project.reload)
        if result.activities.zero?
          done = messages.any? ? "The cash flow was imported, but " : ""
          return redirect_to admin_project_path(@project),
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
        return redirect_to admin_project_path(@project),
                           alert: "Imported, but the programme could not be correlated with the cash flow: " \
                                  "none of the #{report.total_trades} trades matched an activity. " \
                                  "Give a trade a match pattern (Edit trade) or link activities by hand."
      end

      redirect_to admin_project_path(@project), notice: "Imported — #{messages.join(' · ')}."
    rescue StandardError => e
      Rails.logger.warn "Import failed for project #{@project.id}: #{e.class}: #{e.message}"
      redirect_to admin_project_path(@project), alert: "That file could not be read: #{e.message}"
    end

    # The cash flow as a document: PDF for the client, CSV for a spreadsheet.
    def cash_flow
      result = CashFlowForecast.new(@project).call

      respond_to do |format|
        format.pdf do
          report = CashFlowReport.new(@project)
          send_data report.render,
                    filename: report.filename,
                    type: "application/pdf",
                    disposition: "inline"
        end
        format.csv do
          send_data cash_flow_csv(@project, result),
                    filename: "#{@project.name.parameterize}-cash-flow.csv",
                    type: "text/csv"
        end
      end
    end

    def destroy
      name = @project.name
      audit!(@project, :deleted)
      @project.destroy
      redirect_to admin_projects_path, notice: "Project '#{name}' deleted."
    end

    private

    # Projects belong to an organization; the platform super admin has none.
    def require_organization
      return if current_organization

      redirect_to admin_root_path, alert: "Projects belong to an organization — sign in as one of its admins."
    end

    def set_project
      @project = current_organization.projects.find(params[:id])
    end

    # What the last upload did, kept so the project page can report it.
    def record_import(workbook, programme)
      trades = @project.trades.reload
      dated_ids = TradeActivity.distinct.pluck(:trade_id)
      unmatched = trades.where.not(id: dated_ids).order(:name).limit(60).pluck(:name)

      @project.imports.create!(
        imported_by: Current.user,
        workbook_filename: workbook&.original_filename.to_s.presence,
        programme_filename: programme&.original_filename.to_s.presence,
        trades: workbook.present? ? trades.count : 0,
        activities: @project.activities.count,
        dated_trades: trades.where(id: dated_ids).count,
        total_trades: trades.count,
        unlinked_activities: programme.present? ? @project.activities.dated.where.missing(:trade_activities).count : 0,
        unmatched_trades: unmatched,
        total_cents: @project.total_cents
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

    def cash_flow_csv(project, result)
      CSV.generate do |csv|
        csv << [ "Month", "Baseline", "Forecast", "Change", "Cumulative forecast" ]
        running = 0
        result.months.each do |month|
          base = result.baseline_by_month[month]
          forecast = result.forecast_by_month[month]
          running += forecast
          csv << [ month.strftime("%Y-%m"), base, forecast, forecast - base, running ]
        end
        csv << [ "Total", result.baseline_total_cents, result.forecast_total_cents,
                 result.delta_total_cents, running ]
      end
    end

    def project_params
      permitted = params.require(:project).permit(:name, :client_name, :currency, :data_date, :forecast_stance,
                                                  :contingency_pct, :include_provisional_sums, working_days: [])
      # Choosing a stance sets its allowance; "custom" keeps the submitted numbers.
      if (preset = Project::STANCES[permitted[:forecast_stance].to_s])
        permitted[:contingency_pct] = preset["contingency_pct"]
        permitted[:include_provisional_sums] = preset["include_provisional_sums"]
      end
      permitted[:working_days] = Array(permitted[:working_days]).reject(&:blank?).map(&:to_i)
      permitted
    end
  end
end
