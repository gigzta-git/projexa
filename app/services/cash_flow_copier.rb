# frozen_string_literal: true

# Copies a cash flow's complete plan (trades, programme, delays, variations,
# certificates, claims, imports and settings) into a new cash flow.
class CashFlowCopier
  def initialize(source:, target:)
    @source = source
    @target = target
    @periods = {}
    @trades = {}
    @disciplines = {}
    @activities = {}
    @certificates = {}
  end

  def call
    @target.transaction do
      @target.trade_disciplines.destroy_all
      @target.update_columns(
        data_date: @source.data_date,
        working_days: @source.working_days,
        programme_imported_at: @source.programme_imported_at
      )
      copy_periods
      copy_disciplines_and_trades
      copy_activities
      copy_trade_activities
      copy_delays
      copy_variations
      copy_certificates
      copy_claims
      copy_imports
      @target.clear_summary!
    end
    @target
  end

  private

  def copy_periods
    @source.project_periods.each do |period|
      copy = @target.project_periods.create!(starts_on: period.starts_on, label: period.label)
      @periods[period.id] = copy.id
    end
  end

  def copy_disciplines_and_trades
    @source.trade_disciplines.each do |discipline|
      d = @target.trade_disciplines.create!(
        section: discipline.section, name: discipline.name, code: discipline.code, position: discipline.position
      )
      @disciplines[discipline.id] = d
      discipline.trades.each do |trade|
        t = d.trades.create!(
          name: trade.name, code: trade.code, position: trade.position, starts_on: trade.starts_on,
          finishes_on: trade.finishes_on, origin: trade.origin, source_ref: trade.source_ref,
          activity_pattern: trade.activity_pattern, spread: trade.spread, budget_cents: trade.budget_cents,
          occurs_on: trade.occurs_on
        )
        @trades[trade.id] = t
        trade.trade_costs.each do |cost|
          t.trade_costs.create!(
            basis: cost.basis, project_period_id: @periods[cost.project_period_id], occurs_on: cost.occurs_on,
            amount_cents: cost.amount_cents, note: cost.note, origin: cost.origin
          )
        end
      end
    end
  end

  def copy_activities
    @source.activities.each do |activity|
      copy = @target.activities.create!(
        activity.attributes.except("id", "cash_flow_id", "created_at", "updated_at")
      )
      @activities[activity.id] = copy
      activity.activity_links.each do |link|
        trade = @trades[link.trade_id]
        next unless trade

        ActivityLink.create!(trade: trade, activity: copy, origin: link.origin)
      end
    end
  end

  def copy_trade_activities
    TradeActivity.where(trade_id: @source.trades.select(:id)).find_each do |activity|
      trade = @trades[activity.trade_id]
      next unless trade

      trade.trade_activities.create!(
        activity.attributes.except("id", "trade_id", "created_at", "updated_at")
      )
    end
  end

  def copy_delays
    @source.delays.each do |delay|
      @target.delays.create!(
        kind: delay.kind, label: delay.label, starts_on: delay.starts_on, finishes_on: delay.finishes_on,
        days_lost: delay.days_lost, scope: delay.scope,
        trade_discipline: @disciplines[delay.trade_discipline_id],
        trade: @trades[delay.trade_id], method: delay.method
      )
    end
  end

  def copy_variations
    @source.project_variations.each do |variation|
      copy = @target.project_variations.create!(
        description: variation.description, amount_cents: variation.amount_cents, starts_on: variation.starts_on,
        finishes_on: variation.finishes_on, effect: variation.effect
      )
      variation.variation_activities.each do |activity|
        copy.variation_activities.create!(
          activity.attributes.except("id", "project_variation_id", "created_at", "updated_at")
        )
      end
    end
  end

  def copy_certificates
    @source.payment_certificates.each do |certificate|
      copy = @target.payment_certificates.create!(
        certificate.attributes.except("id", "cash_flow_id", "created_at", "updated_at")
      )
      @certificates[certificate.id] = copy
      certificate.lines.each do |line|
        copy.lines.create!(
          line.attributes.except("id", "payment_certificate_id", "trade_id", "created_at", "updated_at")
              .merge(trade_id: @trades[line.trade_id]&.id)
        )
      end
      copy_attachment(certificate, copy, :document)
    end
  end

  def copy_claims
    @source.progress_claims.each do |claim|
      copy = @target.progress_claims.create!(
        claim.attributes.except("id", "cash_flow_id", "certified_by_certificate_id", "created_at", "updated_at")
             .merge(certified_by_certificate_id: @certificates[claim.certified_by_certificate_id]&.id)
      )
      claim.lines.each do |line|
        copy.lines.create!(
          line.attributes.except("id", "progress_claim_id", "trade_id", "created_at", "updated_at")
              .merge(trade_id: @trades[line.trade_id]&.id)
        )
      end
      copy_attachment(claim, copy, :document)
    end
  end

  def copy_imports
    @source.imports.each do |import|
      copy = @target.imports.create!(
        import.attributes.except("id", "cash_flow_id", "created_at", "updated_at")
      )
      copy_attachment(import, copy, :workbook)
      copy_attachment(import, copy, :programme)
    end
  end

  def copy_attachment(source, target, name)
    return unless source.respond_to?(name) && source.public_send(name).attached?

    attachment = source.public_send(name)
    target.public_send(name).attach(io: StringIO.new(attachment.download),
                                    filename: attachment.filename.to_s,
                                    content_type: attachment.content_type)
  end
end
