# frozen_string_literal: true

# Imports a programme so trade dates come from the schedule instead of from the months
# their money falls in.
#
# Two sources, one result:
#   * MSPDI XML — Microsoft Project's own export. Exact: task ids, outline levels,
#     dates, durations and percent complete, read with Nokogiri.
#   * The PDF printout a contractor sends — read as text (pdftotext -layout when it is
#     available) and parsed by column position, which is how the printed programme
#     lays its columns out.
#
# Importing is idempotent: activities are keyed by the programme's own task id, so a
# re-import refreshes them. After importing, activities are linked to trades by name and
# each linked trade takes the span of its activities as its dates.
class ProgrammeImport
  Result = Struct.new(:activities, :links, :dated_trades, :source, keyword_init: true)

  # A trade and an activity match when their normalised names are equal, or when the
  # activity's name contains every word of the trade's name (two words or more). The
  # second rule catches "Piling and Shotcrete" against "Piling and Shotcrete Package"
  # without turning "Formwork" into a guess across twenty FRP activities.
  MIN_WORDS_FOR_CONTAINS = 2

  ROW = /\A\s{0,3}(\d{1,3})\s+(\S.*?)\s{2,}([\d.]+\s*(?:d|wks|ewks|emons|days)?)\s+((?:\w{3} \d+\/\d+\/\d+)|NA)\s+((?:\w{3} \d+\/\d+\/\d+)|NA)\s+([\d.]+%)/

  # Built-in match patterns for the standard trade names, so a fresh project dates its
  # trades from the programme without anyone tuning a pattern first. Keyed by the
  # normalised trade name (Activity.normalise). A pattern set on the trade wins.
  DEFAULT_PATTERNS = {
    "excavation" => "excavate",
    "piling and shotcrete" => "soldier piles, shotcrete, piling mat, internal bracing, capping",
    "concrete works" => "frp pour, in situ",
    "formwork jump form" => "formwork, frp level, verticals",
    "reo fix and supply" => "reo, frp",
    "post tensioning" => "pt package, post tension",
    "precast" => "precast",
    "scaffold" => "scaffold",
    "blockwork" => "blockwork",
    "louvres and grilles" => "louvre",
    "aluminium windows and doors" => "window, shopfront",
    "cement render" => "render",
    "roof safety" => "roof",
    "waterproofing" => "waterproof",
    "balustrades" => "balustrade",
    "signage" => "signage",
    "doors and door hardware" => "door",
    "tiling fix and supply" => "tiling",
    "stone subcontractor" => "stone",
    "painting" => "painting",
    "tactile nosings and joints" => "tactile",
    "appliances" => "appliance",
    "fixture and fittings" => "fittings",
    "joinery subcontractor" => "joinery",
    "cleaning" => "clean",
    "garbage compactor and chute" => "compactor, chute",
    "show screens mirrors rober doors" => "screen, mirror",
    "metal worker" => "metalwork",
    "hydraulic" => "hydraulic",
    "air conditioning and mechanical" => "air conditioning, mechanical",
    "electrical and electrical material" => "electrical, energis",
    "wet and dry fire" => "fire",
    "lift" => "lift",
    "landscaping" => "landscaping",
    "pool sauna and steam room" => "pool, sauna, steam",
    "partition and ceilings" => "partition, ceiling",
    "street frontage brick cladding" => "brick",
    "external work fencing line marking kerb and gutter" => "line marking, fencing, wheelstop",
    "blinds" => "blind",
    "clipsal home automation to 3 beds" => "home automation",
    "level 3 works substation" => "substation",
    "stormwater and sewer diversion" => "stormwater, sewer"
  }.freeze

  # Returns the Result — callers want the counts, not the parser.
  def self.from_file(path, project:, source: nil)
    data = File.binread(path)
    format = source || detect(path, data)
    importer = new(project: project, format: format)
    importer.import(data)
    importer.result
  end

  # Re-links the project's existing activities to its trades. Called when a workbook
  # arrives after the programme: the trades exist now, so the dates can be set.
  def self.link_existing(project)
    importer = new(project: project, format: :existing)
    importer.link_trades
    importer.result
  end

  # Re-runs the name/pattern match for ONE trade against the activities already in the
  # project — used after its match pattern is edited on the import report.
  # Returns how many activities matched (0 when none did or the trade is linked by hand).
  def self.rematch_trade(trade)
    project = trade.project
    project.with_lock do
      new(project: project, format: :existing).rematch_trade(trade)
    end
  end

  def rematch_trade(trade)
    activities = project.activities.dated.where(summary: false).to_a
    return 0 if activities.empty? || trade.manually_linked?

    links, = link_one(trade, activities)
    links
  end

  def self.detect(path, data)
    return :xml if data.lstrip.start_with?("<") || path.to_s.downcase.end_with?(".xml")

    :pdf
  end

  def initialize(project:, format:)
    @project = project
    @format = format
    @result = Result.new(activities: 0, links: 0, dated_trades: 0, source: format)
  end

  attr_reader :project, :result

  # Parsing happens outside the lock; every write happens inside one transaction with
  # the project row locked, so a bad row rolls the whole import back and two imports
  # cannot interleave.
  def import(data)
    rows = @format == :xml ? parse_mspdi(data) : parse_pdf_text(pdf_text(data))
    project.with_lock do
      replace_activities(rows)
      link_trades_now
      project.update!(programme_imported_at: Time.current) if rows.any?
    end
    result
  end

  # rows: [{ uid:, name:, level:, starts_on:, finishes_on:, duration_days:, percent_complete:, milestone:, summary: }]
  def import_rows(rows)
    project.with_lock do
      replace_activities(rows)
      link_trades_now
    end
    result
  end

  # Links each trade to the activities whose names match it, then sets its dates.
  # Public so a workbook arriving after the programme can run just this pass;
  # transactional and locked on the project.
  def link_trades
    project.with_lock { link_trades_now }
    result
  end

  def link_trades_now
    # Summary rows duplicate their children; matching only work lines keeps a trade's
    # span to the work that actually produces it.
    activities = project.activities.dated.where(summary: false).to_a
    return if activities.empty?

    project.trades.includes(:trade_discipline, :trade_activities).find_each do |trade|
      next if trade.manually_linked? # hand-made links are never undone by an import

      links, dated = link_one(trade, activities)
      @result.links += links
      @result.dated_trades += 1 if dated
    end
  end

  # Links one trade to the activities that match it (replacing the imported links it
  # had) and re-dates it. Returns [links made, dated?].
  def link_one(trade, activities)
    trade.trade_activities.imported.destroy_all
    matches = activities.select { |activity| match?(trade, activity.name) }
    return [ 0, false ] if matches.empty?

    matches.each { |activity| trade.trade_activities.create!(activity: activity, origin: "imported") }
    [ matches.size, trade.apply_programme_dates! ]
  end

  private

  def replace_activities(rows)
    rows.each_with_index do |row, index|
      next if row[:name].blank?

      activity = project.activities.find_or_initialize_by(source_uid: row[:uid].presence || "row-#{index + 1}")
      activity.assign_attributes(
        name: row[:name].to_s.strip,
        outline_level: row[:level].presence || 1,
        starts_on: row[:starts_on],
        finishes_on: row[:finishes_on],
        duration_days: row[:duration_days],
        percent_complete: row[:percent_complete].to_i,
        milestone: row[:milestone].present?,
        summary: row[:summary].present?,
        position: index
      )
      activity.save!
      @result.activities += 1
    end
  end

  # An exact name match first (the strongest signal), then the trade's own pattern (or
  # the built-in one for a standard trade name), then a multi-word containment match.
  def match?(trade, activity_name)
    activity = Activity.normalise(activity_name)
    return false if activity.blank?

    name = Activity.normalise(trade.name)
    return true if name.present? && name == activity

    pattern = trade.activity_pattern.presence || DEFAULT_PATTERNS[name]
    return true if pattern.present? && pattern_match?(pattern, activity)

    return false if name.blank?

    words = name.split(" ")
    words.size >= MIN_WORDS_FOR_CONTAINS && words.all? { |word| activity.split(" ").include?(word) }
  end

  # The pattern is a list of phrases separated by commas or pipes; an activity links
  # when its name contains a whole phrase. Matching loose words would link half the
  # programme to one trade ("in situ" contains "in").
  def pattern_match?(pattern, activity_name)
    phrases = pattern.to_s.split(/[|,]/).map { |phrase| Activity.normalise(phrase) }.reject(&:blank?)
    phrases.any? { |phrase| activity_name.include?(phrase) }
  end

  # --- MSPDI (Microsoft Project XML) --------------------------------------

  def parse_mspdi(data)
    document = Nokogiri::XML(data)
    tasks = document.xpath("//*[local-name()='Task']")

    tasks.map do |task|
      uid = text(task, "UID")
      {
        uid: uid.presence,
        name: text(task, "Name"),
        level: text(task, "OutlineLevel").to_i,
        starts_on: parse_date(text(task, "Start")),
        finishes_on: parse_date(text(task, "Finish")),
        duration_days: duration_days(text(task, "Duration")),
        percent_complete: text(task, "PercentComplete"),
        milestone: text(task, "Milestone") == "1",
        summary: text(task, "Summary") == "1"
      }
    end
  end

  def text(node, name)
    node.xpath("./*[local-name()='#{name}']").first&.text.to_s.strip
  end

  # MSPDI durations are ISO 8601 ("PT80H0M0S", "P5D").
  def duration_days(value)
    return nil if value.blank?

    if (hours = value[/PT(\d+)H/, 1])
      (hours.to_i / 8.0).round(2)
    elsif (days = value[/P(\d+)D/, 1])
      days.to_i
    end
  end

  def parse_date(value)
    return nil if value.blank?

    Date.parse(value)
  rescue ArgumentError, TypeError
    nil
  end

  # --- PDF printout -------------------------------------------------------

  # poppler's `pdftotext -layout` keeps the columns, which is what makes a printed
  # programme parseable; pdf-reader is the fallback when poppler is not installed.
  def pdf_text(data)
    path = Rails.root.join("tmp", "programme-#{SecureRandom.hex(6)}.pdf")
    path.binwrite(data)
    begin
      output = IO.popen([ "pdftotext", "-layout", path.to_s, "-" ], err: File::NULL, &:read)
      return output if output.present?
    rescue Errno::ENOENT
      # poppler is not installed: fall through to the pure-Ruby reader.
    ensure
      FileUtils.rm_f(path)
    end

    require "pdf/reader"
    PDF::Reader.new(StringIO.new(data)).pages.map(&:text).join("\n")
  end

  # The printed programme is a table: id, task name, duration, start, finish, then
  # percentage and actual dates. Columns are read by position, as they print.

  def parse_pdf_text(text)
    rows = []
    text.each_line do |line|
      match = ROW.match(line)
      next unless match

      id, name, duration, start, finish, percent = match.captures
      rows << {
        uid: "task-#{id}",
        name: name.strip,
        level: id.to_i < 12 ? 1 : 2,
        starts_on: parse_day(start),
        finishes_on: parse_day(finish),
        duration_days: duration[/\d+/].to_i,
        percent_complete: percent.delete("%"),
        milestone: duration.strip.start_with?("0"),
        summary: false
      }
    end
    rows
  end

  def parse_day(value)
    return nil if value.blank? || value == "NA"

    Date.strptime(value, "%a %d/%m/%y")
  rescue ArgumentError, TypeError
    nil
  end
end
