# frozen_string_literal: true

module Admin
  # The trade's own costed, dated activities: they split the trade's total (never
  # going over it) and set its dates. Clients see them read-only, like the trade.
  class TradeActivitiesController < BaseController
    include LoadsTradePage

    skip_before_action :require_staff
    before_action :require_organization
    before_action :require_project_member_or_staff
    before_action :set_project
    before_action :set_trade
    before_action :set_activity, only: %i[ edit update destroy ]
    before_action :set_return_to, only: %i[ edit update ]
    before_action :require_project_editor

    def create
      @trade_activity = @trade.trade_activities.new(activity_params)
      if assign_amount(@trade_activity) && @trade_activity.save
        audit!(@trade_activity, :created)
        redirect_to after_change_path, notice: "Activity '#{@trade_activity.name}' added."
      else
        redirect_to return_path_with_open_trade(safe_return_to || project_trade_disciplines_path(@project)),
                    alert: @trade_activity.errors.full_messages.to_sentence
      end
    end

    def update
      inline_dates = params[:inline_dates].to_s == "1"
      @trade_activity.assign_attributes(activity_params)
      amount_supplied = params[:trade_activity]&.key?(:amount)
      if amount_supplied && !assign_amount(@trade_activity)
        if inline_dates
          redirect_to return_path_with_open_trade(safe_return_to || project_trade_disciplines_path(@project)),
                      alert: @trade_activity.errors.full_messages.to_sentence
        else
          render :edit, status: :unprocessable_entity
        end
        return
      end

      if @trade_activity.save
        audit!(@trade_activity, :updated)
        redirect_to after_change_path, notice: "Activity '#{@trade_activity.name}' updated."
      elsif inline_dates
        redirect_to return_path_with_open_trade(safe_return_to || project_trade_disciplines_path(@project)),
                    alert: @trade_activity.errors.full_messages.to_sentence
      else
        render :edit, status: :unprocessable_entity
      end
    end

    def destroy
      name = @trade_activity.name
      audit!(@trade_activity, :deleted)
      @trade_activity.destroy!
      redirect_to after_change_path, notice: "Activity '#{name}' removed."
    end

    # When the trade already has activities, the upload opens on its own screen so
    # the existing rows can be locked before choosing the new breakdown.
    def import_form
      @trade_activities = @trade.trade_activities.order(:starts_on, :id).to_a
      @return_to = safe_return_to
    end

    # Replace this trade's unlocked activities from an XLSX spreadsheet: valid rows
    # are imported; locked activities are kept; invalid / over-total rows reported.
    def import
      upload = params[:file]
      unless upload.respond_to?(:original_filename) && File.extname(upload.original_filename.to_s).downcase == ".xlsx"
        redirect_to import_return_path, alert: "Upload the trade breakdown spreadsheet as an .xlsx file."
        return
      end

      overwrite_all = params[:overwrite_all].to_s == "1"
      keep_ids = overwrite_all ? [] : Array(params[:keep_activity_ids]).map(&:to_i)
      result = TradeActivityImporter.call(path: upload.path, trade: @trade, keep_activity_ids: keep_ids)
      if result.imported_count.positive?
        result.activities.each do |activity|
          audit!(activity, :created, metadata: { imported: true, source_filename: upload.original_filename.to_s })
        end
        notice = "Imported #{result.imported_count} #{'activity'.pluralize(result.imported_count)} for '#{@trade.name}'"
        notice += " — kept #{result.kept_count} locked" if result.kept_count.positive?
        notice += " — replaced #{result.replaced_count} existing" if result.replaced_count.positive?
        flash[:alert] = rejected_summary(result.rejected) if result.rejected.any?
        redirect_to import_return_path, notice: "#{notice}."
      else
        message = if result.rejected.any?
                    "No valid activities were imported. #{rejected_summary(result.rejected)}"
        else
                    "The spreadsheet has no activity rows."
        end
        redirect_to import_return_path, alert: message
      end
    rescue TradeActivityImporter::Error => e
      redirect_to import_return_path, alert: e.message
    end

    private

    def require_organization
      return if current_organization

      redirect_to admin_root_path, alert: "Projects belong to an organization."
    end

    def set_project
      @project = accessible_projects.find(params[:project_id])
    end

    def set_trade
      @trade = @project.trades.find(params[:trade_id])
    end

    def set_activity
      @trade_activity = @trade.trade_activities.find(params[:id])
    end

    def set_return_to
      @return_to = safe_return_to
    end

    # Where the change goes back to: the list the user opened the activity from
    # (discipline / trade disciplines) when it sent a return_to, otherwise the trade.
    def after_change_path
      path = safe_return_to || project_trade_disciplines_path(@project)
      return_path_with_open_trade(path)
    end

    def import_return_path
      return_path_with_open_trade(safe_return_to || project_trade_disciplines_path(@project))
    end

    def rejected_summary(rejected)
      listed = rejected.map do |entry|
        "Row #{entry[:row]} (#{entry[:activity]}): #{entry[:message]}"
      end
      "#{rejected.size} #{'row'.pluralize(rejected.size)} rejected — #{listed.join('; ')}"
    end

    # Returning to a trade list keeps that trade's activity panel expanded so
    # another activity can be added straight away.
    def return_path_with_open_trade(path)
      uri = URI.parse(path)
      query = Rack::Utils.parse_nested_query(uri.query)
      query["open_trade"] = @trade.id
      uri.query = query.to_query
      uri.to_s
    rescue URI::InvalidURIError
      path
    end

    # Only a local path from this app is accepted, so return_to cannot send the user
    # to another site.
    def safe_return_to
      path = params[:return_to].to_s
      return nil unless path.start_with?("/") && !path.start_with?("//") && !path.include?("\\")

      path
    end

    def activity_params
      params.require(:trade_activity).permit(:name, :starts_on, :finishes_on, :spread, :occurs_on)
    end

    # The form sends the cost as typed ("1,250,000"); parse it to cents here and let
    # the model validate it from there.
    def assign_amount(activity)
      raw = params.dig(:trade_activity, :amount)
      activity.amount = raw.to_s
      cents = MoneySplitter.to_cents(raw)
      if cents.nil?
        activity.errors.add(:base, "The cost could not be read — enter a number such as 1,250,000.")
        return false
      end

      activity.amount_cents = cents
      true
    end
  end
end
