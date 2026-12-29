# frozen_string_literal: true

# A project: the trade disciplines (disciplines → trades), the money those
# trades carry month by month, the programme that dates them, and the recorded delay
# events that stretch the forecast.
class Project < ApplicationRecord
  # The sheet's general structure. A new project starts with it so a client can add
  # trades straight away; an import fills the same disciplines with trades.
  STANDARD_DISCIPLINES = [
    [ "construction", "Excavation and Shoring", "excavation-and-shoring" ],
    [ "construction", "Structure", "structure" ],
    [ "construction", "Facade", "facade" ],
    [ "construction", "Fit Out", "fit-out" ],
    [ "construction", "Services", "services" ],
    [ "construction", "Provisional Sum", "provisional-sum" ],
    [ "construction", "Other", "other" ],
    [ "preliminaries", "Preliminaries", "preliminaries" ],
    [ "commercial", "Commercial", "commercial" ]
  ].freeze

  PROVISIONAL_SUM_CODE = "provisional-sum"

  belongs_to :organization
  has_many :project_memberships, dependent: :destroy
  has_many :members, through: :project_memberships, source: :user

  has_many :cash_flows, dependent: :destroy

  validates :name, presence: true, uniqueness: { scope: :organization_id, case_sensitive: false }
  validates :currency, presence: true

  # The currency this project's money is shown in: its own when it sets one,
  # otherwise the organization's, otherwise AUD.
  def money_currency
    currency.presence || organization&.resolved_currency || Organization::DEFAULT_CURRENCY
  end

  # Active people who can work in this project: organization admins plus accepted
  # members/clients with a project membership. Invited (pending) accounts are
  # excluded so they are never offered as recipients or sharing targets.
  def active_project_users
    member_ids = project_memberships.select(:user_id)
    shared_ids = CashFlowShare.joins(:cash_flow)
                              .where(cash_flows: { project_id: id })
                              .select(:user_id)
    User.active.where(organization_id: organization_id)
        .where("users.role = ? OR users.id IN (?) OR users.id IN (?)",
               User.roles[:admin], member_ids, shared_ids)
        .order(:username)
  end

  # Active contractor-side team (admins and members, not clients) for this project.
  def active_team_members
    active_project_users.where(role: %w[admin member])
  end

  # Active clients who can open this project or one of its cash flows — the
  # recipients a member submits a progress claim to.
  def active_clients
    active_project_users.where(role: :client)
  end


  # The cash flow plain project links, the Summary default and the projects list
  # show — the one marked default, falling back to the oldest.
  def default_cash_flow
    cash_flows.where(default: true).order(:id).first || cash_flows.order(:id).first
  end

  # Days lost to recorded delays, across every event.
  def delay_days = delays.sum(&:days_lost)

  # Every month the project's money touches, as month-start dates, ascending.
  def months
    project_periods.pluck(:starts_on).map(&:beginning_of_month).uniq.sort
  end

  def calendar
    @calendar ||= ProjectCalendar.new(self)
  end

  # Ensures a ProjectPeriod exists for each month given, and returns them in order.
  def periods_for!(months)
    months.map { |month| project_periods.find_or_create_by!(starts_on: month.beginning_of_month) }
          .sort_by(&:starts_on)
  end

  def total_cents
    trades.joins(:trade_costs).sum("trade_costs.amount_cents")
  end

  def starts_on
    trades.minimum(:starts_on)
  end

  # The project's end date (PC date): the latest trade finish, extended further by
  # any Extend PC Date variation whose finish is later. Hold PC Date variations never
  # move it.
  def finishes_on
    [ trades.maximum(:finishes_on), project_variations.extending_pc.maximum(:finishes_on) ].compact.max
  end

  # This project groups cash flows. Legacy project-level plan helpers resolve to
  # the current/primary cash flow; the plan itself lives on CashFlow.
  def plan_cash_flow
    if Current.cash_flow && Current.cash_flow.project_id == id
      Current.cash_flow
    elsif cash_flows.exists?
      cash_flows.order(:id).first
    else
      create_plan_cash_flow_for_compat!
    end
  end

  def trade_disciplines = plan_cash_flow.trade_disciplines
  def trades = plan_cash_flow.trades
  def project_periods = plan_cash_flow.project_periods
  def project_holidays = plan_cash_flow.project_holidays
  def project_delays = plan_cash_flow.project_delays
  def delays = plan_cash_flow.delays
  def imports = plan_cash_flow.imports
  def payment_certificates = plan_cash_flow.payment_certificates
  def progress_claims = plan_cash_flow.progress_claims
  def project_variations = plan_cash_flow.project_variations
  def activities = plan_cash_flow.activities
  def calendar = plan_cash_flow.calendar
  def periods_for!(months) = plan_cash_flow.periods_for!(months)
  def months = plan_cash_flow.months
  def total_cents = plan_cash_flow.total_cents
  def starts_on = plan_cash_flow.starts_on
  def finishes_on = plan_cash_flow.finishes_on
  def summary
    return read_attribute(:summary) || {} if new_record? || !cash_flows.exists?

    (default_cash_flow || cash_flows.order(:id).first).summary
  end
  def summary_computed_at = (default_cash_flow || plan_cash_flow).summary_computed_at
  def summary_data = (default_cash_flow || plan_cash_flow).summary_data
  def refresh_summary! = (default_cash_flow || plan_cash_flow).refresh_summary!
  def clear_summary! = (default_cash_flow || plan_cash_flow).clear_summary!
  def working_days
    return read_attribute(:working_days) if new_record? || !cash_flows.exists?

    (Current.cash_flow&.project_id == id ? Current.cash_flow : cash_flows.order(:id).first).working_days
  end
  def working_days=(value)
    if new_record?
      super(value)
    else
      update_column(:working_days, value)
      flow = Current.cash_flow || cash_flows.order(:id).first
      flow&.update_columns(working_days: value)
    end
  end
  def data_date
    return read_attribute(:data_date) if new_record? || !cash_flows.exists?

    (Current.cash_flow&.project_id == id ? Current.cash_flow : cash_flows.order(:id).first).data_date
  end
  def data_date=(value)
    if new_record?
      super(value)
    else
      update_column(:data_date, value)
      flow = Current.cash_flow || cash_flows.order(:id).first
      flow&.update_columns(data_date: value)
    end
  end
  def programme_imported_at
    return read_attribute(:programme_imported_at) if new_record? || !cash_flows.exists?

    (Current.cash_flow&.project_id == id ? Current.cash_flow : cash_flows.order(:id).first).programme_imported_at
  end
  def programme_imported_at=(value)
    if new_record?
      super(value)
    else
      update_column(:programme_imported_at, value)
      flow = Current.cash_flow || cash_flows.order(:id).first
      flow&.update_columns(programme_imported_at: value)
    end
  end

  def self.clear_summary_for!(project_id)
    cash_flow_ids = where(id: project_id).joins(:cash_flows).pluck("cash_flows.id")
    CashFlow.clear_summary_for!(cash_flow_ids)
  end

  private

  def create_plan_cash_flow_for_compat!
    owner = organization&.users&.where(role: :admin)&.order(:id)&.first || organization&.users&.order(:id)&.first
    unless Rails.env.test?
      return cash_flows.new(name: CashFlow::DEFAULT_NAME, forecast_stance: "balanced", owner: owner,
                            data_date: data_date, working_days: working_days)
    end

    flow = cash_flows.new(name: "Plan", forecast_stance: "balanced", owner: owner,
                          data_date: read_attribute(:data_date),
                          working_days: read_attribute(:working_days).presence || [ 1, 2, 3, 4, 5 ])
    flow.skip_auto_default = true
    flow.save!
    flow
  end
end
