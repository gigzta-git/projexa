# frozen_string_literal: true

# A printable PDF of a generated progress claim for sending to the client.
# Page 1 follows the payment-claim cover sheet (parties, contract sum and
# progress-claim statement); page 2 is the Main Summary table of trade and
# variation lines with totals, laid out like a contractor's claim workbook.
class ProgressClaimReport
  include Prawn::View

  Prawn::Fonts::AFM.hide_m17n_warning = true if defined?(Prawn::Fonts::AFM)

  NAVY = "0B2545"
  MUTED = "56657A"
  LINE = "D7DEE6"
  SECTION_BG = "E8EDF2"
  TOTAL_BG = "F1F4F7"

  def initialize(project, claim)
    @project = project
    @claim = claim
  end

  def render
    @document = Prawn::Document.new(page_size: "A4", page_layout: :portrait, margin: [ 36, 42, 42, 42 ])
    draw_cover
    @document.start_new_page(layout: :landscape, margin: 24)
    draw_summary
    @document.render
  end

  private

  def draw_cover
    organization_name = @project.organization&.name.to_s

    document.text organization_name.upcase, size: 9, style: :bold, color: NAVY
    document.move_down 4
    document.text "PAYMENT CLAIM", size: 22, style: :bold, color: NAVY
    document.text "Progress Claim No. #{@claim.number}", size: 11, color: MUTED
    document.move_down 14

    details = [
      [ "Project", @project.name, "Claim No.", "##{@claim.number}" ],
      [ "Client", @project.client_name.presence || "—", "Reference Date", date_label(@claim.reference_date) ],
      [ "Claimant", organization_name.presence || "—", "Payment Due", date_label(@claim.payment_due_on) || "—" ]
    ]
    document.table(details, column_widths: [ 68, 235, 88, 120 ],
                            cell_style: { size: 8.5, padding: [ 6, 7 ], borders: [ :bottom ], border_color: LINE }) do |t|
      t.columns(0..0).font_style = :bold
      t.columns(2..2).font_style = :bold
      t.columns(0).text_color = MUTED
      t.columns(2).text_color = MUTED
    end

    cover_section_heading "STATEMENT OF CONTRACT SUM"
    contract_rows = [
      [ "ORIGINAL CONTRACT SUM", number(@claim.contract_works_cents) ],
      [ "Variations to date", number(@claim.variations_cents) ],
      [ "ADJUSTED CONTRACT SUM", number(@claim.contract_total_cents) ]
    ]
    document.table(contract_rows, column_widths: [ document.bounds.width - 130, 130 ],
                                  cell_style: { size: 9, padding: [ 5, 7 ], borders: [ :bottom ], border_color: LINE }) do |t|
      t.columns(1).align = :right
      t.row(2).font_style = :bold
      t.row(2).background_color = SECTION_BG
    end

    cover_section_heading "STATEMENT OF PROGRESS CLAIM No. #{@claim.number}"
    contract_lines = lines_for("contract")
    variation_lines = lines_for("variation")
    contract_claimed = contract_lines.sum { |line| line.claimed_to_date_cents.to_i }
    variation_claimed = variation_lines.sum { |line| line.claimed_to_date_cents.to_i }
    progress_rows = [
      [ "Valuation of work complete to date", number(contract_claimed) ],
      [ "Valuation of variations completed to date", number(variation_claimed) ],
      [ "Nett Valuation of Works completed to date", number(@claim.claimed_to_date_cents) ],
      [ "Less Total value of work previously claimed", number(@claim.previously_approved_cents) ],
      [ "Nett Valuation (including claimed variations)", number(@claim.this_month_claim_cents) ],
      [ "Total Amount of this Payment Claim", number(@claim.this_month_claim_cents) ]
    ]
    document.table(progress_rows, column_widths: [ document.bounds.width - 130, 130 ],
                                  cell_style: { size: 9, padding: [ 5, 7 ], borders: [ :bottom ], border_color: LINE }) do |t|
      t.columns(1).align = :right
      t.row(4).font_style = :bold
      t.row(5).font_style = :bold
      t.row(5).background_color = SECTION_BG
    end

    document.move_down 14
    document.table([
      [ "Payment Due: #{date_label(@claim.payment_due_on) || '—'}" ]
    ], column_widths: [ document.bounds.width ],
       cell_style: { size: 9, font_style: :bold, padding: [ 6, 7 ], borders: [ :top, :bottom ], border_color: LINE })

    document.move_down 16
    document.text "The construction work or related goods and services in respect of which this Payment Claim is made and the " \
                  "method of calculation of the total amount of the claim are set out in the Attachments to this Payment Claim.",
                  size: 8, color: MUTED

    document.move_down 18
    document.table([
      [ "THIS IS NOT AN INVOICE" ],
      [ "Upon certification / agreement of this claim a Tax Invoice will be issued" ]
    ], column_widths: [ document.bounds.width ],
       cell_style: { size: 9, align: :center, padding: [ 6, 7 ], borders: [ :top, :bottom, :left, :right ], border_color: LINE }) do |t|
      t.row(0).font_style = :bold
      t.row(1).size = 8
      t.row(1).text_color = MUTED
    end
  end

  def draw_summary
    document.text "#{@project.name} — Progress Claim No. #{@claim.number}", size: 15, style: :bold, color: NAVY
    document.text "Reference date: #{date_label(@claim.reference_date)}" \
                  "#{@claim.payment_due_on ? "  ·  Payment due: #{date_label(@claim.payment_due_on)}" : ''}",
                  size: 8.5, color: MUTED
    document.move_down 10

    rows = [ [ "Item", "Description", "Contract Sum", "% Claimed", "Claimed To Date",
               "Previously Approved", "This Month Claim", "Comments" ] ]
    styles = { header: 0, section: [], subtotal: [], grand_total: [] }

    contract_lines = lines_for("contract")
    variation_lines = lines_for("variation")

    contract_lines.group_by { |line| discipline_name(line) }.each do |discipline, grouped_lines|
      if discipline.present?
        rows << [ "", discipline.upcase, "", "", "", "", "", "" ]
        styles[:section] << rows.length - 1
      end
      grouped_lines.each { |line| rows << summary_line_row(line) }
    end
    rows << [ "", "Total Contract Works", number(@claim.contract_works_cents),
              percent_label(percent(contract_lines.sum { |line| line.claimed_to_date_cents.to_i }, @claim.contract_works_cents)),
              number(contract_lines.sum { |line| line.claimed_to_date_cents.to_i }),
              number(contract_lines.sum { |line| line.previously_approved_cents.to_i }),
              number(contract_lines.sum { |line| line.this_month_claim_cents.to_i }), "" ]
    styles[:subtotal] << rows.length - 1

    unless variation_lines.empty?
      rows << [ "C", "VARIATION", "", "", "", "", "", "" ]
      styles[:section] << rows.length - 1
      variation_lines.each { |line| rows << summary_line_row(line) }
      rows << [ "", "Total Variation Works", number(@claim.variations_cents),
                percent_label(percent(variation_lines.sum { |line| line.claimed_to_date_cents.to_i }, @claim.variations_cents)),
                number(variation_lines.sum { |line| line.claimed_to_date_cents.to_i }),
                number(variation_lines.sum { |line| line.previously_approved_cents.to_i }),
                number(variation_lines.sum { |line| line.this_month_claim_cents.to_i }), "" ]
      styles[:subtotal] << rows.length - 1
    end

    rows << [ "", "TOTAL CONTRACT + VARIATION WORKS", number(@claim.contract_total_cents),
              percent_label(percent(@claim.claimed_to_date_cents, @claim.contract_total_cents)),
              number(@claim.claimed_to_date_cents), number(@claim.previously_approved_cents),
              number(@claim.this_month_claim_cents), "" ]
    styles[:grand_total] << rows.length - 1

    document.table(rows, header: true, width: 749,
                         column_widths: [ 42, 215, 78, 52, 78, 82, 82, 120 ],
                         cell_style: { size: 7.5, padding: [ 3.5, 4 ], borders: [ :top, :bottom, :left, :right ],
                                       border_color: LINE, border_width: 0.4 }) do |t|
      t.row(styles[:header]).font_style = :bold
      t.row(styles[:header]).background_color = NAVY
      t.row(styles[:header]).text_color = "FFFFFF"
      t.row(styles[:header]).size = 7.5
      t.columns(2..6).align = :right
      styles[:section].each do |index|
        t.row(index).background_color = SECTION_BG
        t.row(index).font_style = :bold
        t.row(index).size = 7.5
      end
      styles[:subtotal].each do |index|
        t.row(index).background_color = TOTAL_BG
        t.row(index).font_style = :bold
      end
      styles[:grand_total].each do |index|
        t.row(index).background_color = NAVY
        t.row(index).text_color = "FFFFFF"
        t.row(index).font_style = :bold
      end
    end

    document.move_down 8
    document.text "Amounts are in #{@project.money_currency}.",
                  size: 7, color: MUTED
  end

  def summary_line_row(line)
    [
      line.code.to_s,
      line.description,
      number(line.contract_sum_cents),
      percent_label(line.percent_claimed),
      number(line.claimed_to_date_cents),
      number(line.previously_approved_cents),
      number(line.this_month_claim_cents),
      line.comments.to_s
    ]
  end

  def cover_section_heading(title)
    document.move_down 16
    document.table([ [ title ] ], column_widths: [ document.bounds.width ],
                                  cell_style: { size: 9, font_style: :bold, padding: [ 5, 7 ],
                                                background_color: NAVY, text_color: "FFFFFF" })
    document.move_down 4
  end

  def lines_for(section)
    @claim.lines.ordered.select do |line|
      variation = line.section.to_s.downcase.include?("variation")
      section == "variation" ? variation : !variation
    end
  end

  def discipline_name(line)
    line.trade&.trade_discipline&.name.to_s.strip.presence
  end

  def money(cents)
    Money.new(cents.to_i, @project.money_currency).format
  end

  def number(cents)
    whole = cents.to_i
    sign = whole.negative? ? "-" : ""
    absolute = whole.abs
    whole_part = (absolute / 100).to_s.reverse.scan(/.{1,3}/).join(",").reverse
    format("%s%s.%02d", sign, whole_part, absolute % 100)
  end

  def percent_label(value)
    format("%.2f%%", value.to_d)
  end

  def percent(claimed_cents, contract_cents)
    return 0 if contract_cents.to_i.zero?

    claimed_cents.to_d / contract_cents * 100
  end

  def date_label(date)
    date&.strftime("%d/%m/%Y")
  end
end
