# Disable timezone awareness for :time columns → treat them as raw time-of-day
# This prevents the automatic offset shift (10–11 hours in your case)
ActiveRecord::Base.time_zone_aware_types -= [ :time, :timestamptz ]
