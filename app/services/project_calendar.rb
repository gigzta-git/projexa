# frozen_string_literal: true

# Working-day arithmetic for one project: which days are worked, and what "+5 days"
# means once weekends and the project's holidays are skipped.
class ProjectCalendar
  DEFAULT_WORKING_DAYS = [ 1, 2, 3, 4, 5 ].freeze # Mon–Fri, as Date#wday reports them

  attr_reader :working_days, :holidays

  def initialize(project)
    days = Array(project.working_days).map(&:to_i).uniq
    @working_days = days.presence || DEFAULT_WORKING_DAYS
    @holidays = project.project_holidays.pluck(:occurs_on).to_set
  end

  def working_day?(date)
    working_days.include?(date.wday) && !holidays.include?(date)
  end

  # Step forward (or back) by working days. A date that is itself a non-working day
  # is still the starting point: a trade that starts on a Saturday starts then.
  def add_working_days(date, count)
    count = count.to_i
    return date if count.zero?

    step = count.negative? ? -1 : 1
    remaining = count.abs
    current = date
    while remaining.positive?
      current += step
      remaining -= 1 if working_day?(current)
    end
    current
  end

  # Working days from `from` to `to`, inclusive of both ends.
  def working_days_between(from, to)
    return 0 if from.blank? || to.blank?
    return 0 if to < from

    (from..to).count { |date| working_day?(date) }
  end

  def month_of(date) = date.beginning_of_month

  # Number of working days in a calendar month (project working days and holidays).
  def working_days_in_month(month)
    first = month.beginning_of_month
    last = month.end_of_month
    (first..last).count { |date| working_day?(date) }
  end

  # Every month start between two dates, inclusive.
  def months_between(from, to)
    return [] if from.blank? || to.blank?
    return [] if to < from

    months = []
    cursor = month_of(from)
    last = month_of(to)
    while cursor <= last
      months << cursor
      cursor = (cursor >> 1)
    end
    months
  end

  # Month offset between two dates, in whole months of their month starts.
  def month_offset(from, to)
    return 0 if from.blank? || to.blank?

    (to.year * 12 + to.month) - (from.year * 12 + from.month)
  end
end
