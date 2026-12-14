# frozen_string_literal: true

namespace :users do
  desc "List usernames that clash case-insensitively (each pair blocks saving either account)"
  task duplicate_usernames: :environment do
    duplicates = User.group("lower(username)").having("count(*) > 1").pluck(Arel.sql("lower(username)"))

    if duplicates.empty?
      puts "No clashing usernames."
      next
    end

    puts "#{duplicates.size} clashing username(s) — the uniqueness check ignores case, so"
    puts "saving either account reports \"already used by another account\":"
    duplicates.each do |name|
      accounts = User.where("lower(username) = ?", name).order(:id)
      puts "  #{name.inspect}: #{accounts.map { |u| "##{u.id} #{u.username.inspect} (#{u.organization&.name || 'no org'})" }.join(', ')}"
    end
    puts "\nFix by renaming one of each pair (and checking the evaluator expects the other)."
  end
end
