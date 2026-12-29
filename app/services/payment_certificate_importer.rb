# frozen_string_literal: true

require "open3"
require "pdf/reader"

# Reads a payment schedule / certificate (the Queensland BIFA s76 Payment Schedule an
# assessor issues in answer to a progress claim) and turns it into a PaymentCertificate
# with its Schedule of Values lines.
#
# The document is a printed spreadsheet, so pdftotext -layout keeps the columns aligned
# and the parser reads three things: the summary block on the first page, Attachment 1
# (Schedule of Values) and Attachment 2 (reasons for difference). It never invents a
# number — a document whose summary or Schedule of Values cannot be read is refused.
class PaymentCertificateImporter
  class Error < StandardError; end

  # A money cell: an optional minus, a dollar sign, and an amount (or a dash for zero).
  MONEY = /(-\s*)?\$\s*(?:([\d,]+\.\d{2})|(-))/

  SCHEDULE_START = "ATTACHMENT 1 - SCHEDULE OF VALUES"
  REASONS_START = "ATTACHMENT 2 - REASONS FOR DIFFERENCE"
  CONSULTANTS_START = "CONSULTANTS COST BREAKDOWN"

  # Rows of Attachment 1 that are totals rather than lines of the contract.
  TOTAL_LABELS = [
    "construction costs",
    "total contract works",
    "total contract + variation works",
    "total variation works",
    "less: total previously certified",
    "nett valuation this claim"
  ].freeze

  def self.from_pdf(path, project:, imported_by: nil, source_filename: nil, progress_claim: nil)
    parsed = parse(pdf_text(path))
    new(project: project, imported_by: imported_by,
        source_filename: source_filename.presence || File.basename(path.to_s),
        progress_claim: progress_claim).import(parsed)
  end

  # pdftotext -layout keeps the row and column structure the parser needs. When
  # poppler is not installed (some managed hosts) or fails, fall back to the pure-Ruby
  # PDF::Reader — it reads the payment schedule's summary, Schedule of Values and
  # reasons just as well for this printed-spreadsheet document.
  def self.pdf_text(path)
    begin
      output, status = Open3.capture2("pdftotext", "-layout", path.to_s, "-")
      return output if status.success? && output.present?
    rescue Errno::ENOENT
      # poppler is not installed: fall through to the pure-Ruby reader.
    end

    text = begin
      PDF::Reader.new(path.to_s).pages.map(&:text).join("\n")
    rescue StandardError
      nil
    end
    return text if text.present?

    raise Error, "The PDF could not be read — is it the payment schedule the assessor issued?"
  end

  def self.parse(text)
    lines = text.lines
    summary = parse_summary(text)
    schedule = parse_schedule_of_values(lines)
    totals = schedule[:totals]

    if summary[:number].blank? || summary[:assessed_cents].nil? || summary[:assessed_to_date_cents].nil?
      raise Error, "This does not look like a payment schedule — the summary amounts could not be read."
    end

    summary[:contract_works_cents] = totals["total contract works"].to_i
    summary[:variations_cents] = totals["variations"].to_i
    summary[:contract_total_cents] = totals["total contract + variation works"].to_i
    if summary[:contract_total_cents].zero?
      raise Error, "This does not look like a payment schedule — the Schedule of Values could not be read."
    end

    { summary: summary, lines: schedule[:lines], reasons: parse_reasons(lines) }
  end

  def initialize(project:, imported_by: nil, source_filename: nil, progress_claim: nil)
    @project = project
    @imported_by = imported_by
    @source_filename = source_filename
    @progress_claim = progress_claim
  end

  # Stores the certificate and its lines in one go, mapping each line to a trade where
  # the name lines up. Importing the same payment schedule twice is refused so the
  # audit trail never has two versions of one certificate.
  def import(parsed)
    summary = parsed[:summary]

    @project.with_lock do
      if @project.payment_certificates.exists?(number: summary[:number])
        raise Error, "Payment Schedule No. #{summary[:number]} is already on this project — remove it first to re-import."
      end

      trades = trade_lookup
      certificate = @project.payment_certificates.create!(summary.merge(imported_by: @imported_by,
                                                                        source_filename: @source_filename,
                                                                        progress_claim: @progress_claim,
                                                                        reasons: parsed[:reasons]))
      parsed[:lines].each do |line|
        description = line[:description]
        certificate.lines.create!(line.merge(trade_id: match_trade(description, trades)))
      end
      certificate.update_columns(report: PaymentCertificateReport.build(certificate))
      certificate
    end
  end

  # --- the summary block on page 1 ------------------------------------------

  def self.parse_summary(text)
    head = text.split(SCHEDULE_START).first.to_s
    flat = head.gsub(/\s+/, " ")

    {
      number: flat[/Payment Schedule No\.:\s*(\d+)/, 1].to_i,
      date_issued: parse_date(flat[/Date Issued:\s*(\d{1,2} \w+ \d{4})/, 1]),
      reference_date: parse_dmy(flat[/Claim \/ Reference Date:\s*(\d{1,2}\/\d{1,2}\/\d{4})/, 1]),
      payment_due_on: parse_dmy(flat[/Payment Due:\s*(\d{1,2}\/\d{1,2}\/\d{4})/, 1]),
      claimed_cents: cents(flat[/CLAIMED AMOUNT \(excl\. GST\)\s*\$\s*([\d,]+\.\d{2})/, 1]),
      assessed_cents: cents(flat[/SCHEDULED AMOUNT \(excl\. GST\)\s*\$\s*([\d,]+\.\d{2})/, 1]),
      previously_certified_cents: cents(flat[/Less: Total Previously Certified:\s*\$\s*([\d,]+\.\d{2})/, 1]),
      assessed_to_date_cents: cents(flat[/Nett Valuation of Works Assessed to Date:\s*\$\s*([\d,]+\.\d{2})/, 1]),
      gst_cents: cents(flat[/Add: GST @ 10%:\s*\$\s*([\d,]+\.\d{2})/, 1]),
      total_incl_gst_cents: cents(flat[/TOTAL AMOUNT OF THIS PAYMENT SCHEDULE \(INCL\. GST\)\s+([\d,]+\.\d{2})/, 1] ||
                                  flat[/TOTAL AMOUNT OF THIS PAYMENT\s+([\d,]+\.\d{2})\s+SCHEDULE \(INCL\. GST\)/, 1]),
      original_contract_sum_cents: cents(flat[/Original Contract Sum \(excl\. GST\):\s*\$\s*([\d,]+\.\d{2})/, 1]),
      approved_variations_cents: cents(flat[/Approved Variations to Date:\s*\$\s*([\d,]+\.\d{2})/, 1]),
      adjusted_contract_sum_cents: cents(flat[/Adjusted Contract Sum \(excl\. GST\):\s*\$\s*([\d,]+\.\d{2})/, 1]),
      retention_cents: 0
    }
  end

  # --- Attachment 1: the Schedule of Values ----------------------------------

  def self.parse_schedule_of_values(lines)
    start = lines.index { |l| l.include?(SCHEDULE_START) }
    stop = lines.index { |l| l.include?(REASONS_START) } || lines.size
    return { lines: [], totals: {} } unless start

    blocks = schedule_blocks(lines[(start + 1)...stop])
    parsed = blocks.map { |block| [ block, money_tokens(block) ] }
    codes = parsed.filter_map { |block, tokens| tokens.size >= 6 ? row_code(block) : nil }

    lines_out = []
    totals = {}
    parsed.each do |block, tokens|
      next if tokens.size < 6

      code = row_code(block)
      description = row_description(block)
      next if description.blank?

      label = description.downcase
      if TOTAL_LABELS.any? { |prefix| label.start_with?(prefix) }
        totals["total contract works"] = tokens[0] if label.start_with?("total contract works")
        if label.start_with?("total contract + variation works")
          totals["total contract + variation works"] = tokens[0]
        end
        next
      end
      # A group row ("2 - Excavation and Shoring") only repeats its children's totals.
      next if code.present? && codes.any? { |other| other.present? && other.start_with?("#{code}.") }

      totals["variations"] = tokens[0] if label == "variations"

      lines_out << {
        code: code,
        description: description,
        position: lines_out.size,
        percent_claimed: percent(block),
        contract_value_cents: tokens[0],
        claimed_to_date_cents: tokens[1],
        assessed_to_date_cents: tokens[2],
        previously_certified_cents: tokens[3],
        this_month_assessed_cents: tokens[4],
        difference_cents: tokens[5],
        comment: comment(block)
      }
    end

    { lines: lines_out, totals: totals }
  end

  # Joins wrapped description lines back onto their row: a row is only finished once it
  # carries all six money cells, so the next line starts a fresh row.
  def self.schedule_blocks(lines)
    blocks = []
    current = []
    lines.each do |raw|
      line = raw.strip
      next if line.empty? || table_header?(line)

      if current.any? && money_tokens(current.join(" ")).size >= 6
        blocks << current.join(" ")
        current = []
      end
      current << line
    end
    blocks << current.join(" ") if current.any?
    blocks
  end

  def self.table_header?(line)
    line.match?(/Payment Schedule No\.|Project:|Payment Claim Received|Date of this Schedule/) ||
      line.match?(/\AClaimed to Date\s+This Month/) ||
      line.match?(/\ANo\.\s+Description\s+Contract Value/) ||
      line.match?(/\AItem\s+Description\s+Contract Sum/) ||
      line.match?(/Amount\s+Assessed|\(Assessed vs Claimed\)/) ||
      line.match?(/\AComments\z/) ||
      line.match?(/\AAmount\s+Previously Certified/)
  end

  def self.money_tokens(text)
    text.to_s.scan(MONEY).map do |negative, amount, dash|
      if !dash.nil? && amount.nil?
        0
      else
        value = (amount.to_s.delete(",").to_f * 100).round
        negative.nil? ? value : -value
      end
    end
  end

  def self.row_code(block)
    head = block.split(MONEY).first.to_s.strip
    if (match = head.match(/\A([ABC])\s+(?:(\d+(?:\.\d+)?)\s+)?/))
      match[2] || match[1]
    elsif (match = head.match(/\A(\d+(?:\.\d+)?)\s+/))
      match[1]
    end
  end

  def self.row_description(block)
    head = block.split(MONEY).first.to_s
    head = head.gsub(/\d+(?:\.\d+)?%/, " ").gsub(/See attachment \d+/i, " ").strip
    head = head.sub(/\A[ABC]\s+(?=\d)/, "")
    head = head.sub(/\A[ABC]\s+/, "")
    head = head.sub(/\A\d+(?:\.\d+)?\s+/, "")
    head = head.sub(/\A-\s*/, "")
    head = head.sub(/\s*\(see\b.*\z/i, "")
    head.gsub(/\s+/, " ").strip
  end

  def self.percent(block)
    block[/\d+(?:\.\d+)?%/].to_s.delete("%").presence
  end

  def self.comment(block)
    last = nil
    block.to_enum(:scan, MONEY).each { last = Regexp.last_match }
    last && block[last.end(0)..].to_s.strip.presence
  end

  # --- Attachment 2: reasons for the assessed / claimed difference -----------

  def self.parse_reasons(lines)
    start = lines.index { |l| l.include?(REASONS_START) }
    stop = lines.index { |l| l.include?(CONSULTANTS_START) } || lines.size
    return [] unless start

    reasons = []
    pending = []
    lines[(start + 1)...stop].each do |raw|
      line = raw.strip
      next if line.empty? || reason_header?(line)

      matches = line.to_enum(:scan, MONEY).map { Regexp.last_match }
      if matches.any?
        head = line.split(MONEY).first.to_s.strip.sub(/\A\d+\s+/, "").strip
        next if head.downcase.start_with?("total")

        after = line[matches.first.end(0)..].to_s.strip
        amount = money_tokens(line).first.to_i.abs
        next if head.blank?

        reasons << { "description" => head, "amount_cents" => amount,
                     "reason" => (pending + [ after ]).reject(&:blank?).join(" ").squish }
        pending = []
      elsif line.match?(/\A\d+\z/)
        next
      else
        pending << line
      end
    end
    reasons
  end

  def self.reason_header?(line)
    line.match?(/\APayment Schedule:/) || line.match?(/\ADifference\z/) ||
      line.match?(/\A\(Assessed - Claimed\)/) || line.match?(/\AItem\s+Work Description/)
  end

  # --- helpers ----------------------------------------------------------------

  def self.cents(value)
    return nil if value.blank?

    (value.to_s.delete(",").to_f * 100).round
  end

  def self.parse_dmy(value)
    return nil if value.blank?

    Date.strptime(value, "%d/%m/%Y")
  rescue ArgumentError
    nil
  end

  def self.parse_date(value)
    return nil if value.blank?

    Date.parse(value)
  rescue ArgumentError
    nil
  end

  # Names line up once case, punctuation, "&"/"and", parentheticals and a leading
  # "HCV.." variation code are ignored: "Formwork / Jump Form" = "Formwork / Jump form".
  def self.normalise_name(name)
    name.to_s.downcase
        .sub(/\Ahcv\d+\s+/, "")
        .gsub("&", " and ")
        .delete("'’")
        .gsub(/\(.*?\)/, " ")
        .gsub(/[^a-z0-9]+/, " ")
        .squish
  end

  private

  def trade_lookup
    @project.trades.pluck(:id, :name).map { |id, name| [ self.class.normalise_name(name), id ] }.to_h
  end

  def match_trade(description, lookup)
    lookup[self.class.normalise_name(description)]
  end
end
