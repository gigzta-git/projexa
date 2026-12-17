# frozen_string_literal: true

# Imports a contractor's cash flow workbook: the general structure (Trade
# Disciplines → trades) and the money each trade spreads across the months.
#
# The sheet is read by position, not by name matching, because the source is a
# human workbook: duplicate item IDs, leading spaces, typos and subtotal rows all
# exist. Subtotal rows (CONSTRUCTION COSTS, Total Contract Works) are never
# imported — totals are computed from the trades.
class TradeStructureImporter
  Result = Struct.new(:project, :disciplines, :trades, :costs, :skipped, keyword_init: true)

  # The sheet's disciplines, in its own order and spelling.
  DISCIPLINES = [
    "Excavation and Shoring", "Structure", "Facade", "Fit Out", "Services",
    "Provisional Sum", "Other"
  ].freeze
  PRELIMINARY_DISCIPLINE = "Preliminaries"
  COMMERCIAL_DISCIPLINE = "Commercial"
  VARIATIONS_DISCIPLINE = "Variations"
  SUMMARY_ROWS = [ "CONSTRUCTION COSTS", "Total Contract Works" ].freeze
  STOP_AT = [ "PCG Reporting Version" ].freeze

  def self.from_xlsx(path, project:, dates: {})
    book = Roo::Spreadsheet.open(path.to_s, extension: :xlsx)
    sheet = begin
      book.sheet("Cash Flow")
    rescue StandardError
      book.sheet(0)
    end

    # Roo returns each row from the sheet's first *used* column, which may be B or
    # later. Pad so indexes line up with A, B, C… as the workbook shows them.
    padding = Array.new([ sheet.first_column - 1, 0 ].max)
    rows = (1..sheet.last_row).map { |index| padding + sheet.row(index) }
    new(project: project, dates: dates).tap { |importer| importer.import(rows) }
  end

  def initialize(project:, dates: {})
    @project = project
    @dates = dates
    @result = Result.new(project: project, disciplines: 0, trades: 0, costs: 0, skipped: 0)
  end

  attr_reader :project, :result

  # rows: an array of arrays, in the sheet's column order (A..). Dates in the header
  # row are Date objects; money cells are numeric.
  # Writes the whole workbook inside one transaction with the project row locked:
  # a failure halfway leaves nothing half-written, and two imports cannot interleave.
  def import(rows)
    @project.with_lock { import_locked(rows) }
    result
  end

  private

  def import_locked(rows)
    header_index = rows.index { |row| row.compact.map(&:to_s).map(&:strip).include?("ITEM") }
    return if header_index.nil?

    header = rows[header_index]
    month_columns = header.each_with_index.select { |value, _| value.is_a?(Date) }
                          .to_h { |value, index| [ index, value.beginning_of_month ] }
    return if month_columns.empty?

    periods = project.periods_for!(month_columns.values.uniq).index_by(&:starts_on)

    discipline = nil
    section = nil
    commercial_discipline = nil
    variations_discipline = nil
    found_commercial = false
    in_variations = false

    rows[(header_index + 1)..].each do |row|
      name = cell(row, 2)&.to_s&.strip
      amount = cell(row, 3)
      next if name.blank?
      break if STOP_AT.include?(name)

      if name.start_with?("·") || (name.casecmp("PCG Reporting Version").zero?)
        next
      end

      # A subtotal: remember that what follows is the commercial block, import nothing.
      if SUMMARY_ROWS.include?(name)
        found_commercial = true
        in_variations = false
        discipline = nil
        next
      end

      if DISCIPLINES.include?(name)
        in_variations = false
        discipline = upsert_discipline(name, section: "construction", position: DISCIPLINES.index(name))
        section = discipline
        next
      end

      # The workbook's Variations section is its own group: the heading is a subtotal
      # of the itemised lines below it, so a plain heading is skipped and the lines
      # land in the Variations discipline. A heading carrying monthly money is itself
      # the group's first trade.
      if found_commercial && variations_block?(name)
        in_variations = true
        discipline = nil
        unless monthly_money?(row, month_columns)
          @result.skipped += 1
          next
        end
      end

      # The preliminary block sits above the first discipline; the commercial block
      # (margin, one-offs) sits below the construction subtotal and a variations
      # block below that.
      if discipline.nil? && !found_commercial && preliminary_row?(name, amount, row, month_columns)
        section ||= upsert_discipline(PRELIMINARY_DISCIPLINE, section: "preliminaries", position: 100)
        discipline = section
      elsif discipline.nil? && found_commercial
        if in_variations
          discipline = variations_discipline ||= upsert_discipline(VARIATIONS_DISCIPLINE, section: "variations",
                                                                   position: 210)
        else
          discipline = commercial_discipline ||= upsert_discipline(COMMERCIAL_DISCIPLINE, section: "commercial",
                                                                   position: 200)
        end
      end

      next if discipline.nil?
      next if amount.nil?

      import_trade(discipline, name, amount, row, month_columns, periods)
    end

    result
  end

  def variations_block?(name)
    name.casecmp(VARIATIONS_DISCIPLINE).zero?
  end

  def monthly_money?(row, month_columns)
    month_columns.keys.any? { |index| MoneySplitter.to_cents(cell(row, index)).to_i.abs.positive? }
  end

  def preliminary_row?(name, amount, row, month_columns)
    return false if amount.nil?
    return true if %w[Preliminaries].include?(name)

    # SP1 fees and anything else above the first discipline that carries money.
    monthly = month_columns.keys.any? { |index| cell(row, index).is_a?(Numeric) }
    %w[SP1\ FEES].include?(name) || (monthly && name.match?(/fee/i))
  end

  def import_trade(discipline, name, amount, row, month_columns, periods)
    # A row with a total but no monthly spread (a subtotal heading) carries no money
    # of its own: importing it would add an empty, dateless trade to the structure.
    unless monthly_money?(row, month_columns)
      @result.skipped += 1
      return
    end

    trade = discipline.trades.find_or_initialize_by(name: name)
    # A variations line imported before the Variations group existed sits under
    # Commercial: adopt it into the group rather than creating a second copy.
    if trade.new_record? && discipline.section == "variations"
      trade = project.trades.joins(:trade_discipline)
                     .where(name: name, trade_disciplines: { section: "commercial" })
                     .first || trade
    end
    trade.trade_discipline = discipline if trade.persisted? && trade.trade_discipline_id != discipline.id

    # A trade the client has broken into activities keeps its curated money: an
    # import never undoes a hand-built breakdown.
    if trade.persisted? && trade.own_activities?
      @result.skipped += 1
      return
    end

    trade.origin = "imported"
    trade.code ||= name.downcase.gsub(/[^a-z0-9]+/, "-").gsub(/\A-|-\z/, "")
    trade.position ||= discipline.trades.count

    if (dates = @dates[name] || @dates[trade.code])
      trade.starts_on, trade.finishes_on = dates
    end
    trade.save!

    trade.trade_costs.destroy_all
    spent = 0
    month_columns.each do |index, month|
      cents = MoneySplitter.to_cents(cell(row, index))
      next if cents.nil? || cents.zero?

      trade.trade_costs.create!(basis: "monthly", project_period: periods[month],
                                amount_cents: cents, origin: "imported")
      spent += cents
    end

    # The sheet carries money but no dates. A trade's dates start as the months its
    # money falls in, so the project can forecast immediately; a programme import or
    # a manual edit replaces them with the real schedule.
    if trade.starts_on.blank? || trade.finishes_on.blank?
      months = trade.trade_costs.filter_map { |cost| cost.project_period&.starts_on || cost.occurs_on }
      if months.any?
        trade.update!(starts_on: months.min.beginning_of_month, finishes_on: months.max.end_of_month)
      end
    end

    # The imported total is the trade's budget (monthly cell edits compare against it).
    trade.update_columns(budget_cents: spent)

    @result.trades += 1
    @result.costs += trade.trade_costs.count
    result
  end

  def upsert_discipline(name, section:, position:)
    discipline = project.trade_disciplines.find_or_initialize_by(name: name)
    discipline.code ||= name.downcase.gsub(/[^a-z0-9]+/, "-").gsub(/\A-|-\z/, "")
    discipline.section = section
    discipline.position = position
    discipline.save!
    @result.disciplines += 1
    discipline
  end

  def cell(row, index)
    value = row[index]
    return nil if value.nil?

    value.is_a?(String) ? value.strip : value
  end
end
