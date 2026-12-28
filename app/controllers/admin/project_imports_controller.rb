# frozen_string_literal: true

module Admin
  # The import report: what the latest import brought in, the trades the programme
  # could not match and the activities left unlinked — and the fixes for them right
  # here: editing a trade's match pattern (which re-matches it) or linking an
  # activity to a trade by hand.
  class ProjectImportsController < BaseController
    skip_before_action :require_staff
    before_action :require_organization
    before_action :require_project_member_or_staff
    before_action :set_project
    before_action :require_project_editor, only: %i[ match_trade link_activity ]

    def index
      load_imports
      @report = @imports.first
      prepare_report
    end

    def show
      load_imports
      @report = @project.imports.find(params[:id])
      prepare_report
    end

    # Save a trade's match pattern and immediately re-run the match against the
    # programme already imported — no file upload needed.
    def match_trade
      trade = @project.trades.find(params[:trade_id])
      trade.update!(activity_pattern: params[:activity_pattern].to_s.strip.presence)

      if trade.manually_linked?
        return redirect_to return_to_report,
                           notice: "'#{trade.name}' is linked by hand — its dates stay as they are."
      end

      matched = ProgrammeImport.rematch_trade(trade)
      if matched.positive?
        redirect_to return_to_report,
                    notice: "Matched #{matched} #{'activity'.pluralize(matched)} to '#{trade.name}' — " \
                            "its dates now come from the programme."
      else
        redirect_to return_to_report,
                    alert: "Match pattern saved for '#{trade.name}', but no programme activity matched it. " \
                           "Try another word."
      end
    end

    # Link one of the programme's unlinked activities to a trade by hand.
    def link_activity
      activity = @project.activities.dated.find(params[:activity_id])
      if params[:trade_id].blank?
        return redirect_to project_imports_path(@project, anchor: "unlinked"),
                           alert: "Choose a trade to link '#{activity.name}' to."
      end
      trade = @project.trades.find(params[:trade_id])

      trade.claim_manual_links!
      link = trade.activity_links.find_or_initialize_by(activity: activity)
      link.origin = "manual"
      link.save!
      trade.apply_activity_dates!

      redirect_to project_imports_path(@project, anchor: "unlinked"),
                  notice: "Linked '#{activity.name}' to '#{trade.name}' — the trade's dates now come from its activities."
    end

    private

    def require_organization
      return if current_organization

      redirect_to admin_root_path, alert: "Projects belong to an organization."
    end

    def set_project
      @project = accessible_projects.find(params[:project_id])
    end

    def plan_owner
      Current.cash_flow || @project.cash_flows.order(:id).first
    end

    def load_imports
      @imports = plan_owner ? plan_owner.imports.latest_first.includes(:imported_by).to_a : []
      # The files currently in use come from the latest import carrying each kind,
      # which may be different imports when the workbook and programme were uploaded
      # in separate steps (e.g. the first-cash-flow setup wizard).
      @workbook_import = @imports.find { |import| import.workbook_filename.present? }
      @programme_import = @imports.find { |import| import.programme_filename.present? }
    end

    # Where a fix sends the client back to: the report they were reading.
    def return_to_report
      import = @project.imports.find_by(id: params[:import_id])
      import ? project_import_path(@project, import) : project_imports_path(@project)
    end

    def prepare_report
      @unmatched_rows = @report ? unmatched_rows(@report) : []
      prepare_unlinked_activities
      owner = plan_owner
      @live_dated = owner ? owner.trades.joins(:activity_links).distinct.count : 0
      @live_trades = owner ? owner.trades.count : 0
    end

    # The unmatched trade names resolved to the project's current trades, grouped by
    # discipline so the list reads like the trade structure. A name whose trade has
    # since been renamed or removed is still listed, just without a link.
    def unmatched_rows(report)
      names = Array(report.unmatched_trades)
      return [] if names.empty?

      owner = plan_owner
      return names.map { |name| { name: name, trade: nil } } unless owner

      trades = owner.trades.includes(:trade_discipline).where(name: names).to_a
      rows = trades.map { |trade| { trade: trade } }
      (names - trades.map(&:name)).each { |name| rows << { name: name, trade: nil } }
      rows.sort_by do |row|
        trade = row[:trade]
        if trade
          [ trade.trade_discipline.position, trade.trade_discipline.name, trade.name ]
        else
          [ Float::INFINITY, "", row[:name] ]
        end
      end
    end

    def prepare_unlinked_activities
      owner = plan_owner
      unless owner
        @activity_query = params[:activity_query].to_s.strip
        @unlinked_count = 0
        @unlinked_activities = []
        @linkable_trades = []
        return
      end
      unlinked = owner.activities.dated.where(summary: false).where.missing(:activity_links)
      @activity_query = params[:activity_query].to_s.strip
      @unlinked_count = unlinked.count
      scope = unlinked
      if @activity_query.present?
        scope = scope.where("lower(name) LIKE ?", "%#{@activity_query.downcase}%")
      end
      @unlinked_activities = scope.order(:starts_on, :position).limit(50).to_a
      @linkable_trades = owner.trades.includes(:trade_discipline).to_a
                                .sort_by { |t| [ t.trade_discipline.position, t.trade_discipline.name, t.name ] }
    end
  end
end
