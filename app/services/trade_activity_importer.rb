# frozen_string_literal: true

require "roo"

# Reads a one-trade trade breakdown workbook (XLSX): one row per costed activity
# with its name, cost and optional dates/spread. A workbook may have several tabs
# (e.g. one breakdown per trade); the tab matching the trade is used, with summary,
# section-header and subtotal rows skipped. Valid rows replace the trade's unlocked
# activities; invalid and over-total rows are reported back with their row numbers.
class TradeActivityImporter
  class Error < StandardError; end

  Result = Struct.new(:activities, :rejected, :replaced_count, :kept_count, keyword_init: true) do
    def imported_count = activities.size
  end

  HEADER_ALIASES = {
    name: %w[activity activityname activitydescription description workitem name],
    item_code: %w[item itemcode code id],
    amount_cents: %w[cost costamount amount value budget price],
    starts_on: %w[start startdate starts from fromdate],
    finishes_on: %w[finish finishdate finishes end enddate to completiondate],
    spread: %w[spread howitsitsintime howitsits allocation shape],
    occurs_on: %w[date occurs on occurson onedate singledate]
  }.freeze

  TOKEN_ALIASES = {
    "reo" => "reinforcement",
    "reos" => "reinforcement",
    "reinforcing" => "reinforcement",
    "prelims" => "preliminaries",
    "prelim" => "preliminaries",
    "jumpform" => "formwork",
    "jump" => "formwork",
    "form" => "formwork",
    "exc" => "excavation",
    "scaff" => "scaffold"
  }.freeze
  STOPWORDS = %w[and the of works work fix supply install sundries].freeze

  # Leaves summing a few cents over the trade total due to spreadsheet rounding are
  # trimmed from the final row rather than rejecting that whole activity.
  ROUNDING_TOLERANCE_CENTS = 100

  Sheet = Struct.new(:name, :rows, :header_index, :columns, keyword_init: true)

  def self.call(path:, trade:, keep_activity_ids: [])
    workbook = Roo::Spreadsheet.open(path.to_s, extension: :xlsx)
    new(trade: trade, keep_activity_ids: keep_activity_ids).import(workbook)
  rescue Error
    raise
  rescue StandardError => e
    raise Error, "The trade breakdown spreadsheet could not be read — is it an XLSX file? (#{e.message})"
  end

  def initialize(trade:, keep_activity_ids: [])
    @trade = trade
    @keep_activity_ids = Array(keep_activity_ids).map(&:to_i).uniq
  end

  def import(workbook)
    sheet = choose_sheet(workbook)
    raise Error, "The workbook needs a tab with a Description (or Activity) column and an Amount (or Cost) column." unless sheet

    rejected = []
    valid_rows = []

    sheet.rows.each_with_index do |row, index|
      next if index <= sheet.header_index
      next if row.blank? || row.all? { |cell| cell.to_s.strip.empty? }

      row_number = index + 1
      parsed = parse_row(row, sheet.columns)
      next if parsed == :skip

      if parsed[:errors].any?
        rejected << { row: row_number, activity: parsed[:name].presence || "(no activity)", message: parsed[:errors].join(" ") }
      else
        valid_rows << parsed[:attributes].merge(row_number: row_number)
      end
    end

    # Parent/total and section subtotal rows sit alongside the costed activities in
    # contractor breakdown tabs; skip them so their children are not double-counted.
    valid_rows = drop_summary_rows(valid_rows)

    locked_activities = @trade.trade_activities.where(id: @keep_activity_ids).order(:id).to_a
    locked_names = locked_activities.map { |activity| normalise(activity.name) }.to_set

    candidates = []
    valid_rows.each do |attributes|
      if locked_names.include?(normalise(attributes[:name]))
        message = "matches a locked activity — untick it to replace that activity, or rename this row."
        rejected << { row: attributes[:row_number], activity: attributes[:name], message: message }
      else
        candidates << attributes
      end
    end

    cap = @trade.budget_cents || @trade.total_cents
    locked_total = locked_activities.sum { |activity| activity.amount_cents.to_i }
    accepted = accept_within_cap(candidates, cap, locked_total, rejected)

    imported = []
    replaced = 0
    if accepted.any?
      @trade.transaction do
        unlocked = @trade.trade_activities.where.not(id: locked_activities.map(&:id))
        replaced = unlocked.count
        unlocked.destroy_all
        # Programme activities linked to the trade are part of the old breakdown;
        # a replacement breakdown removes them too (they cannot be locked).
        @trade.activity_links.destroy_all
        accepted.each do |attributes|
          imported << @trade.trade_activities.create!(attributes)
        end
        @trade.reapply_activities!
      end
    end

    Result.new(activities: imported, rejected: rejected.sort_by { |entry| entry[:row] },
               replaced_count: replaced, kept_count: locked_activities.size)
  end

  private

  # A workbook can hold one tab per trade. Prefer the tab whose name matches this
  # trade (handling aliases such as Reo → Reinforcement); if the names do not match,
  # fall back to the tab whose activity total matches the trade's total.
  def choose_sheet(workbook)
    sheets = workbook.sheets.filter_map do |sheet_name|
      rows = workbook.sheet(sheet_name).to_a
      found = find_header_in_rows(rows)
      next unless found

      header_index, columns = found
      Sheet.new(name: sheet_name.to_s, rows: rows, header_index: header_index, columns: columns)
    end
    return sheets.first if sheets.size <= 1

    trade_tokens = tokens(@trade.name)
    scored = sheets.map { |sheet| [ (tokens(sheet.name) & trade_tokens).size, sheet ] }
    best_score, best_sheet = scored.max_by { |score, sheet| [ score, -sheet.name.length ] }
    return best_sheet if best_score.to_i.positive?

    by_budget = sheet_closest_to_budget(sheets)
    return by_budget if by_budget

    names = sheets.map(&:name).join(", ")
    raise Error, "This workbook has several tabs (#{names}) and none matches the trade '#{@trade.name}'. " \
                 "Name the tab after the trade or upload a single-trade workbook."
  end

  def sheet_closest_to_budget(sheets)
    cap = @trade.budget_cents || @trade.total_cents
    return nil if cap.to_i <= 0

    scored = sheets.map { |sheet| [ (leaf_total_cents(sheet) - cap).abs, sheet ] }
    best_diff, best_sheet = scored.min_by(&:first)
    tolerance = [ 100, (cap * 0.005).round ].max
    best_diff <= tolerance ? best_sheet : nil
  end

  def leaf_total_cents(sheet)
    rows = []
    sheet.rows.each_with_index do |row, index|
      next if index <= sheet.header_index
      next if row.blank? || row.all? { |cell| cell.to_s.strip.empty? }

      parsed = parse_row(row, sheet.columns)
      next if parsed == :skip || parsed[:errors].any?

      rows << parsed[:attributes].merge(row_number: index + 1)
    end
    drop_summary_rows(rows).sum { |attributes| attributes[:amount_cents].to_i }
  end

  def find_header_in_rows(rows)
    limit = [ rows.length, 30 ].min
    limit.times do |index|
      row = rows[index]
      next if row.blank? || row.all? { |cell| cell.to_s.strip.empty? }

      columns = header_columns(row)
      return [ index, columns ] if columns.key?(:name) && columns.key?(:amount_cents)
    end
    nil
  end

  def header_columns(row)
    columns = {}
    ranks = {}
    row.each_with_index do |cell, index|
      match = header_match(choose_value(cell))
      next unless match

      field, rank = match
      if !columns.key?(field) || rank < ranks[field]
        columns[field] = index
        ranks[field] = rank
      end
    end
    columns[:name] ||= columns[:item_code] if columns.key?(:item_code)
    columns
  end

  def header_match(value)
    key = normalise(value)
    return nil if key.blank?

    HEADER_ALIASES.each do |field, aliases|
      aliases.each_with_index do |aliaz, rank|
        return [ field, rank ] if key == aliaz || (aliaz.length > 4 && key.include?(aliaz))
      end
    end
    nil
  end

  def parse_row(row, columns)
    name = clean_string(cell(row, columns, :name))
    item_code = clean_string(cell(row, columns, :item_code))
    raw_amount = cell(row, columns, :amount_cents)
    amount_text = raw_amount.to_s.strip

    return :skip if name.blank? && amount_text.blank?
    # Total lines and section headings ("H" / blank item, no cost) are not activities.
    return :skip if name.match?(/\A(?:sub\s*)?total\b/i)
    return :skip if amount_text.blank? && (item_code.blank? || item_code.casecmp("h").zero?)

    errors = []
    errors << "Activity name is missing." if name.blank?

    amount_cents = MoneySplitter.to_cents(raw_amount)
    if amount_text.blank?
      errors << "Cost is missing."
    elsif amount_cents.nil?
      errors << "Cost could not be read — use a number such as 1,250,000."
    elsif amount_cents.negative?
      errors << "Cost cannot be negative."
    end

    starts_raw = cell(row, columns, :starts_on)
    finishes_raw = cell(row, columns, :finishes_on)
    occurs_raw = cell(row, columns, :occurs_on)
    starts_on = parse_date(starts_raw)
    finishes_on = parse_date(finishes_raw)
    occurs_on = parse_date(occurs_raw)

    errors << "Start date could not be read." if present_raw?(starts_raw) && starts_on.nil?
    errors << "Finish date could not be read." if present_raw?(finishes_raw) && finishes_on.nil?
    errors << "Date could not be read." if present_raw?(occurs_raw) && occurs_on.nil?
    if starts_on && finishes_on && finishes_on < starts_on
      errors << "Finish must be on or after Start."
    end

    spread = parse_spread(cell(row, columns, :spread))
    errors << "How it sits in time must be Evenly, S-curve or One amount on a date." if spread.nil?

    attributes = {
      name: name,
      item_code: item_code,
      amount_cents: amount_cents,
      starts_on: starts_on,
      finishes_on: finishes_on,
      spread: spread || "even",
      occurs_on: occurs_on
    }
    { name: name, attributes: attributes, errors: errors }
  end

  # Removes parent totals and section subtotals: a group row whose "H" item is
  # followed by child rows summing to its cost, or the first row of a tab whose cost
  # equals all the rows beneath it, is a summary rather than an activity.
  def drop_summary_rows(rows)
    marked = Array.new(rows.size, false)

    rows.each_with_index do |row, index|
      next unless group_header_row?(row)

      amount = row[:amount_cents].to_i
      next if amount <= 0

      children = []
      next_index = index + 1
      while next_index < rows.size && !group_header_row?(rows[next_index])
        children << rows[next_index]
        next_index += 1
      end
      next if children.size < 2

      tolerance = [ 100, (amount * 0.00002).round ].max
      children_total = children.sum { |child| child[:amount_cents].to_i }
      marked[index] = true if (children_total - amount).abs <= tolerance
    end

    if rows.any? && !group_header_row?(rows.first)
      amount = rows.first[:amount_cents].to_i
      rest = rows.each_with_index.reject { |_row, index| index.zero? || marked[index] }.map(&:first)
      if amount.positive? && rest.size >= 2
        tolerance = [ 100, (amount * 0.00002).round ].max
        rest_total = rest.sum { |row| row[:amount_cents].to_i }
        marked[0] = true if (rest_total - amount).abs <= tolerance
      end
    end

    rows.each_with_index.reject { |_row, index| marked[index] }.map(&:first)
  end

  def group_header_row?(row)
    row[:item_code].to_s.strip.casecmp("h").zero?
  end

  def accept_within_cap(candidates, cap, locked_total, rejected)
    accepted = []
    total_cents = locked_total
    candidates.each_with_index do |attributes, index|
      amount_cents = attributes[:amount_cents].to_i
      overage = total_cents + amount_cents - cap
      if overage.positive?
        if index == candidates.length - 1 && overage <= ROUNDING_TOLERANCE_CENTS && amount_cents - overage >= 0
          adjusted = attributes.merge(amount_cents: amount_cents - overage).except(:row_number, :item_code)
          accepted << adjusted
          total_cents += adjusted[:amount_cents]
        else
          message = "would take this trade to #{Money.new(total_cents + amount_cents, @trade.cash_flow.money_currency).format}, " \
                    "over its total of #{Money.new(cap, @trade.cash_flow.money_currency).format}."
          rejected << { row: attributes[:row_number], activity: attributes[:name], message: message }
        end
      else
        total_cents += amount_cents
        accepted << attributes.except(:row_number, :item_code)
      end
    end
    accepted
  end

  def cell(row, columns, field)
    index = columns[field]
    return nil if index.nil?

    row[index]
  end

  def present_raw?(cell)
    choose_value(cell).to_s.strip.present?
  end

  def choose_value(cell)
    return cell unless cell.is_a?(Array)

    cell.find { |value| value.to_s.strip.present? } || cell.first
  end

  def clean_string(value)
    return "" if value.nil?

    value.to_s.strip.gsub(/\s+/, " ")
  end

  def normalise(value)
    value.to_s.downcase.gsub(/[^a-z0-9]/, "")
  end

  def tokens(value)
    value.to_s.downcase.scan(/[a-z0-9]+/).filter_map do |token|
      mapped = TOKEN_ALIASES.fetch(token, token)
      mapped unless STOPWORDS.include?(mapped)
    end
  end

  def parse_date(value)
    return nil if value.blank?
    return value.to_date if value.respond_to?(:to_date) && !value.is_a?(Numeric) && !value.is_a?(String)
    if value.is_a?(Numeric)
      return nil unless value > 20_000

      return Date.new(1899, 12, 30) + value.to_i
    end

    text = value.to_s.strip
    return nil if text.empty?

    begin
      return Date.iso8601(text)
    rescue ArgumentError
      nil
    end
    [ "%d/%m/%Y", "%d-%m-%Y", "%d/%m/%y", "%d %b %Y", "%d %B %Y", "%b %d %Y", "%b %d, %Y" ].each do |format|
      begin
        return Date.strptime(text, format)
      rescue ArgumentError
        next
      end
    end
    begin
      Date.parse(text)
    rescue ArgumentError
      nil
    end
  end

  def parse_spread(value)
    return "even" if value.blank?

    key = value.to_s.downcase.gsub(/[^a-z0-9]+/, " ").strip
    return "even" if key.include?("even")
    return "s_curve" if key.include?("s curve") || key.include?("scurve")
    return "on_date" if key.include?("on date") || key.include?("one amount") || key.include?("lump") || key.include?("single date")
    return value.to_s if Trade::SPREADS.include?(value.to_s)

    nil
  end
end
