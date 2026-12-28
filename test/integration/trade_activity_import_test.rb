# frozen_string_literal: true

require "test_helper"

# Uploading a one-trade activities spreadsheet from the expanded trade on Trade
# disciplines: valid rows replace the trade's activities and rejected rows show.
class TradeActivityImportTest < ActionDispatch::IntegrationTest
  setup do
    sign_in_as users(:admin_user)
    @project = Project.create!(organization: organizations(:acme), name: "Activity upload #{SecureRandom.hex(3)}")
    @discipline = @project.trade_disciplines.find_by(code: "structure")
    @trade = @discipline.trades.create!(name: "Formwork", starts_on: Date.new(2027, 1, 4),
                                        finishes_on: Date.new(2027, 3, 31))
    @trade.set_cost!(amount_cents: 600_000_00, spread: "even")
    @trade.trade_activities.create!(name: "Old activity", amount_cents: 100_000_00,
                                    starts_on: Date.new(2027, 1, 4), finishes_on: Date.new(2027, 1, 31),
                                    spread: "even")
  end

  test "a trade with existing activities opens the trade breakdown upload on its own screen" do
    get project_trade_disciplines_path(@project, open_trade: @trade.id)

    assert_response :success
    assert_select "a[title='Upload trade breakdown'][aria-label='Upload trade breakdown']"
    assert_select "form[action=?]", import_project_trade_activities_path(@project, @trade), count: 0

    get new_import_project_trade_activities_path(@project, @trade, return_to: project_trade_disciplines_path(@project))
    assert_response :success
    assert_select "h1", text: "Upload trade breakdown"
    assert_select "form[action=?][enctype=?]", import_project_trade_activities_path(@project, @trade), "multipart/form-data"
    assert_select "input[type='file'][name='file'][accept='.xlsx']"
    assert_select "input[type='checkbox'][name='keep_activity_ids[]'][value=?]", @trade.trade_activities.sole.id
    assert_select "input[type='checkbox'][name='overwrite_all'][value='1']"
    assert_select "input[type='submit'][value='Upload trade breakdown']"
    assert_select "form[data-controller~='import-progress'] [role='progressbar']"
  end

  test "a trade with no activities uploads its first trade breakdown inline" do
    @trade.trade_activities.destroy_all
    get project_trade_disciplines_path(@project, open_trade: @trade.id)

    assert_response :success
    assert_select "form[action=?][enctype=?]", import_project_trade_activities_path(@project, @trade), "multipart/form-data"
    assert_select "input[type='file'][name='file'][accept='.xlsx']"
    assert_select "details#trade-upload-breakdown-#{@trade.id} form[action=?]", import_project_trade_activities_path(@project, @trade)
    assert_select "button[data-details-toggle-id-value=?][data-details-toggle-close-id-value=?]",
                  "trade-add-activity-#{@trade.id}", "trade-upload-breakdown-#{@trade.id}"
    assert_select "button[data-details-toggle-id-value=?][data-details-toggle-close-id-value=?]",
                  "trade-upload-breakdown-#{@trade.id}", "trade-add-activity-#{@trade.id}"
    assert_select "details#trade-upload-breakdown-#{@trade.id} button", text: "Close"
    assert_select "details#trade-add-activity-#{@trade.id} button", text: "Close"
    assert_select "input[type='checkbox'][name='keep_activity_ids[]']", count: 0
    assert_select "input[type='checkbox'][name='overwrite_all']", count: 0
    assert_select "input[type='submit'][value='Upload trade breakdown']"
  end

  test "uploading a trade breakdown removes previously linked programme activities" do
    programme = @project.activities.create!(name: "FRP Pour 1 - Lower", starts_on: Date.new(2027, 3, 23),
                                            finishes_on: Date.new(2027, 4, 7), outline_level: 2)
    @trade.activity_links.create!(activity: programme, origin: "manual")
    file = Rack::Test::UploadedFile.new(Rails.root.join("test/fixtures/files/trade-activities.xlsx"),
                                        "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet")
    post import_project_trade_activities_path(@project, @trade), params: {
      file: file, overwrite_all: "1", return_to: project_trade_disciplines_path(@project)
    }

    assert_redirected_to project_trade_disciplines_path(@project, open_trade: @trade.id)
    assert_empty @trade.reload.activity_links
    assert_equal [ "Levels 1-2", "No dates yet", "Levels 3" ], @trade.trade_activities.order(:id).pluck(:name)
  end

  test "locked activities are kept while unlocked activities are replaced" do
    locked = @trade.trade_activities.create!(name: "Retained", amount_cents: 50_000_00,
                                             starts_on: Date.new(2027, 2, 1), finishes_on: Date.new(2027, 3, 31),
                                             spread: "even")
    file = Rack::Test::UploadedFile.new(Rails.root.join("test/fixtures/files/trade-activities.xlsx"),
                                        "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet")
    post import_project_trade_activities_path(@project, @trade), params: {
      file: file, keep_activity_ids: [ locked.id ], return_to: project_trade_disciplines_path(@project)
    }

    assert_redirected_to project_trade_disciplines_path(@project, open_trade: @trade.id)
    assert_match(/kept 1 locked/, flash[:notice])
    assert_match(/replaced 1 existing/, flash[:notice])
    assert_equal [ "Retained", "Levels 1-2", "No dates yet", "Levels 3" ], @trade.reload.trade_activities.order(:id).pluck(:name)
    assert_equal 600_000_00, @trade.total_cents
  end

  test "choosing overwrite all replaces locked activities too" do
    locked = @trade.trade_activities.create!(name: "Retained", amount_cents: 50_000_00,
                                             starts_on: Date.new(2027, 2, 1), finishes_on: Date.new(2027, 3, 31),
                                             spread: "even")
    file = Rack::Test::UploadedFile.new(Rails.root.join("test/fixtures/files/trade-activities.xlsx"),
                                        "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet")
    post import_project_trade_activities_path(@project, @trade), params: {
      file: file, keep_activity_ids: [ locked.id ], overwrite_all: "1",
      return_to: project_trade_disciplines_path(@project)
    }

    assert_redirected_to project_trade_disciplines_path(@project, open_trade: @trade.id)
    assert_match(/replaced 2 existing/, flash[:notice])
    assert_equal [ "Levels 1-2", "No dates yet", "Levels 3" ], @trade.reload.trade_activities.order(:id).pluck(:name)
  end

  test "uploading a spreadsheet replaces activities, imports valid rows and reports rejected rows" do
    file = Rack::Test::UploadedFile.new(Rails.root.join("test/fixtures/files/trade-activities.xlsx"),
                                        "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet")
    post import_project_trade_activities_path(@project, @trade), params: {
      file: file, return_to: project_trade_disciplines_path(@project)
    }

    assert_redirected_to project_trade_disciplines_path(@project, open_trade: @trade.id)
    assert_match(/Imported 3 activities/, flash[:notice])
    assert_match(/2 rows rejected/, flash[:alert])
    assert_match(/Row 4 \(Bad cost\)/, flash[:alert])
    assert_match(/Row 5 \(Too big\)/, flash[:alert])
    assert_equal [ "Levels 1-2", "No dates yet", "Levels 3" ], @trade.trade_activities.order(:id).pluck(:name)
    assert_equal 600_000_00, @trade.reload.total_cents
  end

  test "rejects a file that is not an xlsx workbook" do
    file = Rack::Test::UploadedFile.new(Rails.root.join("test/fixtures/files/test.txt"), "text/plain")
    post import_project_trade_activities_path(@project, @trade), params: { file: file }

    assert_redirected_to project_trade_disciplines_path(@project, open_trade: @trade.id)
    assert_match(/xlsx/, flash[:alert])
    assert_equal [ "Old activity" ], @trade.trade_activities.pluck(:name)
  end
end
