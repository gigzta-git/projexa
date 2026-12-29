# frozen_string_literal: true

module Admin
  # Payment schedules / certificates on a project. Importing one stores the certified
  # amounts as actuals the forecast is calculated from; every certificate is kept and
  # listed so the whole history stays visible, and import/removal is audited.
  class PaymentCertificatesController < BaseController
    skip_before_action :require_staff
    before_action :require_organization
    before_action :require_project_member_or_staff
    before_action :set_project

    def index
      @certificates = @project.payment_certificates.latest_first.includes(:imported_by).to_a
      @latest_confirmed = @certificates.find(&:confirmed?)
      claims = @project.progress_claims.latest_first.includes(:certified_by_certificate, :imported_by)
      claims = claims.confirmed if Current.user.client?
      @progress_claims = claims.to_a
      @progress_claim_options = @progress_claims.select(&:confirmed?)
      # Match each claim to its payment certificate: the certified one when linked,
      # then a certificate uploaded against the claim, otherwise the earliest
      # certificate whose number/reference date covers it (including drafts, so the
      # pairing is visible before confirmation).
      @matched_certificate_by_claim = @progress_claims.each_with_object({}) do |claim, matches|
        matches[claim.id] = if claim.certified_by_certificate
                              claim.certified_by_certificate
        elsif (explicit = @certificates.find { |certificate| certificate.progress_claim_id == claim.id })
                              explicit
        else
                              @certificates.reverse.find { |certificate| claim.covered_by_certificate?(certificate) }
        end
      end
      @claims_by_certificate = @progress_claims.group_by { |claim| @matched_certificate_by_claim[claim.id]&.id }
      @result = CashFlowForecast.new(@project).call
    end

    def show
      @certificate = @project.payment_certificates.find(params[:id])
      @linked_claim = @certificate.progress_claim
      @active_team_members = @project.active_team_members.to_a
      @certificate_recipient = if @linked_claim&.imported_by&.active?
        @linked_claim.imported_by
      elsif @certificate.cash_flow&.owner&.active?
        @certificate.cash_flow.owner
      else
        @active_team_members.first
      end
      @lines = @certificate.lines.ordered.includes(:trade)
      @latest = @project.payment_certificates.confirmed.latest_first.first
      @earlier = @certificate.confirmed? && @latest && @latest.id != @certificate.id
      @certified_claims = @project.progress_claims.where(certified_by_certificate_id: @certificate.id).order(:number)
      @prospective_claims = if @certificate.draft?
        @project.progress_claims.confirmed.uncertified.select { |claim| claim.covered_by_certificate?(@certificate) }
      else
        []
      end
    end

    def create
      upload = params[:document]
      unless upload.respond_to?(:original_filename) && File.extname(upload.original_filename.to_s).casecmp(".pdf").zero?
        return redirect_to project_payment_certificates_path(@project),
                           alert: "Upload the payment certificate as a PDF."
      end

      progress_claim = if params[:progress_claim_id].present?
        claim = @project.progress_claims.find_by(id: params[:progress_claim_id])
        if Current.user.client? && claim && !claim.confirmed?
          return redirect_to project_payment_certificates_path(@project, anchor: "progress-claims"),
                             alert: "That progress claim has not been submitted yet."
        end
        claim
      end

      certificate = nil
      @project.with_lock do
        certificate = PaymentCertificateImporter.from_pdf(upload.path, project: @project, imported_by: Current.user,
                                                          source_filename: upload.original_filename.to_s,
                                                          progress_claim: progress_claim)
        certificate.document.attach(io: File.open(upload.path, "rb"), filename: upload.original_filename.to_s,
                                    content_type: "application/pdf")
        audit!(certificate, :created, metadata: {
          number: certificate.number,
          assessed_cents: certificate.assessed_cents,
          assessed_to_date_cents: certificate.assessed_to_date_cents,
          progress_claim_id: progress_claim&.id,
          progress_claim_number: progress_claim&.number
        })
      end

      related = progress_claim ? " against Progress Claim No. #{progress_claim.number}" : ""
      redirect_to project_payment_certificate_path(@project, certificate),
                  notice: "Payment Schedule No. #{certificate.number} saved as a draft#{related} — review the report, " \
                          "then confirm the import to apply it to the forecast."
    rescue PaymentCertificateImporter::Error => e
      redirect_to project_payment_certificates_path(@project), alert: e.message
    rescue ActiveRecord::RecordInvalid => e
      redirect_to project_payment_certificates_path(@project), alert: e.record.errors.full_messages.to_sentence
    end

    # Applies a reviewed draft: from here on the certified actuals are in the forecast.
    def confirm
      certificate = @project.payment_certificates.find(params[:id])
      notice = nil

      @project.with_lock do
        certificate.reload
        if certificate.confirmed?
          notice = "Payment Schedule No. #{certificate.number} is already imported."
        else
          certificate.update!(confirmed_at: Time.current)
          certified_claims = ProgressClaim.certify_covered_by!(project: @project, certificate: certificate)
          audit!(certificate, :confirmed, metadata: {
            number: certificate.number,
            assessed_cents: certificate.assessed_cents,
            assessed_to_date_cents: certificate.assessed_to_date_cents
          })
          notice = "Payment Schedule No. #{certificate.number} imported — " \
                   "#{money(certificate.assessed_cents)} assessed this claim, " \
                   "#{money(certificate.assessed_to_date_cents)} certified to date. The forecast now reflects it."
          if certified_claims.any?
            notice += " Progress #{certified_claims.size == 1 ? 'claim' : 'claims'} " \
                      "#{certified_claims.map { |claim| "No. #{claim.number}" }.join(', ')} now certified."
          end
        end
      end

      redirect_to project_payment_certificate_path(@project, certificate), notice: notice
    end

    def destroy
      certificate = @project.payment_certificates.find(params[:id])
      notice = nil
      refusal = nil

      @project.with_lock do
        certificate.reload
        # A client may discard the draft they uploaded — never a confirmed certificate.
        if Current.user.client? && !client_owns_draft?(certificate)
          refusal = "Only an organization admin can remove a confirmed certificate — " \
                    "clients can discard the drafts they uploaded."
          next
        end

        label = certificate.label
        draft = certificate.draft?
        audit!(certificate, :deleted, metadata: {
          number: certificate.number,
          assessed_to_date_cents: certificate.assessed_to_date_cents
        })
        certificate.destroy
        released_claims = ProgressClaim.release_certificate!(certificate)
        left = @project.payment_certificates.confirmed.reload.any?
        notice = if draft
          "#{label} draft discarded — nothing was applied to the forecast."
        elsif left
          "#{label} removed — the forecast now uses the previous certificate."
        else
          "#{label} removed — the forecast is back to the plan and recorded delays."
        end
        if released_claims.any?
          notice += " Progress #{released_claims.size == 1 ? 'claim' : 'claims'} " \
                    "#{released_claims.map { |claim| "No. #{claim.number}" }.join(', ')} returned to uncertified."
        end
      end

      if refusal
        redirect_to project_payment_certificate_path(@project, certificate), alert: refusal
      else
        redirect_to project_payment_certificates_path(@project), notice: notice
      end
    end

    private

    def require_organization
      return if current_organization

      redirect_to admin_root_path, alert: "Projects belong to an organization."
    end

    def set_project
      @project = accessible_projects.find(params[:project_id])
    end

    def money(cents)
      Money.new(cents.to_i, @project.money_currency).format
    end

    def client_owns_draft?(certificate)
      certificate.draft? && certificate.imported_by_id == Current.user.id
    end
  end
end
