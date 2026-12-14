# frozen_string_literal: true

require "test_helper"

class ProjectCalendarTest < ActiveSupport::TestCase
  setup do
    @project = Project.create!(organization: organizations(:acme), name: "Calendar test")
    @calendar = ProjectCalendar.new(@project)
  end

  test "a five-day week skips weekends" do
    friday = Date.new(2027, 3, 5)
    assert_equal Date.new(2027, 3, 8), @calendar.add_working_days(friday, 1)
    assert_equal Date.new(2027, 3, 12), @calendar.add_working_days(friday, 5)
  end

  test "adding days goes backwards for a negative count" do
    monday = Date.new(2027, 3, 8)
    assert_equal Date.new(2027, 3, 5), @calendar.add_working_days(monday, -1)
  end

  test "project holidays are not working days" do
    friday = Date.new(2027, 3, 5)
    @project.project_holidays.create!(occurs_on: Date.new(2027, 3, 8), name: "Public holiday")
    calendar = ProjectCalendar.new(@project.reload)

    assert_equal Date.new(2027, 3, 9), calendar.add_working_days(friday, 1)
    assert_not calendar.working_day?(Date.new(2027, 3, 8))
  end

  test "a six-day project works Saturdays" do
    @project.update!(working_days: [ 1, 2, 3, 4, 5, 6 ])
    friday = Date.new(2027, 3, 5)

    assert_equal Date.new(2027, 3, 6), ProjectCalendar.new(@project).add_working_days(friday, 1)
  end

  test "working days between dates includes both ends" do
    monday = Date.new(2027, 3, 8)
    friday = Date.new(2027, 3, 12)
    # Mon–Fri is five days; Sat/Sun inside the range are not counted.
    assert_equal 5, @calendar.working_days_between(monday, friday)
    assert_equal 10, @calendar.working_days_between(monday, friday + 7)
    assert_equal 0, @calendar.working_days_between(friday, monday)
  end

  test "months between two dates, inclusive" do
    months = @calendar.months_between(Date.new(2027, 1, 15), Date.new(2027, 4, 2))
    assert_equal [ Date.new(2027, 1, 1), Date.new(2027, 2, 1), Date.new(2027, 3, 1), Date.new(2027, 4, 1) ], months
  end

  test "month offset counts whole months" do
    assert_equal 3, @calendar.month_offset(Date.new(2027, 1, 20), Date.new(2027, 4, 2))
    assert_equal(-2, @calendar.month_offset(Date.new(2027, 4, 2), Date.new(2027, 2, 20)))
  end
end
