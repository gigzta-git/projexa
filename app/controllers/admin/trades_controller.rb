# frozen_string_literal: true

module Admin
  # Adding and editing the trades a Trade Discipline carries, with the money each
  # one spreads across the project's months.
  class TradesController < BaseController
    before_action :require_organization
    before_action :set_project
    before_action :set_trade, only: %i[ show edit update destroy ]

    def show
      @discipline = @trade.trade_discipline
      @row = CashFlowForecast.new(@project).call.rows.find { |row| row.trade.id == @trade.id }
      @months = @row ? @row.baseline.sort.to_h : {}
      @activities = @trade.activities.order(:starts_on, :position).to_a
      @activity_query = params[:activity_query].to_s.strip
      @activity_results =
        if @activity_query.present?
          @project.activities.dated
                  .where("lower(name) LIKE ?", "%#{@activity_query.downcase}%")
                  .where.not(id: @trade.activity_ids)
                  .order(:starts_on, :position)
                  .limit(20)
                  .to_a
        else
          []
        end
      # The recorded delays that hit this trade.
      @delays = @project.delays.ordered_by_start.select { |delay| delay.days_for(@trade).positive? }
    end

    def new
      @trade = @project.trades.new(starts_on: Date.current)
      @disciplines = @project.trade_disciplines.ordered
    end

    def create
      @trade = @project.trades.new(trade_params)
      @trade.origin = "client"

      if @trade.save && lay_down_cost(@trade)
        audit!(@trade, :created)
        redirect_to admin_project_path(@project), notice: "Trade '#{@trade.name}' added."
      else
        @trade.valid? if @trade.persisted?
        @disciplines = @project.trade_disciplines.ordered
        render :new, status: :unprocessable_entity
      end
    end

    def edit
      @disciplines = @project.trade_disciplines.ordered
      @amount = @trade.total_cents
      @spread = @trade.spread.presence ||
                (@trade.trade_costs.map(&:basis).uniq == [ "project_total" ] ? "on_date" : "even")
      @occurs_on = @trade.trade_costs.maximum(:occurs_on)
    end

    def update
      @trade.assign_attributes(trade_params)

      if @trade.save && lay_down_cost(@trade)
        audit!(@trade, :updated)
        redirect_to admin_project_path(@project), notice: "Trade '#{@trade.name}' updated."
      else
        @disciplines = @project.trade_disciplines.ordered
        render :edit, status: :unprocessable_entity
      end
    end

    def destroy
      name = @trade.name
      audit!(@trade, :deleted)
      @trade.destroy
      redirect_to admin_project_path(@project), notice: "Trade '#{name}' removed."
    end

    private

    def require_organization
      return if current_organization

      redirect_to admin_root_path, alert: "Projects belong to an organization."
    end

    def set_project
      @project = current_organization.projects.find(params[:project_id])
    end

    def set_trade
      @trade = @project.trades.find(params[:id])
    end

    # A trade's money is entered as one total plus how it should sit in time:
    # evenly across the months it spans, or a single amount on a date.
    def lay_down_cost(trade)
      raw = params.dig(:trade, :amount)
      return true if raw.blank?

      amount = MoneySplitter.to_cents(raw)
      if amount.nil?
        trade.errors.add(:base, "The amount could not be read — enter a number such as 1,250,000.")
        return false
      end

      spread = requested_spread
      if spread == "on_date"
        date = parse_date(params.dig(:trade, :occurs_on))
        if date.nil?
          trade.errors.add(:base, "A date is needed for a whole-of-project amount.")
          return false
        end
        trade.set_cost!(amount_cents: amount, spread: "on_date", occurs_on: date)
      else
        trade.set_cost!(amount_cents: amount, spread: spread)
      end
      true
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

    def trade_params
      params.require(:trade).permit(:trade_discipline_id, :name, :starts_on, :finishes_on, :activity_pattern)
    end
  end
end
