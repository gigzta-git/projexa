# frozen_string_literal: true

# Sample data for the public CashPlaner demo reports. It is deliberately fictional
# ("Northside project") so no customer data is exposed on the marketing site.
module DemoReportData
  module_function

  def cash_flow
    {
      title: "FRM-013 PM Report — Section 4: Cashflow Management",
      project_name: "Northside project",
      client_name: "Northside Developments",
      currency: "AUD",
      prepared_at: "22 Dec 2026 09:00",
      stance: "balanced",
      contingency_pct: "2.5%",
      project_details: {
        rows: [
          { letter: "A", label: "Reporting Period [month/year]", value: "Mar 2027" },
          { letter: "B", label: "Commencement Date", value: "04 Jan 2027" },
          { letter: "C", label: "Approved Revised Date for PC", value: "31 Jul 2027" },
          { letter: "D", label: "Total Project Duration (months) (C - B)", value: "6.88" },
          { letter: "E", label: "Revised Contract Sum", value: "$1,286,500.00" }
        ],
        check_passes: false,
        check_text: "WARNING - Current Month cumulative forecast ($1,303,500.00) differs from the Revised Contract Sum ($1,286,500.00) by +$17,000.00.",
        certificate_text: "Payment Schedule No. 11 confirmed: $297,700.00 assessed this claim against $310,000.00 claimed (difference -$12,300.00).",
        progress: [
          { letter: "F", label: "Progress Complete Based on Elapsed Time [% (A - B) / D, Months (A - B)]", percent: "29.1%", value: "2.00" },
          { letter: "G", label: "Time Remaining [% (100% - F), Months (D - F)]", percent: "70.9%", value: "4.88" },
          { letter: "H", label: "Progress Complete Based on Head Contract Certified Claims", percent: "23.1%", value: "$297,700.00" },
          { letter: "I", label: "Cost Remaining", percent: "76.9%", value: "$988,800.00" }
        ],
        counts: [
          { label: "Claim months - Commencement to Approved PC", value: "7" },
          { label: "Months forecast after reporting period (Time Remaining + 15%, rounded up)", value: "6" },
          { label: "Total claim months in forecast", value: "9" },
          { label: "Additional months added beyond Approved PC", value: "2" }
        ]
      },
      forecast_summary: {
        years: [ "FY26/27" ],
        rows: [
          { label: "Forecast Previous Month", values: [ "$1,286,500.00", "$1,286,500.00" ] },
          { label: "Forecast Current Month", values: [ "$1,303,500.00", "$1,303,500.00" ], emphasis: true },
          { label: "Movement", values: [ "+$17,000.00", "+$17,000.00" ] }
        ]
      },
      current_claim: {
        present: true,
        number: "11",
        month: "Mar 2027",
        claimed: "$310,000.00",
        assessed: "$297,700.00",
        difference: "−$12,300.00",
        reason: "Pre-cast: −$12,300.00 - Unfixed materials not payable"
      },
      net_cash_rows: [
        [ "A", "Certified Progress Claims Previous Month", "$262,000.00", "$230,000.00" ],
        [ "B", "Most Likely/Certified for Current Month", "$297,700.00", "$262,000.00" ],
        [ "C", "Total Progress Claims Certified to date (A + B)", "$297,700.00", "$262,000.00" ],
        [ "D", "Less Cash Retention", "$29,770.00", "$26,200.00" ],
        [ "E", "Net Certified Position (C - D)", "$267,930.00", "$235,800.00" ],
        [ "F", "To date position, actuals from JobPac, excluding overhead contingency", "—", "—" ],
        [ "G", "Add Jobpac pending Invoices for current month", "—", "—" ],
        [ "H", "Add Payapps pending claims for current month", "—", "—" ],
        [ "I", "Cost Incurred LTD (F + G + H)", "—", "—" ],
        [ "J", "Project Net Cash Position LTD $ (E - I)", "—", "—" ],
        [ "K", "Net Cash/Net Certified Position % (J / E)", "—", "—" ]
      ],
      comments: [
        "Payment Schedule No. 11 (reference date 31 Mar 2027, payment due 21 Apr 2027): $297,700.00 assessed this claim against $310,000.00 claimed (−$12,300.00). $297,700.00 is certified to date, of which $262,000.00 was certified previously.",
        "1 recorded delay event adds 5 days to the affected trades: weather 5 days (01 Mar 27 - 31 Mar 27, all trades).",
        "1 approved variation changes the forecast by +$30,000.00: Extra facade glazing (01 Feb 27 - 28 Feb 27, Hold PC Date, +$30,000.00).",
        "All 4 trades are dated from the programme.",
        "Projected total at completion under the balanced stance: $1,326,087.50 (committed $1,303,500.00 plus a 2.5% allowance of $32,587.50)."
      ],
      monthly_forecast: {
        rows: [
          { number: "1", month: "Jan 2027", fy: "FY26/27", baseline_status: "Baseline", baseline: "$185,000.00", baseline_cumulative: "$185,000.00", current_status: "Certified", current: "$183,000.00", current_cumulative: "$183,000.00", background: "EAF1FA" },
          { number: "2", month: "Feb 2027", fy: "FY26/27", baseline_status: "Baseline", baseline: "$210,000.00", baseline_cumulative: "$395,000.00", current_status: "Certified", current: "$205,000.00", current_cumulative: "$388,000.00", background: "EAF1FA" },
          { number: "3", month: "Mar 2027", fy: "FY26/27", baseline_status: "Baseline", baseline: "$225,000.00", baseline_cumulative: "$620,000.00", current_status: "Current", current: "$242,000.00", current_cumulative: "$630,000.00", background: "F1ECF9" },
          { number: "4", month: "Apr 2027", fy: "FY26/27", baseline_status: "Baseline", baseline: "$190,000.00", baseline_cumulative: "$810,000.00", current_status: "Forecast", current: "$198,000.00", current_cumulative: "$828,000.00", background: nil },
          { number: "5", month: "May 2027", fy: "FY26/27", baseline_status: "Baseline", baseline: "$175,000.00", baseline_cumulative: "$985,000.00", current_status: "Forecast", current: "$178,000.00", current_cumulative: "$1,006,000.00", background: nil },
          { number: "6", month: "Jun 2027", fy: "FY26/27", baseline_status: "Baseline", baseline: "$160,000.00", baseline_cumulative: "$1,145,000.00", current_status: "Forecast", current: "$155,000.00", current_cumulative: "$1,161,000.00", background: "FDF0DD" },
          { number: "7", month: "Jul 2027", fy: "FY26/27", baseline_status: "Baseline", baseline: "$141,500.00", baseline_cumulative: "$1,286,500.00", current_status: "Forecast (PC+)", current: "$142,500.00", current_cumulative: "$1,303,500.00", background: "FDF0DD" }
        ],
        total: { baseline: "$1,286,500.00", current: "$1,303,500.00" }
      },
      appendix: {
        delays: [
          { kind: "Weather", label: "March rain", window: "01 Mar 27 - 31 Mar 27", days: "5 days", applies_to: "all trades", effect: "Extend PC Date" }
        ],
        variations: [
          { description: "Extra facade glazing", window: "01 Feb 27 - 28 Feb 27", effect: "Hold PC Date", amount: "+$30,000.00" }
        ],
        variation_total: "+$30,000.00",
        certificates: [
          { number: "11", issued: "10 Apr 2027", reference: "31 Mar 2027", due: "21 Apr 2027", assessed: "$297,700.00", to_date: "$297,700.00", contract_total: "$1,286,500.00" }
        ],
        disciplines: [
          { name: "Structure", section: "Construction", trades: "2", baseline: "$450,000.00" },
          { name: "Facade", section: "Construction", trades: "1", baseline: "$210,000.00" },
          { name: "Fit Out", section: "Construction", trades: "1", baseline: "$480,000.00" },
          { name: "Services", section: "Construction", trades: "1", baseline: "$146,500.00" }
        ],
        trade_total: { trades: "5", baseline: "$1,286,500.00" }
      }
    }
  end
end
