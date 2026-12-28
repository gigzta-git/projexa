# frozen_string_literal: true

# One import's result: what the workbook and the programme brought in, and how many
# trades the programme could date. Kept so the project page can say what happened the
# last time a file was uploaded.
class ProjectImport < ApplicationRecord
  belongs_to :cash_flow
  belongs_to :imported_by, class_name: "User", optional: true

  # The uploaded source files, kept so the import report can always be traced
  # back to the workbook and the programme it was read from.
  has_one_attached :workbook
  has_one_attached :programme

  def project = cash_flow&.project

  scope :latest_first, -> { order(created_at: :desc, id: :desc) }

  # The programme arrived before any trade existed to date.
  def awaiting_workbook? = programme_filename.present? && total_trades.zero?

  # Trades the programme could not date at all.
  def uncorrelated? = programme_filename.present? && total_trades.positive? && dated_trades.zero?

  # Some trades were left on their money-derived dates.
  def partially_correlated? = programme_filename.present? && dated_trades.positive? && unmatched_trades.any?

  def correlation_label
    return "workbook only" if programme_filename.blank?
    return "awaiting the workbook" if awaiting_workbook?
    return "correlated" if dated_trades == total_trades && total_trades.positive?
    return "not correlated" if uncorrelated?

    "partially correlated"
  end
end
