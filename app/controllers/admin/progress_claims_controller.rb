# frozen_string_literal: true

module Admin
  # Progress claims uploaded from the contractor's XLSX workbook. A claim is a draft
  # until confirmed; once confirmed its uncertified "This Month Claim" values reduce
  # matched trades' forecast cash from the claim month forward. A confirmed payment
  # certificate covering the claim marks it certified and replaces the reduction.
  class ProgressClaimsController < BaseController
    skip_before_action :require_staff
    before_action :require_organization
    before_action :require_project_member_or_staff
    before_action :set_project
    before_action :load_active_clients, only: %i[ new generate edit update show ]
    before_action :require_claim_manager, only: %i[ new generate create edit update issue confirm destroy ]
    before_action :ensure_editable_cash_flow, only: %i[ new generate edit update issue ]

    def show
      @claim = @project.progress_claims.find(params[:id])
      return deny_unsubmitted_claim if hidden_draft_from_client?(@claim)

      @lines = @claim.lines.ordered.includes(:trade)
      @result = CashFlowForecast.new(@project).call
      project_certificates = @project.payment_certificates.latest_first.includes(:imported_by).to_a
      matched = project_certificates.reverse.find { |certificate| @claim.covered_by_certificate?(certificate) }
      @related_certificates = project_certificates.select do |certificate|
        certificate.progress_claim_id == @claim.id || certificate.id == @claim.certified_by_certificate_id ||
          certificate.id == matched&.id
      end
      @active_team_members = @project.active_team_members.to_a
      @claim_recipient = if @claim.imported_by&.active?
        @claim.imported_by
      elsif @claim.cash_flow&.owner&.active?
        @claim.cash_flow.owner
      else
        @active_team_members.first
      end
    end

    def new
      @cash_flow = editable_cash_flow
      reference = next_reference_date
      @claim = @cash_flow.progress_claims.new(
        number: next_claim_number, reference_date: reference,
        payment_due_on: reference + 21.days, origin: "generated"
      )
      @line_rows = build_line_rows(@claim, {})
    end

    def edit
      @cash_flow = editable_cash_flow
      @claim = @project.progress_claims.find(params[:id])
      unless @claim.editable?
        return redirect_to project_progress_claim_path(@project, @claim),
                           alert: "Only draft generated progress claims can be edited."
      end
      @line_rows = build_line_rows(@claim, {})
    end

    def generate
      @cash_flow = editable_cash_flow
      @claim = @cash_flow.progress_claims.new(
        claim_header_params.merge(origin: "generated", imported_by: Current.user)
      )
      submitted = line_submissions
      @line_rows = build_line_rows(@claim, submitted)
      if save_generated_claim(@claim, @line_rows, submitted)
        audit!(@claim, :created, metadata: { number: @claim.number,
                                             this_month_claim_cents: @claim.this_month_claim_cents })
        redirect_to project_progress_claim_path(@project, @claim),
                    notice: "Progress Claim No. #{@claim.number} saved as a draft — review it, then press " \
                            "Submit to client to send it to the client and apply it to the forecast."
      else
        render :new, status: :unprocessable_entity
      end
    end

    def update
      @cash_flow = editable_cash_flow
      @claim = @project.progress_claims.find(params[:id])
      unless @claim.editable?
        return redirect_to project_progress_claim_path(@project, @claim),
                           alert: "Only draft generated progress claims can be edited."
      end
      @claim.assign_attributes(claim_header_params)
      submitted = line_submissions
      @line_rows = build_line_rows(@claim, submitted)
      if save_generated_claim(@claim, @line_rows, submitted)
        audit!(@claim, :updated, metadata: { number: @claim.number,
                                             this_month_claim_cents: @claim.this_month_claim_cents })
        redirect_to project_progress_claim_path(@project, @claim),
                    notice: "Progress Claim No. #{@claim.number} updated."
      else
        render :edit, status: :unprocessable_entity
      end
    end

    def issue
      claim = @project.progress_claims.find(params[:id])
      notice = nil
      @project.with_lock do
        claim.reload
        if claim.confirmed?
          notice = "Progress Claim No. #{claim.number} is already issued."
        else
          claim.update!(confirmed_at: Time.current, issued_at: Time.current)
          certificate = @project.payment_certificates.confirmed.latest_first.to_a
                               .find { |cert| claim.covered_by_certificate?(cert) }
          if certificate
            claim.update!(certified_at: Time.current, certified_by_certificate: certificate)
            AuditEvent.record!(auditable: claim, kind: "certified", metadata: {
              number: claim.number, certificate_number: certificate.number
            })
          end
          audit!(claim, :issued, metadata: { number: claim.number,
                                             this_month_claim_cents: claim.this_month_claim_cents })
          clients = @project.active_clients.pluck(:username)
          recipient = clients.any? ? " to #{clients.to_sentence}" : ""
          notice = "Progress Claim No. #{claim.number} submitted#{recipient}"
          unless claim.certified?
            notice += " and applied to the forecast: #{money(claim.matched_this_month_cents)} uncertified will " \
                      "reduce forecast from #{claim.claim_month.strftime('%b %Y')} forward."
          end
        end
      end
      redirect_to project_progress_claim_path(@project, claim), notice: "#{notice}."
    end

    def document
      claim = @project.progress_claims.find(params[:id])
      return deny_unsubmitted_claim if hidden_draft_from_client?(claim)

      send_data ProgressClaimReport.new(@project, claim).render,
                filename: "progress-claim-#{claim.number}.pdf", type: "application/pdf", disposition: "inline"
    end

    def create
      upload = params[:document]
      unless upload.respond_to?(:original_filename) && File.extname(upload.original_filename.to_s).casecmp(".xlsx").zero?
        return redirect_to project_payment_certificates_path(@project, anchor: "progress-claims"),
                           alert: "Upload the progress claim as an XLSX workbook."
      end

      claim = nil
      @project.with_lock do
        claim = ProgressClaimImporter.from_xlsx(upload.path, project: @project, imported_by: Current.user,
                                                source_filename: upload.original_filename.to_s)
        claim.document.attach(io: File.open(upload.path, "rb"), filename: upload.original_filename.to_s,
                              content_type: "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet")
        audit!(claim, :created, metadata: {
          number: claim.number,
          this_month_claim_cents: claim.this_month_claim_cents
        })
      end

      redirect_to project_progress_claim_path(@project, claim),
                  notice: "Progress Claim No. #{claim.number} saved as a draft — review the matched trades and " \
                          "forecast reduction, then confirm to apply it."
    rescue ProgressClaimImporter::Error => e
      redirect_to project_payment_certificates_path(@project, anchor: "progress-claims"), alert: e.message
    rescue ActiveRecord::RecordInvalid => e
      redirect_to project_payment_certificates_path(@project, anchor: "progress-claims"),
                           alert: e.record.errors.full_messages.to_sentence
    end

    def confirm
      claim = @project.progress_claims.find(params[:id])
      notice = nil

      @project.with_lock do
        claim.reload
        if claim.confirmed?
          notice = "Progress Claim No. #{claim.number} is already confirmed."
        else
          claim.update!(confirmed_at: Time.current,
                        **(claim.generated? ? { issued_at: Time.current } : {}))
          certificate = @project.payment_certificates.confirmed.latest_first.to_a
                               .find { |cert| claim.covered_by_certificate?(cert) }
          if certificate
            claim.update!(certified_at: Time.current, certified_by_certificate: certificate)
            AuditEvent.record!(auditable: claim, kind: "certified", metadata: {
              number: claim.number,
              certificate_number: certificate.number
            })
          end
          audit!(claim, claim.generated? ? :issued : :confirmed, metadata: {
            number: claim.number,
            this_month_claim_cents: claim.this_month_claim_cents
          })
          notice = if claim.certified?
            "Progress Claim No. #{claim.number} is already covered by Payment Schedule No. " \
              "#{claim.certified_by_certificate.number}; no forecast reduction applied."
          else
            "Progress Claim No. #{claim.number} applied — #{money(claim.matched_this_month_cents)} uncertified " \
              "will reduce the forecast from #{claim.claim_month.strftime('%b %Y')} forward until its payment " \
              "certificate is confirmed."
          end
        end
      end

      redirect_to project_progress_claim_path(@project, claim), notice: notice
    end

    def destroy
      claim = @project.progress_claims.find(params[:id])
      notice = nil

      @project.with_lock do
        claim.reload

        label = claim.label
        draft = claim.draft?
        certified = claim.certified?
        audit!(claim, :deleted, metadata: {
          number: claim.number,
          this_month_claim_cents: claim.this_month_claim_cents
        })
        claim.destroy
        notice = if draft
          "#{label} draft discarded — nothing was applied to the forecast."
        elsif certified
          "#{label} removed."
        else
          "#{label} removed — the forecast is back to the previous position."
        end
      end

      redirect_to project_payment_certificates_path(@project, anchor: "progress-claims"), notice: notice
    end

    private

    def require_organization
      return if current_organization

      redirect_to admin_root_path, alert: "Projects belong to an organization."
    end

    def set_project
      @project = accessible_projects.find(params[:project_id])
    end

    def load_active_clients
      @active_clients = @project.active_clients.to_a
    end

    def require_claim_manager
      return unless Current.user.client?

      redirect_to project_payment_certificates_path(@project, anchor: "progress-claims"),
                  alert: "Clients have read-only access — only members and admins can create, edit or submit progress claims."
    end

    def hidden_draft_from_client?(claim)
      Current.user.client? && !claim.confirmed?
    end

    def deny_unsubmitted_claim
      redirect_to project_payment_certificates_path(@project, anchor: "progress-claims"),
                  alert: "That progress claim has not been submitted yet."
    end

    def editable_cash_flow
      Current.cash_flow || visible_cash_flows(@project).ordered.first
    end

    def ensure_editable_cash_flow
      @cash_flow = editable_cash_flow
      return if @cash_flow

      redirect_to new_project_cash_flow_path(@project),
                  alert: "Create a cash flow first to generate a progress claim."
    end

    def next_claim_number
      (@cash_flow.progress_claims.maximum(:number) || 0) + 1
    end

    def next_reference_date
      latest = @cash_flow.progress_claims.latest_first.first
      latest ? (latest.reference_date.beginning_of_month >> 1).end_of_month : Date.current.end_of_month
    end

    def claim_header_params
      params.require(:progress_claim).permit(:number, :reference_date, :payment_due_on)
    end

    def line_submissions
      raw = params[:lines]
      raw.respond_to?(:to_unsafe_h) ? raw.to_unsafe_h : {}
    end

    # Builds one row per trade and approved variation with previous-approved
    # figures carried from the latest issued/confirmed claim for this cash flow.
    def build_line_rows(claim, submitted)
      previous_claim = previous_claim_for(claim)
      previous_lines = previous_claim ? previous_claim.lines.ordered.to_a : []
      existing_lines = claim.persisted? ? claim.lines.ordered.to_a : []
      month = (claim.reference_date || Date.current).beginning_of_month
      forecast = CashFlowForecast.new(@project).call
      forecast_rows = forecast.rows.index_by { |row| row.trade.id }
      rows = []

      @cash_flow.trades.includes(:trade_discipline, :trade_costs).to_a
                  .sort_by { |t| [ t.trade_discipline.position, t.trade_discipline.name, t.position, t.name ] }
                  .each do |trade|
        key = trade.id.to_s
        previous_line = previous_lines.find { |line| line.trade_id == trade.id }
        existing_line = existing_lines.find { |line| line.trade_id == trade.id }
        summary_row = forecast_rows[trade.id]
        summary_amount = summary_row ? summary_row.forecast.fetch(month, 0).to_i : 0
        rows << build_line_row(
          key: key, section: "contract", description: trade.name, code: trade.code,
          contract_sum_cents: trade.budget_cents || trade.total_cents,
          previous_cents: previous_line&.claimed_to_date_cents.to_i,
          default_this_month_cents: existing_line&.this_month_claim_cents || summary_amount,
          submitted: submitted[key]
        )
      end

      @cash_flow.project_variations.ordered.each do |variation|
        key = "variation-#{variation.id}"
        previous_line = previous_lines.find { |line| line.section == "variation" && line.description == variation.description }
        existing_line = existing_lines.find { |line| line.section == "variation" && line.description == variation.description }
        summary_amount = variation.month_series(@cash_flow.calendar).fetch(month, 0).to_i
        rows << build_line_row(
          key: key, section: "variation", description: variation.description, code: "VAR",
          contract_sum_cents: variation.amount_cents,
          previous_cents: previous_line&.claimed_to_date_cents.to_i,
          default_this_month_cents: existing_line&.this_month_claim_cents || summary_amount,
          submitted: submitted[key]
        )
      end
      rows.each_with_index { |row, index| row[:position] = index }
      rows
    end

    def build_line_row(key:, section:, description:, code:, contract_sum_cents:, previous_cents:,
                       default_this_month_cents:, submitted:)
      raw_amount = submitted.is_a?(Hash) ? submitted["this_month_claim"] : nil
      if raw_amount.nil?
        cents = default_this_month_cents.to_i
      else
        cents = MoneySplitter.to_cents(raw_amount)
      end
      error = nil
      if cents.nil?
        error = "Claim amount could not be read — enter a number such as 25,000."
        cents = 0
        raw_amount = ""
      end
      claimed_to_date = previous_cents.to_i + cents
      contract = contract_sum_cents.to_i
      percent = contract.zero? ? 0 : (claimed_to_date.to_d / contract * 100).round(2)
      comments = submitted.is_a?(Hash) ? submitted["comments"].to_s.strip.presence : nil
      {
        key: key, section: section, description: description, code: code,
        contract_sum_cents: contract, previously_approved_cents: previous_cents.to_i,
        percent_claimed: percent, claimed_to_date_cents: claimed_to_date,
        this_month_claim_cents: cents, comments: comments,
        amount_input: raw_amount, error: error
      }
    end

    def previous_claim_for(claim)
      scope = @cash_flow.progress_claims.confirmed
      scope = scope.where.not(id: claim.id) if claim.id
      scope = scope.where("reference_date < ?", claim.reference_date) if claim.reference_date.present?
      scope.latest_first.first
    end

    def save_generated_claim(claim, rows, submitted)
      errors = rows.filter_map { |row| "#{row[:description]}: #{row[:error]}" if row[:error] }
      if errors.any?
        errors.each { |message| claim.errors.add(:base, message) }
        return false
      end

      trade_rows = rows.select { |row| row[:section] == "contract" }
      variation_rows = rows.select { |row| row[:section] == "variation" }
      claim.contract_works_cents = trade_rows.sum { |row| row[:contract_sum_cents] }
      claim.variations_cents = variation_rows.sum { |row| row[:contract_sum_cents] }
      claim.contract_total_cents = claim.contract_works_cents + claim.variations_cents
      claim.claimed_to_date_cents = rows.sum { |row| row[:claimed_to_date_cents] }
      claim.previously_approved_cents = rows.sum { |row| row[:previously_approved_cents] }
      claim.this_month_claim_cents = rows.sum { |row| row[:this_month_claim_cents] }

      claim.transaction do
        claim.save!
        claim.lines.destroy_all if claim.persisted?
        rows.each do |row|
          claim.lines.create!(
            trade_id: row[:section] == "contract" ? row[:key].to_i : nil,
            section: row[:section], code: row[:code], description: row[:description],
            position: row[:position], percent_claimed: row[:percent_claimed],
            contract_sum_cents: row[:contract_sum_cents],
            claimed_to_date_cents: row[:claimed_to_date_cents],
            previously_approved_cents: row[:previously_approved_cents],
            this_month_claim_cents: row[:this_month_claim_cents], comments: row[:comments]
          )
        end
      end
      true
    rescue ActiveRecord::RecordInvalid => e
      claim.errors.add(:base, e.record.errors.full_messages.to_sentence)
      false
    end

    def money(cents)
      Money.new(cents.to_i, @project.money_currency).format
    end
  end
end
