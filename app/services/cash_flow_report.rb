# frozen_string_literal: true

# The client's cash flow report: FRM-013 PM Report, Section 4 - Cashflow Management,
# produced as an A4 portrait PDF from the project's own numbers — baseline, delays,
# payment certificates and approved additions/variations — then an appendix of the
# basis behind them.
#
# Laid out in Ruby with Prawn (no browser on the server). Text is deliberately ASCII:
# the built-in PDF fonts have no arrows or tick glyphs, and a report is worth more than
# a nice symbol.
class CashFlowReport
  include Prawn::View

  NAVY = "14263D"
  TEAL = "168C83"
  MUTED = "4A5568"
  HAIRLINE = "C3CBD9"

  HEADER_BG = "EEF2F7"
  CERTIFIED_BG = "EAF1FA"
  CURRENT_BG = "F1ECF9"
  ALLOWANCE_BG = "FDF0DD"
  OK_BG = "E3F2EE"
  OK_TEXT = "1B7353"
  WARN_BG = "F7ECD4"
  WARN_TEXT = "7A4F0A"
  DANGER = "A63F3B"

  DAYS_PER_MONTH = 30.4375

  def initialize(project, cash_flow: nil, charts: [], result: nil)
    @project = project
    @included_charts = Array(charts)
    @result = result || CashFlowForecast.new(project).call
    @cash_flow = cash_flow || project.default_cash_flow || CashFlow.new(forecast_stance: "balanced")
    @forecast = ProjectForecast.for(project, result: @result, side: :forecast, cash_flow: @cash_flow)
    @certificates = project.payment_certificates.confirmed.latest_first.to_a
    @certificate = @certificates.first
    @previous_certificate = @certificates[1]
    @variations = project.project_variations.ordered.to_a
    @variation_total_cents = @result.variation_total_cents

    @reporting_date = @certificate&.reference_date || @project.data_date || Date.current
    @reporting_month = @reporting_date.beginning_of_month
    @commencement = @project.starts_on || @result.rows.filter_map(&:starts_on).min || @reporting_date
    @approved_pc = @project.finishes_on || @result.rows.filter_map(&:finishes_on).max || @reporting_date
    contract_base = if @certificate && @certificate.contract_total_cents.to_i.positive?
                      @certificate.contract_total_cents
    else
                      @result.baseline_total_cents
    end
    @revised_contract_sum = contract_base + @variation_total_cents
    build
  end

  def document
    @document ||= Prawn::Document.new(page_size: "A4", page_layout: :portrait, margin: [ 30, 30, 40, 30 ])
  end

  def filename
    "#{@project.name.parameterize}-cash-flow.pdf"
  end

  # The same report sections as the PDF, shaped for the Reporting HTML view so the
  # page and the downloadable document always show the same numbers.
  def html_data
    {
      title: "FRM-013 PM Report — Section 4: Cashflow Management",
      project_name: @project.name,
      client_name: @project.client_name,
      currency: @project.money_currency,
      prepared_at: Time.current.strftime("%d %b %Y %H:%M"),
      stance: @cash_flow.forecast_stance,
      contingency_pct: format("%.1f%%", @cash_flow.contingency_pct.to_f),
      project_details: html_project_details,
      forecast_summary: html_forecast_summary,
      current_claim: html_current_claim,
      net_cash_rows: html_net_cash_rows,
      comments: comments,
      monthly_forecast: html_monthly_forecast,
      appendix: html_appendix
    }
  end

  private

  def build
    title_block
    project_details
    forecast_summary
    current_claim
    net_cash_position
    comments_block
    monthly_forecast
    appendix
    page_width = bounds.width
    append_charts
    footer(page_width)
  end

  # Optional Reporting graphs (already filtered to the chosen timeframe) appended
  # as landscape pages after the report's appendix.
  def append_charts
    @included_charts.each do |chart|
      chart.pdf_report(document: document, new_page: true, footer: false)
    end
  end

  # --- Title -----------------------------------------------------------------

  def title_block
    image Rails.root.join("app/assets/images/icon-192.png").to_s, at: [ bounds.width - 24, bounds.top - 2 ],
                                                                  width: 24, height: 24
    font_size(12) { text "FRM-013 PM Report  |  Section 4 - Cashflow Management", style: :bold, color: NAVY }
    move_down 2
    project_line = "Project: #{@project.name}"
    project_line += "    Client: #{@project.client_name}" if @project.client_name.present?
    font_size(9) { text project_line, color: NAVY }
    move_down 2
    font_size(7.5) do
      text "Currency: #{@project.money_currency}    |    Prepared #{Time.current.strftime('%d %b %Y %H:%M')}    |    " \
           "Forecast stance: #{@cash_flow.forecast_stance} (#{format('%.1f%%', @cash_flow.contingency_pct.to_f)} allowance)", color: MUTED
    end
    move_down 4
    stroke_color HAIRLINE
    stroke_horizontal_rule
    stroke_horizontal_rule
    move_down 10
  end

  # --- Project details (A-I and the claim-month counts) -----------------------

  def project_details
    section_heading("PROJECT DETAILS")

    rows = [
      [ "A", "Reporting Period [month/year]", "", @reporting_date.strftime("%b %Y") ],
      [ "B", "Commencement Date", "", date_text(@commencement) ],
      [ "C", "Approved Revised Date for PC", "", date_text(@approved_pc) ],
      [ "D", "Total Project Duration (months) (C - B)", "", decimal(duration_months) ],
      [ "E", "Revised Contract Sum", "", money(@revised_contract_sum) ]
    ]
    styled_table(rows, column_widths: [ 16, 265, 65, bounds.width - 346 ]) do |t|
      t.columns(2..3).align = :right
      t.column(0).font_style = :bold
      t.column(0).text_color = NAVY
    end
    move_down 3

    if check_passes?
      banner("OK - Current Month cumulative forecast equals the Revised Contract Sum (#{money(@revised_contract_sum)}).", OK_BG, OK_TEXT)
    else
      diff = @result.forecast_total_cents - @revised_contract_sum
      banner("WARNING - Current Month cumulative forecast (#{money(@result.forecast_total_cents)}) differs from the " \
             "Revised Contract Sum by #{signed_money(diff)}.", WARN_BG, WARN_TEXT)
    end
    if @certificate
      banner("Payment Schedule No. #{@certificate.number} confirmed: #{money(@certificate.assessed_cents)} assessed this claim " \
             "against #{money(@certificate.claimed_cents)} claimed (difference #{signed_money(@certificate.difference_cents)}).", HEADER_BG, MUTED)
    else
      banner("No payment certificate has been imported - the forecast is the plan with recorded delays and approved additions/variations applied.", HEADER_BG, MUTED)
    end
    move_down 6

    progress = [
      [ "", "Item", "%", "Months / $" ],
      [ "F", "Progress Complete Based on Elapsed Time [% (A - B) / D, Months (A - B)]", percent(elapsed_pct), decimal(elapsed_months) ],
      [ "G", "Time Remaining [% (100% - F), Months (D - F)]", percent(1 - elapsed_pct), decimal(time_remaining_months) ],
      [ "H", "Progress Complete Based on Head Contract Certified Claims", percent(certified_pct), money(certified_to_date) ],
      [ "I", "Cost Remaining", percent(1 - certified_pct), money(remaining_certified) ]
    ]
    styled_table(progress, column_widths: [ 16, 290, 65, bounds.width - 371 ]) do |t|
      t.row(0).background_color = HEADER_BG
      t.row(0).font_style = :bold
      t.columns(2..3).align = :right
      t.column(0).font_style = :bold
    end
    move_down 6

    counts = [
      [ "Claim months - Commencement to Approved PC", claim_months.to_s ],
      [ "Months forecast after reporting period (Time Remaining + 15%, rounded up)", months_after_reporting.to_s ],
      [ "Total claim months in forecast", total_forecast_months.to_s ],
      [ "Additional months added beyond Approved PC", additional_months.to_s ]
    ]
    styled_table(counts, column_widths: [ 380, bounds.width - 380 ]) do |t|
      t.column(1).align = :right
      t.column(1).font_style = :bold
    end
    move_down 10
  end

  # --- Forecast summary by financial year -------------------------------------

  def forecast_summary
    section_heading("CASHFLOW FORECAST SUMMARY")
    years = (@result.months.map { |month| financial_year_end(month) } + [ financial_year_end(@reporting_month) ]).uniq.sort
    fy_cols = years.size

    baseline_by_fy = years.index_with { |year| @result.months.select { |m| financial_year_end(m) == year }.sum { |m| @result.baseline_by_month[m].to_i } }
    forecast_by_fy = years.index_with { |year| @result.months.select { |m| financial_year_end(m) == year }.sum { |m| @result.forecast_by_month[m].to_i } }
    movement_by_fy = years.index_with { |year| forecast_by_fy[year] - baseline_by_fy[year] }

    rows = []
    rows << [ "FINANCIAL YEAR" ] + years.map { |year| "FY#{(year - 1) % 100}/#{year % 100}" } + [ "Total" ]
    rows << [ "Forecast Previous Month" ] + years.map { |year| money(baseline_by_fy[year]) } + [ money(@result.baseline_total_cents) ]
    rows << [ "Forecast Current Month" ] + years.map { |year| money(forecast_by_fy[year]) } + [ money(@result.forecast_total_cents) ]
    rows << [ "Movement" ] + years.map { |year| signed_money(movement_by_fy[year]) } + [ signed_money(@result.forecast_total_cents - @result.baseline_total_cents) ]

    label_width = 150
    total_width = 72
    fy_width = (bounds.width - label_width - total_width) / fy_cols
    widths = [ label_width ] + Array.new(fy_cols, fy_width) + [ total_width ]

    styled_table(rows, column_widths: widths) do |t|
      t.cells.size = 7
      t.row(0).background_color = HEADER_BG
      t.row(0).font_style = :bold
      t.row(2).font_style = :bold
      t.columns(1..-1).align = :right
    end
    move_down 4
    note("Previous Month is the baseline as imported; Current Month is the forecast with recorded delays, approved additions/variations and confirmed payment certificates applied.")
    move_down 10
  end

  # --- Current month progress claim -------------------------------------------

  def current_claim
    section_heading("CURRENT MONTH PROGRESS CLAIM")
    if @certificate
      reason = @certificate.reasons.map do |entry|
        "#{entry['description']}: #{signed_money(entry['amount_cents'].to_i)} - #{entry['reason']}"
      end.join(" ")
      reason = "No difference - assessed as claimed." if reason.blank?

      rows = [
        [ "Progress Claim No", "Month", "Draft Claim Value", "Likely Certified Value", "Difference", "Reason for Difference" ],
        [ @certificate.number.to_s, @certificate.reference_date.strftime("%b %Y"), money(@certificate.claimed_cents),
          money(@certificate.assessed_cents), signed_money(@certificate.difference_cents), reason ]
      ]
      styled_table(rows, column_widths: [ 52, 44, 76, 82, 70, bounds.width - 324 ]) do |t|
        t.row(0).background_color = HEADER_BG
        t.row(0).font_style = :bold
        t.columns(2..4).align = :right
        t.cells.size = 7
      end
    else
      rows = [
        [ "Progress Claim No", "Month", "Draft Claim Value", "Likely Certified Value", "Difference", "Reason for Difference" ],
        [ "-", @reporting_date.strftime("%b %Y"), "-", "-", "-", "No payment certificate imported yet." ]
      ]
      styled_table(rows, column_widths: [ 52, 44, 76, 82, 70, bounds.width - 324 ]) do |t|
        t.row(0).background_color = HEADER_BG
        t.row(0).font_style = :bold
        t.columns(2..4).align = :right
        t.cells.size = 7
      end
    end
    move_down 3
    note("The Likely Certified Value is the amount assessed and applied to the forecast; the Draft Claim Value is what was claimed.")
    move_down 10
  end

  # --- Net cash position -------------------------------------------------------

  def net_cash_position
    section_heading("NET CASH POSITION")
    current = @certificate
    previous = @previous_certificate

    row = lambda do |letter, label, cur, prev|
      [ letter, label, cur.nil? ? "-" : money(cur), prev.nil? ? "-" : money(prev) ]
    end

    a_cur = current ? current.previously_certified_cents : nil
    b_cur = current ? current.assessed_cents : nil
    c_cur = current ? current.assessed_to_date_cents : nil
    d_cur = current ? current.retention_cents.to_i : nil
    e_cur = current ? c_cur - d_cur : nil
    a_prev = previous ? previous.previously_certified_cents : nil
    b_prev = previous ? previous.assessed_cents : nil
    c_prev = previous ? previous.assessed_to_date_cents : nil
    d_prev = previous ? previous.retention_cents.to_i : nil
    e_prev = previous ? c_prev - d_prev : nil

    rows = [
      [ "", "NET CASH POSITION", "Current Month", "Previous Month" ],
      row.call("A", "Certified Progress Claims Previous Month", a_cur, a_prev),
      row.call("B", "Most Likely/Certified for Current Month", b_cur, b_prev),
      row.call("C", "Total Progress Claims Certified to date (A + B)", c_cur, c_prev),
      row.call("D", "Less Cash Retention", d_cur, d_prev),
      row.call("E", "Net Certified Position (C - D)", e_cur, e_prev),
      row.call("F", "To date position, actuals from JobPac, excluding overhead contingency", nil, nil),
      row.call("G", "Add Jobpac pending Invoices for current month", nil, nil),
      row.call("H", "Add Payapps pending claims for current month", nil, nil),
      row.call("I", "Cost Incurred LTD (F + G + H)", nil, nil),
      row.call("J", "Project Net Cash Position LTD $ (E - I)", nil, nil),
      row.call("K", "Net Cash/Net Certified Position % (J / E)", nil, nil)
    ]

    styled_table(rows, column_widths: [ 16, 300, (bounds.width - 316) / 2, (bounds.width - 316) / 2 ]) do |t|
      t.row(0).background_color = HEADER_BG
      t.row(0).font_style = :bold
      t.columns(2..3).align = :right
      t.column(0).font_style = :bold
      t.rows(1..-1).height = 15
      t.cells.size = 7
    end

    move_down 3
    note("Rows F-K (JobPac actuals, pending invoices and pending claims) are not recorded in CashPlaner; the net position shows certified revenue only.")
    move_down 10
  end

  # --- General comments (generated from the project's facts) ------------------

  def comments_block
    section_heading("GENERAL COMMENTS ON CASHFLOW")
    font_size(7.5) do
      comments.each do |paragraph|
        text paragraph, color: NAVY, leading: 1.5
        move_down 2
      end
    end
    move_down 8
  end

  def comments
    notes = []

    if @certificate
      line = "Payment Schedule No. #{@certificate.number} (reference date #{date_text(@certificate.reference_date)}, " \
             "payment due #{date_text(@certificate.payment_due_on)}): #{money(@certificate.assessed_cents)} assessed this claim " \
             "against #{money(@certificate.claimed_cents)} claimed (#{signed_money(@certificate.difference_cents)}). " \
             "#{money(@certificate.assessed_to_date_cents)} is certified to date, of which " \
             "#{money(@certificate.previously_certified_cents)} was certified previously."
      if @certificate.reasons.present?
        line += " The assessment difference is explained by " +
                @certificate.reasons.map { |entry| "#{entry['description']} (#{signed_money(entry['amount_cents'].to_i)}): #{entry['reason']}" }.join(" ")
      end
      line += " #{money(@certificate.remaining_cents)} of the contract remains to be certified and is forecast after #{@certificate.payment_due_on.strftime('%b %Y')}."
      notes << line
    else
      notes << "No payment certificate has been imported for this project, so the forecast is the imported plan with the recorded delays and approved additions/variations applied."
    end

    if @project.delays.any?
      delays = @project.delays.ordered_by_start
      days = @result.delay_days
      details = delays.first(4).map do |delay|
        "#{delay.kind_label.downcase} #{format_days(delay.days_lost)} (#{delay.starts_on.strftime('%d %b %y')} - " \
          "#{delay.finishes_on.strftime('%d %b %y')}, #{delay.label.presence || delay.applies_to_label})"
      end
      more = delays.size > 4 ? " and #{delays.size - 4} more" : ""
      notes << "#{delays.size} recorded delay #{delays.size == 1 ? 'event' : 'events'} add #{format_days(days)} to the affected trades: " \
               "#{details.join('; ')}#{more}."
    end

    if @variations.any?
      details = @variations.first(4).map do |variation|
        "#{variation.description} (#{variation.starts_on.strftime('%d %b %y')} - " \
          "#{variation.finishes_on.strftime('%d %b %y')}, #{variation.effect_label}, #{signed_money(variation.amount_cents)})"
      end
      more = @variations.size > 4 ? " and #{@variations.size - 4} more" : ""
      verb = @variations.size == 1 ? "changes" : "change"
      notes << "#{@variations.size} approved #{'variation'.pluralize(@variations.size)} #{verb} the forecast by " \
               "#{signed_money(@variation_total_cents)}: #{details.join('; ')}#{more}."
    end

    dated = @project.trades.joins(:activity_links).distinct.count
    total = @project.trades.count
    if total.positive?
      if dated == total
        notes << "All #{total} trades are dated from the programme."
      elsif dated.zero?
        notes << "No trades are dated from the programme yet (#{total} trades carry money-derived dates)."
      else
        notes << "#{dated} of #{total} trades are dated from the programme; the remaining #{total - dated} keep money-derived dates."
      end
    end

    stance = @cash_flow.stance_label
    notes << "Projected total at completion under the #{stance.downcase} stance: #{money(@forecast.projected_cents)} " \
             "(committed #{money(@forecast.committed_cents)} plus a #{format('%.1f%%', @forecast.contingency_pct.to_f)} allowance of " \
             "#{money(@forecast.contingency_cents)})."

    if @result.delay_days.positive? || @variations.any?
      line = "The forecast cash total is #{money(@result.forecast_total_cents)} against a baseline of #{money(@result.baseline_total_cents)}."
      line += if @variations.any?
                " Delays move cash timing; additions and variations change the total."
      else
                " Delays move cash without changing the total."
      end
      notes << line
    end

    notes
  end

  # --- Monthly cashflow forecast table ---------------------------------------

  def monthly_forecast
    section_heading("CASHFLOW FORECAST")

    months = forecast_months
    running_base = 0
    running_forecast = 0
    rows = [ [ "No.", "Month", "FY", "Previous Month (Status)", "Certified/Forecast", "Cumulative",
               "Current Month (Status)", "Certified/Forecast", "Cumulative" ] ]
    row_backgrounds = []

    months.each_with_index do |month, index|
      base = @result.baseline_by_month[month].to_i
      forecast = @result.forecast_by_month[month].to_i
      running_base += base
      running_forecast += forecast
      rows << [
        (index + 1).to_s, month.strftime("%b %Y"), fy_short(month), "Baseline",
        money_or_dash(base), money(running_base), month_status(month),
        money_or_dash(forecast), money(running_forecast)
      ]
      row_backgrounds << background_for(month)
    end

    rows << [ "", "TOTAL", "", "", money(@result.baseline_total_cents), money(@result.baseline_total_cents),
              "", money(@result.forecast_total_cents), money(@result.forecast_total_cents) ]

    styled_table(rows, column_widths: [ 20, 60.28, 42, 57, 73, 73, 64, 73, 73 ], header: true) do |t|
      t.row(0).background_color = HEADER_BG
      t.row(0).font_style = :bold
      t.row(0).size = 6.5
      t.cells.size = 6.5
      t.cells.padding = [ 2.5, 3 ]
      (1..(rows.size - 2)).each do |row_index|
        background = row_backgrounds[row_index - 1]
        t.row(row_index).background_color = background if background
      end
      t.row(-1).background_color = HEADER_BG
      t.row(-1).font_style = :bold
      t.columns(4..5).align = :right
      t.columns(7..8).align = :right
      t.column(0).align = :right
    end

    move_down 3
    note("Shading: blue = certified actuals from payment certificates; purple = the current payment month " \
         "(latest certificate payable); amber = months after the approved PC date (15% time allowance). " \
         "Previous Month is the baseline as imported; Current Month is the forecast with delays, additions/variations and payment certificates applied.")
    move_down 4
    if check_passes?
      banner("OK - Current Month cumulative forecast equals the Revised Contract Sum (#{money(@revised_contract_sum)}).", OK_BG, OK_TEXT)
    else
      diff = @result.forecast_total_cents - @revised_contract_sum
      banner("WARNING - Current Month cumulative forecast differs from the Revised Contract Sum by #{signed_money(diff)}.", WARN_BG, WARN_TEXT)
    end
    move_down 10
  end

  # --- Appendix: the basis of the numbers -------------------------------------

  def appendix
    start_new_page
    font_size(11) { text "Appendix - basis and supporting detail", style: :bold, color: NAVY }
    move_down 8

    if @project.delays.any?
      section_heading("RECORDED DELAYS")
      rows = [ [ "Kind", "Note", "Window", "Days lost", "Applies to", "Effect" ] ]
      @project.delays.ordered_by_start.each do |delay|
        rows << [ delay.kind_label, delay.label.presence || "-",
                  "#{delay.starts_on.strftime('%d %b %y')} - #{delay.finishes_on.strftime('%d %b %y')}",
                  format_days(delay.days_lost), delay.applies_to_label, delay.method_label ]
      end
      styled_table(rows, column_widths: [ 52, 112, 118, 46, 124, bounds.width - 452 ], header: true) do |t|
        t.row(0).background_color = HEADER_BG
        t.row(0).font_style = :bold
        t.column(3).align = :right
      end
      move_down 10
    end

    # Always present: the client's report has an additions and variations section
    # even when none have been recorded yet.
    section_heading("ADDITIONS AND VARIATIONS")
    if @variations.any?
      rows = [ [ "Description", "Window", "PC date effect", "Amount" ] ]
      @variations.each do |variation|
        rows << [ variation.description,
                  "#{variation.starts_on.strftime('%d %b %y')} - #{variation.finishes_on.strftime('%d %b %y')}",
                  variation.effect_label, signed_money(variation.amount_cents) ]
      end
      rows << [ "Total", "", "", signed_money(@variation_total_cents) ]
      styled_table(rows, column_widths: [ bounds.width - 328, 118, 90, 120 ], header: true) do |t|
        t.row(0).background_color = HEADER_BG
        t.row(0).font_style = :bold
        t.column(3).align = :right
        t.row(-1).font_style = :bold
      end
    else
      font_size(8.5) { text "No additions or variations recorded.", color: MUTED }
    end
    move_down 10

    if @certificates.any?
      section_heading("PAYMENT CERTIFICATES APPLIED")
      rows = [ [ "No.", "Issued", "Reference", "Due", "Assessed this claim", "Certified to date", "Contract total" ] ]
      @certificates.each do |certificate|
        rows << [ certificate.number.to_s, date_text(certificate.date_issued), date_text(certificate.reference_date),
                  date_text(certificate.payment_due_on), money(certificate.assessed_cents),
                  money(certificate.assessed_to_date_cents), money(certificate.contract_total_cents) ]
      end
      styled_table(rows, column_widths: [ 30, 64, 64, 64, 102, 102, bounds.width - 426 ], header: true) do |t|
        t.row(0).background_color = HEADER_BG
        t.row(0).font_style = :bold
        t.columns(4..6).align = :right
      end
      move_down 10
    end

    section_heading("TRADE DISCIPLINES")
    rows = [ [ "Trade discipline", "Section", "Trades", "Baseline value" ] ]
    @project.trade_disciplines.ordered.each do |discipline|
      rows << [ discipline.name, discipline.section.titleize, discipline.trades.count.to_s, money(discipline.total_cents) ]
    end
    rows << [ "Total", "", @project.trades.count.to_s, money(@project.total_cents) ]
    styled_table(rows, column_widths: [ 298, 88, 50, bounds.width - 436 ], header: true) do |t|
      t.row(0).background_color = HEADER_BG
      t.row(0).font_style = :bold
      t.columns(2..3).align = :right
      t.row(-1).font_style = :bold
    end
    move_down 10

    note("Generated by CashPlaner from the project's imported cash flow, programme dates, recorded delays, approved additions/variations and confirmed payment certificates.")
  end

  # --- HTML view data ----------------------------------------------------------

  def html_project_details
    {
      rows: [
        { letter: "A", label: "Reporting Period [month/year]", value: @reporting_date.strftime("%b %Y") },
        { letter: "B", label: "Commencement Date", value: date_text(@commencement) },
        { letter: "C", label: "Approved Revised Date for PC", value: date_text(@approved_pc) },
        { letter: "D", label: "Total Project Duration (months) (C - B)", value: decimal(duration_months) },
        { letter: "E", label: "Revised Contract Sum", value: money(@revised_contract_sum) }
      ],
      check_passes: check_passes?,
      check_text: if check_passes?
                    "OK - Current Month cumulative forecast equals the Revised Contract Sum (#{money(@revised_contract_sum)})."
                  else
                    "WARNING - Current Month cumulative forecast (#{money(@result.forecast_total_cents)}) differs from the " \
                      "Revised Contract Sum by #{signed_money(@result.forecast_total_cents - @revised_contract_sum)}."
                  end,
      certificate_text: if @certificate
                          "Payment Schedule No. #{@certificate.number} confirmed: #{money(@certificate.assessed_cents)} assessed this claim " \
                            "against #{money(@certificate.claimed_cents)} claimed (difference #{signed_money(@certificate.difference_cents)})."
                        else
                          "No payment certificate has been imported - the forecast is the plan with recorded delays and approved additions/variations applied."
                        end,
      progress: [
        { letter: "F", label: "Progress Complete Based on Elapsed Time [% (A - B) / D, Months (A - B)]", percent: percent(elapsed_pct), value: decimal(elapsed_months) },
        { letter: "G", label: "Time Remaining [% (100% - F), Months (D - F)]", percent: percent(1 - elapsed_pct), value: decimal(time_remaining_months) },
        { letter: "H", label: "Progress Complete Based on Head Contract Certified Claims", percent: percent(certified_pct), value: money(certified_to_date) },
        { letter: "I", label: "Cost Remaining", percent: percent(1 - certified_pct), value: money(remaining_certified) }
      ],
      counts: [
        { label: "Claim months - Commencement to Approved PC", value: claim_months.to_s },
        { label: "Months forecast after reporting period (Time Remaining + 15%, rounded up)", value: months_after_reporting.to_s },
        { label: "Total claim months in forecast", value: total_forecast_months.to_s },
        { label: "Additional months added beyond Approved PC", value: additional_months.to_s }
      ]
    }
  end

  def html_forecast_summary
    years = (@result.months.map { |month| financial_year_end(month) } + [ financial_year_end(@reporting_month) ]).uniq.sort
    baseline_by_fy = years.index_with { |year| @result.months.select { |m| financial_year_end(m) == year }.sum { |m| @result.baseline_by_month[m].to_i } }
    forecast_by_fy = years.index_with { |year| @result.months.select { |m| financial_year_end(m) == year }.sum { |m| @result.forecast_by_month[m].to_i } }
    movement_by_fy = years.index_with { |year| forecast_by_fy[year] - baseline_by_fy[year] }

    {
      years: years.map { |year| "FY#{(year - 1) % 100}/#{year % 100}" },
      rows: [
        { label: "Forecast Previous Month", values: years.map { |year| money(baseline_by_fy[year]) } + [ money(@result.baseline_total_cents) ] },
        { label: "Forecast Current Month", values: years.map { |year| money(forecast_by_fy[year]) } + [ money(@result.forecast_total_cents) ], emphasis: true },
        { label: "Movement", values: years.map { |year| signed_money(movement_by_fy[year]) } + [ signed_money(@result.forecast_total_cents - @result.baseline_total_cents) ] }
      ]
    }
  end

  def html_current_claim
    if @certificate
      reason = @certificate.reasons.map do |entry|
        "#{entry['description']}: #{signed_money(entry['amount_cents'].to_i)} - #{entry['reason']}"
      end.join(" ")
      reason = "No difference - assessed as claimed." if reason.blank?
      {
        present: true,
        number: @certificate.number.to_s,
        month: @certificate.reference_date.strftime("%b %Y"),
        claimed: money(@certificate.claimed_cents),
        assessed: money(@certificate.assessed_cents),
        difference: signed_money(@certificate.difference_cents),
        reason: reason
      }
    else
      {
        present: false,
        number: "-",
        month: @reporting_date.strftime("%b %Y"),
        claimed: "-",
        assessed: "-",
        difference: "-",
        reason: "No payment certificate imported yet."
      }
    end
  end

  def html_net_cash_rows
    current = @certificate
    previous = @previous_certificate

    row = lambda do |letter, label, cur, prev|
      [ letter, label, cur.nil? ? "-" : money(cur), prev.nil? ? "-" : money(prev) ]
    end

    a_cur = current ? current.previously_certified_cents : nil
    b_cur = current ? current.assessed_cents : nil
    c_cur = current ? current.assessed_to_date_cents : nil
    d_cur = current ? current.retention_cents.to_i : nil
    e_cur = current ? c_cur - d_cur : nil
    a_prev = previous ? previous.previously_certified_cents : nil
    b_prev = previous ? previous.assessed_cents : nil
    c_prev = previous ? previous.assessed_to_date_cents : nil
    d_prev = previous ? previous.retention_cents.to_i : nil
    e_prev = previous ? c_prev - d_prev : nil

    [
      row.call("A", "Certified Progress Claims Previous Month", a_cur, a_prev),
      row.call("B", "Most Likely/Certified for Current Month", b_cur, b_prev),
      row.call("C", "Total Progress Claims Certified to date (A + B)", c_cur, c_prev),
      row.call("D", "Less Cash Retention", d_cur, d_prev),
      row.call("E", "Net Certified Position (C - D)", e_cur, e_prev),
      row.call("F", "To date position, actuals from JobPac, excluding overhead contingency", nil, nil),
      row.call("G", "Add Jobpac pending Invoices for current month", nil, nil),
      row.call("H", "Add Payapps pending claims for current month", nil, nil),
      row.call("I", "Cost Incurred LTD (F + G + H)", nil, nil),
      row.call("J", "Project Net Cash Position LTD $ (E - I)", nil, nil),
      row.call("K", "Net Cash/Net Certified Position % (J / E)", nil, nil)
    ]
  end

  def html_monthly_forecast
    months = forecast_months
    running_base = 0
    running_forecast = 0
    rows = months.each_with_index.map do |month, index|
      base = @result.baseline_by_month[month].to_i
      forecast = @result.forecast_by_month[month].to_i
      running_base += base
      running_forecast += forecast
      {
        number: (index + 1).to_s,
        month: month.strftime("%b %Y"),
        fy: fy_short(month),
        baseline_status: "Baseline",
        baseline: money_or_dash(base),
        baseline_cumulative: money(running_base),
        current_status: month_status(month),
        current: money_or_dash(forecast),
        current_cumulative: money(running_forecast),
        background: background_for(month)
      }
    end
    {
      rows: rows,
      total: {
        baseline: money(@result.baseline_total_cents),
        current: money(@result.forecast_total_cents)
      }
    }
  end

  def html_appendix
    {
      delays: @project.delays.ordered_by_start.map do |delay|
        {
          kind: delay.kind_label,
          label: delay.label.presence || "-",
          window: "#{delay.starts_on.strftime('%d %b %y')} - #{delay.finishes_on.strftime('%d %b %y')}",
          days: format_days(delay.days_lost),
          applies_to: delay.applies_to_label,
          effect: delay.method_label
        }
      end,
      variations: @variations.map do |variation|
        {
          description: variation.description,
          window: "#{variation.starts_on.strftime('%d %b %y')} - #{variation.finishes_on.strftime('%d %b %y')}",
          effect: variation.effect_label,
          amount: signed_money(variation.amount_cents)
        }
      end,
      variation_total: signed_money(@variation_total_cents),
      certificates: @certificates.map do |certificate|
        {
          number: certificate.number.to_s,
          issued: date_text(certificate.date_issued),
          reference: date_text(certificate.reference_date),
          due: date_text(certificate.payment_due_on),
          assessed: money(certificate.assessed_cents),
          to_date: money(certificate.assessed_to_date_cents),
          contract_total: money(certificate.contract_total_cents)
        }
      end,
      disciplines: @project.trade_disciplines.ordered.map do |discipline|
        {
          name: discipline.name,
          section: discipline.section.titleize,
          trades: discipline.trades.count.to_s,
          baseline: money(discipline.total_cents)
        }
      end,
      trade_total: {
        trades: @project.trades.count.to_s,
        baseline: money(@project.total_cents)
      }
    }
  end

  # --- Building blocks ---------------------------------------------------------

  def section_heading(label)
    font_size(7.5) { text label, style: :bold, color: TEAL, character_spacing: 0.5 }
    move_down 3
  end

  def note(text)
    font_size(7) { text text, color: MUTED, leading: 1 }
  end

  def banner(text, background, colour)
    table([ [ text ] ], width: bounds.width) do |t|
      t.cells.padding = [ 4, 6 ]
      t.cells.size = 7.5
      t.cells.borders = []
      t.cells.background_color = background
      t.cells.text_color = colour
    end
  end

  def styled_table(rows, column_widths:, header: false)
    table(rows, width: bounds.width, column_widths: column_widths, header: header) do |t|
      t.cells.padding = [ 3, 4 ]
      t.cells.size = 7.5
      t.cells.borders = [ :bottom ]
      t.cells.border_color = HAIRLINE
      t.cells.border_width = 0.5
      yield t if block_given?
    end
  end

  def footer(width = bounds.width)
    number_pages "FRM-013 Section 4 - #{@project.name} - page <page> of <total> - prepared " \
                 "#{Time.current.strftime('%d %b %Y %H:%M')}",
                 at: [ 0, -22 ], size: 6.5, color: MUTED, width: width, align: :center
  end

  # --- The numbers -------------------------------------------------------------

  def duration_months
    @duration_months ||= [ (@approved_pc - @commencement).to_f / DAYS_PER_MONTH, 0.0 ].max.round(2)
  end

  def elapsed_months
    @elapsed_months ||= [ (@reporting_date - @commencement).to_f / DAYS_PER_MONTH, 0.0 ].max
  end

  def elapsed_pct
    return 0.0 if duration_months.zero?

    (elapsed_months / duration_months).clamp(0.0, 1.0)
  end

  def time_remaining_months
    [ duration_months - elapsed_months, 0.0 ].max
  end

  def certified_to_date
    @certificate&.assessed_to_date_cents.to_i
  end

  def certified_pct
    return 0.0 if @revised_contract_sum.to_i.zero?

    certified_to_date.to_f / @revised_contract_sum
  end

  def remaining_certified
    [ @revised_contract_sum - certified_to_date, 0 ].max
  end

  def check_passes?
    @result.forecast_total_cents == @revised_contract_sum
  end

  def claim_months
    month_diff(@commencement, @approved_pc) + 1
  end

  def reporting_claim_month_no
    [ month_diff(@commencement, @reporting_date) + 1, 1 ].max
  end

  def months_after_reporting
    return (time_remaining_months * 1.15).ceil if @certificate

    [ month_diff(@reporting_date, @approved_pc), 0 ].max
  end

  def total_forecast_months
    reporting_claim_month_no + months_after_reporting
  end

  def additional_months
    [ total_forecast_months - claim_months, 0 ].max
  end

  def forecast_months
    @forecast_months ||= begin
      start_month = [ @commencement.beginning_of_month, @result.months.min ].compact.min
      return [] unless start_month

      horizon = [
        @result.months.max,
        @approved_pc.beginning_of_month,
        (@reporting_month >> months_after_reporting)
      ].compact.max
      months = []
      month = start_month
      while month <= horizon
        months << month
        month = month.next_month
      end
      months
    end
  end

  # Current-month status: certified from a payment certificate, forecast otherwise,
  # and marked when the month falls in the 15% time allowance after the approved PC.
  # The current reporting month for cash purposes: the month the latest
  # certificate's money is payable, or the reporting month without one.
  def highlight_month
    @highlight_month ||= if @certificate
                           @certificate.payment_due_on.beginning_of_month
    else
                           @reporting_month
    end
  end

  def month_status(month)
    if @result.certified_actual_by_month.key?(month)
      "Certified"
    elsif month == highlight_month
      "Current"
    elsif month > @approved_pc.beginning_of_month
      "Forecast (PC+)"
    else
      "Forecast"
    end
  end

  def background_for(month)
    if month == highlight_month
      CURRENT_BG
    elsif @result.certified_actual_by_month.key?(month)
      CERTIFIED_BG
    elsif month > @approved_pc.beginning_of_month
      ALLOWANCE_BG
    end
  end

  def money(cents)
    Money.new(cents.to_i, @project.money_currency).format
  end

  def money_or_dash(cents)
    cents.to_i.zero? ? "-" : money(cents)
  end

  def signed_money(cents)
    return "-" if cents.to_i.zero?

    "#{cents.positive? ? '+' : '-'}#{money(cents.abs)}"
  end

  def percent(value)
    format("%.1f%%", value.to_f * 100)
  end

  def decimal(value)
    format("%.2f", value.to_f)
  end

  def date_text(date)
    date.strftime("%d %b %Y")
  end

  def financial_year_end(month)
    month.month >= 7 ? month.year + 1 : month.year
  end

  def fy_short(month)
    year = financial_year_end(month)
    "FY#{(year - 1) % 100}/#{year % 100}"
  end

  def month_diff(from, to)
    (to.year * 12 + to.month) - (from.year * 12 + from.month)
  end

  def format_days(days)
    value = days.to_d
    return "-" if value.zero?

    number = (value % 1).zero? ? value.to_i.to_s : format("%.2f", value).sub(/0+\z/, "")
    "#{number} #{value == 1 ? 'day' : 'days'}"
  end
end
