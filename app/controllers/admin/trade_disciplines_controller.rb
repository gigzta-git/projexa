# frozen_string_literal: true

module Admin
  # The project's Trade Disciplines: searchable, and each one opens to its trades.
  class TradeDisciplinesController < BaseController
    include Paginatable

    skip_before_action :require_staff
    before_action :require_organization
    before_action :require_project_member_or_staff
    before_action :set_project
    before_action :set_discipline, only: :show

    def index
      scope = @project.trade_disciplines.ordered
      if params[:query].present?
        q = "%#{params[:query].downcase.strip}%"
        # A discipline matches by its own name, or because a trade inside it does.
        matching_trades = Trade.where("lower(name) LIKE ?", q).select(:trade_discipline_id)
        scope = scope.where("lower(trade_disciplines.name) LIKE ? OR trade_disciplines.id IN (?)", q, matching_trades)
      end

      @pagy, @disciplines = pagy(scope, page_key: "disciplines_page")
      @total_cents = @project.total_cents
      @discipline_count = @project.trade_disciplines.count
      load_structure
    end

    def show
      @trades = @discipline.trades.ordered
      if params[:query].present?
        q = "%#{params[:query].downcase.strip}%"
        @trades = @trades.where("lower(name) LIKE ? OR lower(code) LIKE ?", q, q)
      end
      @pagy, @trades = pagy(@trades, page_key: "trades_page")
      @discipline_total_cents = @discipline.total_cents
      @all_trades_count = @discipline.trades.count
      @activities_by_trade = TradeActivity.where(trade_id: @trades.map(&:id))
                                          .order(:starts_on, :id).group_by(&:trade_id)
      trade_ids = @trades.map(&:id)
      @programme_links_by_trade = load_programme_links(trade_ids)
      load_activity_search(trade_ids)
    end

    private

    # Everything the open discipline panels show, loaded in a handful of queries
    # rather than one per discipline and one per trade.
    def load_structure
      ids = @disciplines.map(&:id)
      @trades_by_discipline = Trade.where(trade_discipline_id: ids).ordered.group_by(&:trade_discipline_id)
      trade_ids = @trades_by_discipline.values.flatten.map(&:id)

      @trade_totals = TradeCost.where(trade_id: trade_ids).group(:trade_id).sum(:amount_cents)
      @discipline_totals = TradeCost.joins(:trade).where(trades: { trade_discipline_id: ids })
                                    .group("trades.trade_discipline_id").sum("trade_costs.amount_cents")
      @dated_trade_ids = ActivityLink.where(trade_id: trade_ids).distinct.pluck(:trade_id).to_set
      @activities_by_trade = TradeActivity.where(trade_id: trade_ids)
                                          .order(:starts_on, :id).group_by(&:trade_id)
      @programme_links_by_trade = load_programme_links(trade_ids)
      load_activity_search(trade_ids)
    end

    def load_programme_links(trade_ids)
      ActivityLink.where(trade_id: trade_ids).includes(:activity).to_a
                  .sort_by { |link| [ link.activity&.starts_on || Date.new(0), link.activity&.position.to_i, link.id ] }
                  .group_by(&:trade_id)
    end

    def load_activity_search(trade_ids)
      @activity_query = params[:activity_query].to_s.strip
      @activity_search_trade_id = params[:search_trade_id].presence || params[:open_trade].presence
      @activity_results = []
      return if @activity_query.blank? || @activity_search_trade_id.blank?

      trade = @project.trades.find_by(id: @activity_search_trade_id)
      return unless trade && trade_ids.include?(trade.id)

      @activity_search_trade_id = trade.id.to_s
      @activity_results = @project.activities.dated
                                  .where("lower(name) LIKE ?", "%#{@activity_query.downcase}%")
                                  .where.not(id: trade.activity_ids)
                                  .order(:starts_on, :position)
                                  .limit(20)
                                  .to_a
    end

    def require_organization
      return if current_organization

      redirect_to admin_root_path, alert: "Projects belong to an organization."
    end

    def set_project
      @project = accessible_projects.find(params[:project_id])
    end

    def set_discipline
      @discipline = @project.trade_disciplines.find(params[:id])
    end
  end
end
