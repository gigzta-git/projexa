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

    def show
      @claim = @project.progress_claims.find(params[:id])
      @lines = @claim.lines.ordered.includes(:trade)
      @result = CashFlowForecast.new(@project).call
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
          claim.update!(confirmed_at: Time.current)
          certificate = @project.payment_certificates.confirmed.latest_first.to_a
                               .find { |cert| claim.covered_by_certificate?(cert) }
          if certificate
            claim.update!(certified_at: Time.current, certified_by_certificate: certificate)
            AuditEvent.record!(auditable: claim, kind: "certified", metadata: {
              number: claim.number,
              certificate_number: certificate.number
            })
          end
          audit!(claim, :confirmed, metadata: {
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
      refusal = nil

      @project.with_lock do
        claim.reload
        if Current.user.client? && !client_owns_draft?(claim)
          refusal = "Only an organization admin can remove a confirmed progress claim — " \
                    "clients can discard the drafts they uploaded."
          next
        end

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

      if refusal
        redirect_to project_progress_claim_path(@project, claim), alert: refusal
      else
        redirect_to project_payment_certificates_path(@project, anchor: "progress-claims"), notice: notice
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

    def client_owns_draft?(claim)
      claim.draft? && claim.imported_by_id == Current.user.id
    end
  end
end
