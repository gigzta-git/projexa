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
    before_action :require_project_editor, only: %i[ new create edit update destroy ]
    before_action :require_summary_cell_editor, only: %i[ adjust_month ]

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
      @return_to = safe_return_to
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
      @percent = params[:mode].to_s == "percent"

      month = parse_month(params[:month])
      if month.nil?
        return redirect_to summary_return_path, alert: "Choose a month to adjust."
      end

      result = CashFlowForecast.new(@project).call
      current_month = Date.current.beginning_of_month
      past_month = month < current_month
      certified_month = result.certified_actual_by_month.key?(month)
      claimed_month = @summary_side == :forecast && result.claimed_months_for_trade(@trade.id).include?(month)
      if claimed_month
        return redirect_to summary_return_path,
                           alert: "#{month.strftime('%b %Y')} shows the progress claim's claimed amount — " \
                                  "edit the progress claim to change it."
      end
      restricted_month = past_month || certified_month
      unless Current.user&.staff?
        if restricted_month
          label = past_month ? "Past months are locked" : "Certified months are locked"
          return redirect_to summary_return_path,
                             alert: "#{label} for your role — #{month.strftime('%b %Y')} can no longer be edited."
        end
      end
      if @percent && restricted_month
        return redirect_to summary_return_path,
                           alert: "Percentage editing applies only to the remaining uncertified months — " \
                                  "switch to Amounts to edit #{past_month ? 'past' : 'certified'} months."
      end

      if @trade.own_activities? && !@percent
        return redirect_to summary_return_path,
                           alert: "This trade's cash comes from its activities — edit them on the trade page, " \
                                  "or use Percentage view to adjust its monthly split."
      end

      raw = params[:amount].to_s.strip
      if @percent
        percentage = parse_percent(raw)
        if percentage.nil?
          return redirect_to summary_return_path,
                             alert: "That percentage could not be read — enter a number between 0 and 100 such as 12.5%."
        end
        row = result.rows.find { |entry| entry.trade.id == @trade.id }
        series = row ? (@summary_side == :baseline ? row.baseline : row.forecast) : {}
        certified_months = result.certified_actual_by_month.keys
        percentage_months = result.months.select { |entry| entry >= current_month && !certified_months.include?(entry) }
        claimed_months = @summary_side == :forecast ? result.claimed_months_for_trade(@trade.id).to_a : []
        total_cents = (percentage_months - claimed_months).sum { |entry| series.fetch(entry, 0).to_i }
        if total_cents.zero? && !percentage.zero?
          return redirect_to summary_return_path,
                             alert: "This trade's remaining uncertified forecast is zero — a percentage cannot be applied."
        end
        cents = (percentage * total_cents / 100).round
      else
        cents = parse_cell_amount(raw)
        if cents.nil?
          return redirect_to summary_return_path,
                             alert: "That amount could not be read — enter a valid amount such as 140,000 or 140,000.50."
        end
      end

      cap_cents = @trade.budget_cents || @trade.total_cents
      cap_label = Money.new(cap_cents.to_i, @project.money_currency).format
      kind_label = @percent ? "percentage" : "amount"
      if cents > cap_cents
        return redirect_to summary_return_path,
                           alert: "That #{kind_label} would take #{@trade.name} over its total of " \
                                  "#{cap_label} — lower it or reduce another month first."
      end

      adjusted = @trade.adjust_month!(month: month, amount_cents: cents, balance_to_budget: true)
      unless adjusted
        return redirect_to summary_return_path,
                           alert: "That #{kind_label} would take #{@trade.name} over its total of " \
                                  "#{cap_label} — lower it or reduce another month first."
      end
      audit!(@trade, :updated, metadata: { "month" => month.iso8601, "amount_cents" => cents })

      respond_to do |format|
        format.turbo_stream do
          load_summary(@summary_side)
          @edited_cell = { trade_id: @trade.id, month: month }
          discipline = @trade.trade_discipline
          trades = @trades_by_discipline[discipline.id] || []
          # In Amounts mode only the edited trade row, its discipline subtotal and the
          # totals change. In Percentage mode every displayed percentage depends on
          # the project total, so all rows must be refreshed against the new total.
          streams = [
            turbo_stream.replace("summary-alerts", partial: "admin/projects/summary_alerts"),
            turbo_stream.replace("summary-tiles", partial: "admin/projects/summary_tiles"),
            turbo_stream.replace("summary-totals", partial: "admin/projects/summary_totals_row")
          ]
          if @percent
            streams.insert(2, turbo_stream.replace("summary-rows", partial: "admin/projects/summary_rows"))
          else
            streams.insert(2,
                           turbo_stream.replace("summary-trade-#{@trade.id}",
                                                partial: "admin/projects/summary_trade_row",
                                                locals: { trade: @trade, refocus: params[:refocus] == "1" }))
            streams.insert(3,
                           turbo_stream.replace("summary-discipline-#{discipline.id}",
                                                partial: "admin/projects/summary_discipline_row",
                                                locals: { discipline: discipline, trades: trades }))
          end
          render turbo_stream: streams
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
      opts = @percent ? { cells: "percent" } : {}
      if @summary_cash_flow
        summary_project_cash_flow_path(@project, @summary_cash_flow, side: @summary_side.to_s, **opts)
      elsif @summary_side == :forecast
        summary_project_path(@project, **opts)
      else
        summary_project_path(@project, side: "baseline", **opts)
      end
    end

    # A client may edit Summary cells only in Percentage mode; every other
    # project change stays read-only for them.
    def require_summary_cell_editor
      return unless Current.user&.client?
      return if params[:mode].to_s == "percent"

      target = defined?(@project) && @project&.persisted? ? project_path(@project) : projects_path
      redirect_to target, alert: "Clients have read-only access to amounts — only Summary percentages can be edited."
    end

    def parse_percent(raw)
      cleaned = raw.to_s.strip
      return BigDecimal("0") if cleaned.blank?

      match = cleaned.match(/\A(\d+(?:\.\d+)?)\s*%?\z/)
      return nil unless match

      percentage = BigDecimal(match[1])
      return nil if percentage.negative? || percentage > 100

      percentage
    rescue ArgumentError, TypeError
      nil
    end

    def parse_cell_amount(raw)
      cleaned = raw.to_s.strip
      return 0 if cleaned.blank?
      return nil unless cleaned.match?(/\A(?:\d+|\d{1,3}(?:,\d{3})+)(?:\.\d{1,2})?\z/)

      (BigDecimal(cleaned.delete(",")) * 100).round
    rescue ArgumentError, TypeError
      nil
    end

    def set_trade
      @trade = @project.trades.find(params[:id])
    end

    def safe_return_to
      path = params[:return_to].to_s
      return nil unless path.start_with?("/") && !path.start_with?("//") && !path.include?("\\")

      path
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
