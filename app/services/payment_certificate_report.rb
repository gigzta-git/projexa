# frozen_string_literal: true

# The report kept on a payment certificate: what the certificate touched. A trade is
# touched when this certificate moved it — assessed money this claim, or assessed a
# difference against what was claimed. Certificate-only lines (the aggregate
# variations, for instance) are listed too, and the totals explain the forecast effect.
class PaymentCertificateReport
  def self.build(certificate)
    new(certificate).build
  end

  def initialize(certificate)
    @certificate = certificate
    @lines = certificate.lines.includes(:trade, trade: :trade_discipline).ordered.to_a
  end

  def build
    touched = @lines.select { |line| line.trade_id.present? && moved?(line) }
    unmapped = @lines.reject(&:matched?)

    {
      "generated_at" => Time.current.iso8601,
      "payment_month" => @certificate.payment_due_on.beginning_of_month.iso8601,
      "trades" => touched.map { |line| trade_row(line) },
      "trades_touched_count" => touched.size,
      "trades_unchanged_count" => @lines.count { |line| line.trade_id.present? && !moved?(line) },
      "unmapped_lines" => unmapped.map { |line| line_row(line) },
      "unmapped_count" => unmapped.size,
      "totals" => {
        "contract_total_cents" => @certificate.contract_total_cents,
        "claimed_cents" => @certificate.claimed_cents,
        "assessed_cents" => @certificate.assessed_cents,
        "assessed_to_date_cents" => @certificate.assessed_to_date_cents,
        "previously_certified_cents" => @certificate.previously_certified_cents,
        "assessed_before_cents" => @certificate.assessed_to_date_cents - @certificate.assessed_cents,
        "difference_cents" => @certificate.difference_cents,
        "assessment_adjustment_cents" => @certificate.difference_cents,
        "remaining_cents" => @certificate.remaining_cents
      }
    }
  end

  private

  def moved?(line)
    line.this_month_assessed_cents.to_i != 0 || line.difference_cents.to_i != 0
  end

  def line_row(line)
    {
      "code" => line.code,
      "description" => line.description,
      "contract_value_cents" => line.contract_value_cents,
      "this_month_assessed_cents" => line.this_month_assessed_cents,
      "assessed_to_date_cents" => line.assessed_to_date_cents,
      "previously_certified_cents" => line.previously_certified_cents,
      "difference_cents" => line.difference_cents,
      "comment" => line.comment
    }
  end

  def trade_row(line)
    trade = line.trade
    line_row(line).merge(
      "trade_id" => trade.id,
      "trade_name" => trade.name,
      "discipline" => trade.trade_discipline&.name
    )
  end
end
