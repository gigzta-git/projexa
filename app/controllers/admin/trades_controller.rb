# frozen_string_literal: true

module Admin
  # Adding and editing the trades a Trade Discipline carries, with the money each
  # one spreads across the project's months.
  class TradesController < BaseController
    include ProjectSummaryGrid
    include LoadsTradePage

    skip_before_action :require_staff
    before_action :require_organization
    before_action :require_project_member_or_staff
    before_action :set_project
    before_action :set_trade, only: %i[ show edit update destroy adjust_month ]
    before_action :require_project_editor, only: %i[ new create edit update destroy adjust_month ]

    def show
      load_trade_page
    end

    def new
      @trade = @project.trades.new(starts_on: Date.current)
      @disciplines = @project.trade_disciplines.ordered
    end

    def create
      @trade = @project.trades.new(trade_params)
      @trade.origin = "client"

      saved = false
      @trade.transaction do
        saved = @trade.save && lay_down_cost(@trade)
        raise ActiveRecord::Rollback unless saved
      end

      if saved
        audit!(@trade, :created)
        redirect_to project_home_path, notice: "Trade '#{@trade.name}' added."
      else
        @trade.valid? if @trade.persisted?
        @disciplines = @project.trade_disciplines.ordered
        render :new, status: :unprocessable_entity
      end
    end

    def edit
      load_trade_form
    end

    def update
      attributes = trade_params
      # A trade with its own activities takes its dates from them, so dates posted
      # back do not override the span.
      attributes = attributes.except(:starts_on, :finishes_on) if @trade.own_activities?
      @trade.assign_attributes(attributes)

      saved = false
      @trade.transaction do
        saved = @trade.save && lay_down_cost(@trade)
        raise ActiveRecord::Rollback unless saved
      end

      if saved
        audit!(@trade, :updated)
        redirect_to project_home_path, notice: "Trade '#{@trade.name}' updated."
      else
        load_trade_form
        render :edit, status: :unprocessable_entity
      end
    end

    def destroy
      name = @trade.name
      audit!(@trade, :deleted)
      @trade.destroy
      redirect_to project_home_path, notice: "Trade '#{name}' removed."
    end

    # One cell of the Summary grid: set a trade's cash for a single month without
    # touching the other months. A single on-date lump converts to monthly rows the
    # first time a cell is edited.
    def adjust_month
      if params[:cash_flow_id].present?
        @summary_cash_flow = visible_cash_flows(@project).find_by(id: params[:cash_flow_id])
      end
      @summary_nested = @summary_cash_flow.present?
      @cash_flow = @summary_cash_flow

      @summary_side = params[:side].to_s == "forecast" ? :forecast : :baseline

      month = parse_month(params[:month])
      if month.nil?
        return redirect_to summary_return_path, alert: "Choose a month to adjust."
      end
      if month < Date.current.beginning_of_month
        return redirect_to summary_return_path,
                           alert: "Past months are locked — #{month.strftime('%b %Y')} can no longer be edited."
      end

      if @trade.own_activities?
        return redirect_to summary_return_path,
                           alert: "This trade's cash comes from its activities — edit them on the trade page."
      end

      raw = params[:amount].to_s.strip
      cents = raw.blank? ? 0 : MoneySplitter.to_cents(raw)
      if cents.nil?
        return redirect_to summary_return_path,
                           alert: "That amount could not be read — enter a number such as 140,000."
      end

      @trade.adjust_month!(month: month, amount_cents: cents)
      audit!(@trade, :updated, metadata: { "month" => month.iso8601, "amount_cents" => cents })

      respond_to do |format|
        format.turbo_stream do
          @percent = false
          load_summary(@summary_side)
          @edited_cell = { trade_id: @trade.id, month: month }
          discipline = @trade.trade_discipline
          trades = @trades_by_discipline[discipline.id] || []
          # Only the pieces a Baseline cell edit can move: the tiles, the edited trade
          # row, its discipline subtotal row and the totals footer. The grid, its scroll
          # container and the rest of the page are left untouched, so nothing jumps.
          render turbo_stream: [
            turbo_stream.replace("summary-alerts", partial: "admin/projects/summary_alerts"),
            turbo_stream.replace("summary-tiles", partial: "admin/projects/summary_tiles"),
            turbo_stream.replace("summary-trade-#{@trade.id}",
                                 partial: "admin/projects/summary_trade_row",
                                 locals: { trade: @trade, refocus: params[:refocus] == "1" }),
            turbo_stream.replace("summary-discipline-#{discipline.id}",
                                 partial: "admin/projects/summary_discipline_row",
                                 locals: { discipline: discipline, trades: trades }),
            turbo_stream.replace("summary-totals", partial: "admin/projects/summary_totals_row")
          ]
        end
        format.html { redirect_to summary_return_path }
      end
    end

    private

    def require_organization
      return if current_organization

      redirect_to admin_root_path, alert: "Projects belong to an organization."
    end

    def set_project
      @project = accessible_projects.find(params[:project_id])
    end

    # The Summary grid of the open cash flow when the edit came from it, otherwise
    # the project's default Summary.
    def summary_return_path
      if @summary_cash_flow
        summary_project_cash_flow_path(@project, @summary_cash_flow, side: @summary_side.to_s)
      elsif @summary_side == :forecast
        summary_project_path(@project)
      else
        summary_project_path(@project, side: "baseline")
      end
    end

    def set_trade
      @trade = @project.trades.find(params[:id])
    end

    # A trade's money is entered as one total plus how it should sit in time:
    # evenly across the months it spans, or a single amount on a date. Changing
    # the trade's start or finish re-spreads the existing total over the new span
    # (the same Extend PC Date behaviour as a recorded delay), so the end date and
    # the cash move out together even when no new amount is typed.
    def load_trade_form
      @disciplines = @project.trade_disciplines.ordered
      @amount = @trade.own_activities? && @trade.budget_cents ? @trade.budget_cents : @trade.total_cents
      @spread = trade_spread(@trade)
      @occurs_on = @trade.occurs_on || @trade.trade_costs.maximum(:occurs_on)
    end

    def lay_down_cost(trade)
      return lay_down_activity_cost(trade) if trade.own_activities?

      raw = params.dig(:trade, :amount)
      if raw.blank?
        return true unless dates_changed?(trade)

        total = trade.total_cents
        return true if total.zero?

        spread = params.dig(:trade, :spread).present? ? requested_spread : trade_spread(trade)
        return lay_down(trade, total, spread, reset_budget: false)
      end

      amount = MoneySplitter.to_cents(raw)
      if amount.nil?
        trade.errors.add(:base, "The amount could not be read — enter a number such as 1,250,000.")
        return false
      end

      lay_down(trade, amount, requested_spread)
    end

    # A trade with its own activities keeps its total as the cap: the activities hold
    # their money and whatever they leave unclaimed is relayed on the trade's shape.
    def lay_down_activity_cost(trade)
      raw = params.dig(:trade, :amount)
      if raw.present?
        amount = MoneySplitter.to_cents(raw)
        if amount.nil? || amount.negative?
          trade.errors.add(:base, "The amount could not be read — enter a number such as 1,250,000.")
          return false
        end
        trade.budget_cents = amount
      end
      trade.spread = requested_spread if params.dig(:trade, :spread).present?
      trade.occurs_on = parse_date(params.dig(:trade, :occurs_on)) if trade.spread == "on_date"
      return false unless trade.save

      trade.relay_activity_costs!
      true
    end

    def lay_down(trade, amount, spread, reset_budget: true)
      if spread == "on_date"
        raw_date = params.dig(:trade, :occurs_on).presence
        date = parse_date(raw_date)
        date ||= trade.trade_costs.maximum(:occurs_on) if raw_date.blank?
        if date.nil?
          trade.errors.add(:base, "A date is needed for a whole-of-project amount.")
          return false
        end
        trade.set_cost!(amount_cents: amount, spread: "on_date", occurs_on: date, reset_budget: reset_budget)
      else
        trade.set_cost!(amount_cents: amount, spread: spread, reset_budget: reset_budget)
      end
      true
    end

    def dates_changed?(trade)
      trade.persisted? && trade.starts_on.present? && trade.finishes_on.present? &&
        (trade.saved_change_to_attribute?(:starts_on) || trade.saved_change_to_attribute?(:finishes_on))
    end

    # The spread a trade currently uses, for re-spreading it without a new amount.
    def trade_spread(trade)
      trade.spread.presence ||
        (trade.trade_costs.map(&:basis).uniq == [ "project_total" ] ? "on_date" : "even")
    end

    # Whatever the form posted, mapped onto a spread the trade knows. An unknown
    # value (an old "monthly") falls back to the even spread.
    def requested_spread
      requested = params.dig(:trade, :spread).to_s
      Trade::SPREADS.include?(requested) ? requested : "even"
    end

    def parse_date(value)
      Date.parse(value.to_s)
    rescue ArgumentError, TypeError
      nil
    end

    def parse_month(value)
      Date.iso8601(value.to_s).beginning_of_month
    rescue ArgumentError, TypeError
      nil
    end

    def trade_params
      params.require(:trade).permit(:trade_discipline_id, :name, :starts_on, :finishes_on, :activity_pattern)
    end
  end
end
