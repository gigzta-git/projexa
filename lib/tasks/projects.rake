# frozen_string_literal: true

namespace :projects do
  desc "Import a cash flow workbook: bin/rails 'projects:import[file.xlsx,Project name]' " \
       "(ORG_NAME=… to choose the organization)"
  task :import, [ :file, :name ] => :environment do |_task, args|
    file = args[:file].presence || ENV["FILE"].presence
    abort "Give the workbook: bin/rails 'projects:import[/path/to/cashflow.xlsx,Project name]'" if file.blank?
    abort "No such file: #{file}" unless File.exist?(file)

    org = Organization.find_by("lower(name) = ?", ENV.fetch("ORG_NAME", "Kyabra").downcase) ||
          Organization.create!(name: ENV.fetch("ORG_NAME", "Kyabra"))
    project_name = args[:name].presence || ENV.fetch("PROJECT_NAME", File.basename(file, ".*"))
    project = org.projects.find_or_create_by!(name: project_name)

    importer = TradeStructureImporter.from_xlsx(file, project: project)
    result = importer.result

    puts "Imported into #{org.name} / #{project.name}:"
    puts "  #{result.trades} trades across #{project.trade_disciplines.count} trade disciplines"
    puts "  #{result.costs} monthly amounts, total #{Money.new(project.total_cents, project.money_currency).format}"
  end
end
