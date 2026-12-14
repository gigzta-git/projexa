# frozen_string_literal: true

require "test_helper"

# A programme import gives trades their dates from the schedule: activities are read,
# matched to trades by name, and each matched trade takes the span of its activities.
class ProgrammeImportTest < ActiveSupport::TestCase
  setup do
    @project = Project.create!(organization: organizations(:acme), name: "Programme #{SecureRandom.hex(3)}")
    @structure = @project.trade_disciplines.find_by(code: "structure")
    @earthworks = @project.trade_disciplines.find_by(code: "excavation-and-shoring")

    @earthworks.trades.create!(name: "Excavation", starts_on: Date.new(2026, 1, 1), finishes_on: Date.new(2026, 1, 31))
    @earthworks.trades.create!(name: "Piling and Shotcrete", starts_on: Date.new(2026, 1, 1),
                               finishes_on: Date.new(2026, 1, 31))
    @structure.trades.create!(name: "Formwork", starts_on: Date.new(2026, 1, 1), finishes_on: Date.new(2026, 1, 31))
  end

  def import_file
    ProgrammeImport.from_file(Rails.root.join("test/fixtures/files/programme.xml"), project: @project)
  end

  test "MSPDI XML is read into activities with their own ids and dates" do
    result = import_file

    assert_equal 5, result.activities
    assert_equal 5, @project.activities.count
    piling = @project.activities.find_by(name: "Piling and Shotcrete Package")
    assert_equal Date.new(2026, 6, 18), piling.starts_on
    assert_equal Date.new(2026, 9, 4), piling.finishes_on
    assert_equal 2, piling.outline_level
    assert_equal 100, piling.percent_complete
    assert @project.activities.find_by(name: "Excavation and Shoring").summary
  end

  test "matching trades take their dates from the linked activities" do
    result = import_file

    excavation = @project.trades.find_by(name: "Excavation")
    assert_equal Date.new(2026, 9, 7), excavation.starts_on
    assert_equal Date.new(2027, 1, 29), excavation.finishes_on
    assert excavation.programme_dated?

    piling = @project.trades.find_by(name: "Piling and Shotcrete")
    assert_equal Date.new(2026, 6, 18), piling.starts_on, "matched to 'Piling and Shotcrete Package'"
    assert_equal Date.new(2026, 9, 4), piling.finishes_on

    assert_equal 3, result.dated_trades
    assert_equal Date.new(2026, 6, 18), @project.starts_on
  end

  test "a one-word trade matches exactly, never by containment" do
    import_file

    formwork = @project.trades.find_by(name: "Formwork")

    assert_equal [ "Formwork" ], formwork.activities.pluck(:name),
                 "a single word is too little to match 'Formwork Level 2 poured ahead of program'"
    assert_equal Date.new(2027, 2, 25), formwork.starts_on
  end

  test "re-importing refreshes the activities instead of duplicating them" do
    import_file
    first = @project.activities.count
    links = TradeActivity.joins(:trade).where(trades: { trade_discipline_id: @project.trade_disciplines.select(:id) }).count

    import_file

    assert_equal first, @project.reload.activities.count
    assert_equal links, TradeActivity.joins(:trade)
                                      .where(trades: { trade_discipline_id: @project.trade_disciplines.select(:id) }).count
  end

  test "a manual link is never overwritten by an import" do
    manual = @project.trades.find_by(name: "Formwork")
    activity = @project.activities.create!(name: "Level 4 FRP", starts_on: Date.new(2027, 3, 1),
                                           finishes_on: Date.new(2027, 4, 30), outline_level: 3)
    manual.trade_activities.create!(activity: activity, origin: "manual")
    manual.apply_programme_dates!

    import_file

    assert_equal [ activity.id ], manual.reload.activities.pluck(:id)
    assert_equal Date.new(2027, 3, 1), manual.starts_on
  end

  test "a keyword pattern dates trades whose names differ from the activities" do
    formwork = @project.trades.find_by(name: "Formwork")
    formwork.update!(activity_pattern: "formwork")
    @project.activities.create!(name: "FRP Level 4", starts_on: Date.new(2027, 3, 1),
                                finishes_on: Date.new(2027, 4, 30), outline_level: 3)

    import_file

    assert formwork.reload.programme_dated?, "the pattern found both Formwork rows"
    assert_equal Date.new(2027, 1, 4), formwork.starts_on
    assert_equal Date.new(2027, 5, 31), formwork.finishes_on
  end

  test "a re-import refreshes its own links when a pattern is added" do
    excavation = @project.trades.find_by(name: "Excavation")
    import_file
    assert_equal 1, excavation.reload.activities.count

    excavation.update!(activity_pattern: "excavation")
    import_file

    assert_equal 1, excavation.reload.activities.count, "re-linked, not duplicated"
    assert_equal Date.new(2026, 9, 7), excavation.starts_on
  end

  test "the printed programme's rows are read by column position" do
    text = <<~TEXT
      \s ID     Task Name                        Dur           Start          Finish             % Complete
      \s  1     KEY PROJECT MILESTONES          761 d      Tue 4/11/25    Wed 13/12/28        0%
      \s  4        Piling Start                 0d        Mon 15/06/26    Mon 15/06/26      100%
      \s149           SHORING                   56 d      Thu 18/06/26     Fri 4/09/26       100%
      \s157           BULK EXCAVATION           93 d      Mon 7/09/26      Fri 29/01/27       34%
    TEXT

    rows = ProgrammeImport.new(project: @project, format: :pdf).send(:parse_pdf_text, text)

    assert_equal 4, rows.size
    assert_equal "SHORING", rows[2][:name]
    assert_equal Date.new(2026, 6, 18), rows[2][:starts_on]
    assert_equal 56, rows[2][:duration_days]
    assert_equal 34, rows[3][:percent_complete].to_i
    assert rows[1][:milestone], "a zero-day line is a milestone"
  end

  test "imported activities can give a trade a span from several of them" do
    trade = @project.trades.find_by(name: "Formwork")
    a = @project.activities.create!(name: "FRP Level 3", starts_on: Date.new(2027, 2, 1),
                                    finishes_on: Date.new(2027, 3, 31), outline_level: 3)
    b = @project.activities.create!(name: "FRP Level 4", starts_on: Date.new(2027, 3, 15),
                                    finishes_on: Date.new(2027, 5, 20), outline_level: 3)
    trade.trade_activities.create!(activity: a)
    trade.trade_activities.create!(activity: b)

    assert trade.apply_programme_dates!
    assert_equal Date.new(2027, 2, 1), trade.starts_on
    assert_equal Date.new(2027, 5, 20), trade.finishes_on
  end
end

class ActivityMatchingTest < ActiveSupport::TestCase
  test "names are compared without accents or punctuation" do
    assert_equal "facade top down", Activity.normalise("FAÇADE - top down")
    assert_equal "piling and shotcrete", Activity.normalise(" Piling & Shotcrete ")
  end

  test "a keyword pattern matches any activity whose name contains it" do
    project = Project.create!(organization: organizations(:acme), name: "Pattern #{SecureRandom.hex(3)}")
    trade = project.trade_disciplines.find_by(code: "structure").trades.create!(
      name: "Formwork / Jump form", activity_pattern: "formwork, FRP"
    )
    project.activities.create!(name: "FRP Level 4", starts_on: Date.new(2027, 3, 1),
                               finishes_on: Date.new(2027, 4, 30), outline_level: 3)
    project.activities.create!(name: "Painting", starts_on: Date.new(2027, 6, 1),
                               finishes_on: Date.new(2027, 7, 31), outline_level: 3)

    importer = ProgrammeImport.new(project: project, format: :xml)
    importer.import_rows([])

    assert_equal [ "FRP Level 4" ], trade.reload.activities.pluck(:name)
    assert_equal Date.new(2027, 3, 1), trade.starts_on
  end
end
