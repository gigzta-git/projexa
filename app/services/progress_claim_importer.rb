# frozen_string_literal: true

require "roo"

# Reads a contractor's progress claim workbook (XLSX). The Cover sheet gives the
# claim number, reference date and payment due date; the Main Summary sheet gives the
# trade/variation lines and totals. The "This Month Claim" values are the uncertified
# amounts the forecast reduces once the claim is confirmed.
class ProgressClaimImporter
  class Error < StandardError; end

  TOTAL_DESCRIPTIONS = [
    "construction costs",
    "total contract works",
    "total variation works",
    "total contract + variation works"
  ].freeze

  def self.from_xlsx(path, project:, imported_by: nil, source_filename: nil)
    workbook = Roo::Spreadsheet.open(path, extension: :xlsx)
    parsed = parse(workbook, project: project)
    new(project: project, imported_by: imported_by,
        source_filename: source_filename.presence || File.basename(path.to_s)).import(parsed)
  rescue Error
    raise
  rescue StandardError => e
    raise Error, "The progress claim workbook could not be read — is it a contractor's XLSX progress claim? (#{e.message})"
  end

  def self.parse(workbook, project:)
    cover = parse_cover(find_sheet(workbook, "cover"))
    summary = parse_main_summary(find_sheet(workbook, "main summary"), project: project)
    number = cover[:number] || summary[:number]
    reference_date = cover[:reference_date] || cover[:period_ending]
    raise Error, "The progress claim number could not be read from the Cover sheet." if number.blank?
    raise Error, "The claim reference date could not be read from the Cover sheet." if reference_date.blank?

    totals = summary[:totals]
    lines = summary[:lines]
    {
      number: number,
      reference_date: reference_date,
      payment_due_on: cover[:payment_due_on],
      contract_works_cents: totals["total contract works"].to_h[:contract_sum_cents] ||
                            lines.sum { |line| line[:contract_sum_cents] },
      variations_cents: totals["total variation works"].to_h[:contract_sum_cents] ||
                        lines.select { |line| line[:section] == "variation" }.sum { |line| line[:contract_sum_cents] },
      contract_total_cents: totals["total contract + variation works"].to_h[:contract_sum_cents] ||
                            lines.sum { |line| line[:contract_sum_cents] },
      claimed_to_date_cents: totals["total contract + variation works"].to_h[:claimed_to_date_cents] ||
                             lines.sum { |line| line[:claimed_to_date_cents] },
      previously_approved_cents: totals["total contract + variation works"].to_h[:previously_approved_cents] ||
                                 lines.sum { |line| line[:previously_approved_cents] },
      this_month_claim_cents: totals["total contract + variation works"].to_h[:this_month_claim_cents] ||
                              lines.sum { |line| line[:this_month_claim_cents] },
      lines: lines
    }
  end

  def initialize(project:, imported_by: nil, source_filename: nil)
    @project = project
    @imported_by = imported_by
    @source_filename = source_filename
  end

  def import(parsed)
    @project.with_lock do
      if @project.progress_claims.exists?(number: parsed[:number])
        raise Error, "Progress Claim No. #{parsed[:number]} is already on this project — remove it first to re-import."
      end

      claim = @project.progress_claims.create!(parsed.except(:lines).merge(imported_by: @imported_by,
                                                                           source_filename: @source_filename))
      parsed[:lines].each { |line| claim.lines.create!(line) }
      claim
    end
  end

  def self.find_sheet(workbook, wanted)
    match = workbook.sheets.find { |name| normalise(name) == normalise(wanted) }
    match ||= workbook.sheets.find { |name| normalise(name).include?(normalise(wanted)) }
    raise Error, "The workbook doesn't include a '#{wanted.titleize}' sheet." unless match

    workbook.sheet(match)
  end

  def self.parse_cover(sheet)
    number = nil
    reference_date = nil
    period_ending = nil
    payment_due_on = nil

    sheet_rows(sheet).each do |row|
      row.each_with_index do |cell, index|
        next if cell.blank?

        text = cell.to_s.strip
        label = normalise(text)
        if label.include?("payment claim no") && number.nil?
          number = parse_claim_number(right_value(row, index))
        elsif label.include?("reference date") && reference_date.nil?
          reference_date = parse_date_value(right_value(row, index))
        elsif label.include?("period ending") && period_ending.nil?
          period_ending = parse_date_value(right_value(row, index))
        elsif label.include?("payment due") && payment_due_on.nil?
          payment_due_on = parse_date_value(right_value(row, index))
        end
      end
    end

    { number: number, reference_date: reference_date, period_ending: period_ending, payment_due_on: payment_due_on }
  end

  def self.parse_main_summary(sheet, project:)
    rows = sheet_rows(sheet)
    header_index = rows.index { |row| header_row?(row) }
    raise Error, "The Main Summary sheet doesn't have a trade summary header." unless header_index

    columns = map_columns(rows[header_index])
    trade_lookup = project.trades.pluck(:id, :name).to_h { |id, name| [ normalise_trade(name), id ] }
    discipline_names = project.trade_disciplines.pluck(:name).map { |name| normalise_trade(name) }

    lines = []
    totals = {}
    section = "contract"
    number = nil

    rows[(header_index + 1)..].each do |row|
      description = cell_value(row, columns[:description]).to_s.squish
      item = cell_value(row, columns[:item]).to_s.strip
      number ||= parse_number(description) if normalise(description).include?("progress claim")

      if item.present? && item.length > 1 && number.nil? && description.blank?
        # no-op: the claim number is read from the Cover sheet
      end
      next if description.blank?

      label = description.downcase
      if label == "contract works sp2" || label.match?(/\Acontract works\b/)
        section = "contract"
        next
      elsif label.match?(/\Avariation\b/) && item.casecmp("C").zero?
        section = "variation"
        next
      end

      amounts = {
        contract_sum_cents: money(row, columns[:contract_sum]),
        percent_claimed: percent_value(row, columns[:percent_claimed]),
        claimed_to_date_cents: money(row, columns[:claimed_to_date]),
        previously_approved_cents: money(row, columns[:previously_approved]),
        this_month_claim_cents: money(row, columns[:this_month_claim])
      }

      if TOTAL_DESCRIPTIONS.any? { |prefix| label.start_with?(prefix) }
        totals[label] = amounts
        next
      end

      trade_id = trade_lookup[normalise_trade(description)]
      # Group rows (discipline names) are not claim lines; leaf trades share names
      # with a trade, so check the trade lookup first (Preliminaries is both).
      if trade_id.nil? && discipline_names.include?(normalise_trade(description))
        next
      end
      # Unmatched rows are kept when they carry money this period; zero-value
      # unmatched group rows would just clutter the draft.
      next if trade_id.nil? && amounts[:this_month_claim_cents].zero? && amounts[:claimed_to_date_cents].zero?

      lines << {
        trade_id: trade_id,
        section: section,
        code: item.presence,
        description: description,
        position: lines.size,
        percent_claimed: amounts[:percent_claimed],
        contract_sum_cents: amounts[:contract_sum_cents],
        claimed_to_date_cents: amounts[:claimed_to_date_cents],
        previously_approved_cents: amounts[:previously_approved_cents],
        this_month_claim_cents: amounts[:this_month_claim_cents],
        comments: cell_value(row, columns[:comments]).presence&.to_s&.squish
      }
    end

    raise Error, "The Main Summary sheet has no claim lines." if lines.empty?

    { lines: lines, totals: totals, number: number }
  end

  def self.header_row?(row)
    headers = row.map { |value| normalise(value) }
    headers.any? { |h| h.include?("description") } &&
      headers.any? { |h| h.include?("this month claim") }
  end

  def self.map_columns(header)
    map = {}
    header.each_with_index do |value, index|
      key = normalise(value)
      next if key.blank?

      map[:item] ||= index if key == "item"
      map[:description] ||= index if key == "description"
      map[:contract_sum] ||= index if key == "contract sum" || key == "amount"
      map[:percent_claimed] ||= index if key.include?("% claimed") || key.include?("percent")
      map[:claimed_to_date] ||= index if key.include?("claimed to date")
      map[:previously_approved] ||= index if key.include?("previously approved")
      map[:this_month_claim] ||= index if key.include?("this month claim")
      map[:comments] ||= index if key == "comments" || key == "comment"
    end
    [ :description, :this_month_claim ].each do |required|
      raise Error, "The Main Summary header is missing the #{required.to_s.humanize} column." unless map[required]
    end
    map
  end

  def self.sheet_rows(sheet)
    return [] if sheet.last_row.nil? || sheet.last_column.nil?

    (sheet.first_row..sheet.last_row).map do |row|
      (sheet.first_column..sheet.last_column).map { |column| sheet.cell(row, column) }
    end
  end

  def self.right_value(row, index)
    row[(index + 1)..].to_a.find { |value| value.present? }
  end

  def self.cell_value(row, index)
    index.nil? ? nil : row[index]
  end

  def self.money(row, index)
    value = cell_value(row, index)
    return 0 if value.blank?

    (value.to_s.delete(",", "$ ").to_f * 100).round
  end

  def self.percent_value(row, index)
    value = cell_value(row, index)
    return nil if value.blank?

    number = value.to_f
    number *= 100 if number <= 1.0
    number.round(2)
  end

  def self.parse_claim_number(value)
    return value if value.is_a?(Integer)
    return nil if value.blank?

    match = value.to_s.match(/(\d+)/)
    match && match[1].to_i
  end

  def self.parse_number(value)
    parse_claim_number(value)
  end

  def self.parse_date_value(value)
    return value.to_date if value.respond_to?(:to_date) && !value.is_a?(String)
    return nil if value.blank?

    Date.parse(value.to_s.squish)
  rescue ArgumentError
    nil
  end

  def self.normalise(value)
    value.to_s.downcase.gsub(/\s+/, " ").strip
  end

  def self.normalise_trade(name)
    name.to_s.downcase
        .sub(/\Ahcv\d+\s+/, "")
        .gsub("&", " and ")
        .delete("'’")
        .gsub(/\(.*?\)/, " ")
        .gsub(/[^a-z0-9]+/, " ")
        .squish
  end
end
