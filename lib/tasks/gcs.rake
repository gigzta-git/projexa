# frozen_string_literal: true

namespace :gcs do
  desc "Apply the bucket CORS rule from config/gcs_cors.json (needs storage.buckets.get and update)"
  task cors: :environment do
    require "google/cloud/storage"

    begin
      bucket_name = Util::StorageBucket.name!
    rescue Util::StorageBucket::MissingError => e
      abort e.message
    end

    storage = Google::Cloud::Storage.new(
      project_id: ENV.fetch("GCS_PROJECT", nil),
      credentials: Util::StorageCredentialResolver.call
    )

    begin
      bucket = storage.bucket(bucket_name)
      raise "Bucket #{bucket_name.inspect} not found" if bucket.nil?

      bucket.cors do |cors|
        cors.clear
        Util::GcsCors.rules.each do |rule|
          cors.add_rule rule[:origin], rule[:method],
                        headers: rule[:response_header], max_age: rule[:max_age_seconds]
        end
      end
    rescue Google::Cloud::PermissionDeniedError => e
      abort <<~MESSAGE
        Cannot write the CORS rule on #{bucket_name}:
          #{e.message.lines.first.strip}

        Applying it needs storage.buckets.get to read the rule and storage.buckets.update to write
        it. The app's own service account is not granted either, so apply config/gcs_cors.json from
        the Google Cloud console (Cloud Storage > #{bucket_name} > Configuration) or run this task
        with a credential that has those permissions. Whatever you do, verify the result from
        anywhere with: bin/rails gcs:cors:check
      MESSAGE
    end

    puts "Applied CORS to bucket #{bucket_name}:"
    bucket.cors.each do |rule|
      puts "  origins: #{rule.origin.inspect}"
      puts "  methods: #{rule.methods.inspect}"
      puts "  headers: #{rule.headers.inspect}"
      puts "  max_age: #{rule.max_age}"
    end
  end

  desc "Verify the bucket CORS rule with a real browser preflight per origin (no bucket permission needed)"
  task "cors:check": :environment do
    begin
      bucket_name = Util::StorageBucket.name!
    rescue Util::StorageBucket::MissingError => e
      abort e.message
    end

    begin
      results = Util::GcsCors.check(bucket: bucket_name)
    rescue Util::GcsCors::PreflightError => e
      abort e.message
    end

    problems = results.flat_map do |origin, found|
      if found.empty?
        puts "#{origin}: ok"
        []
      else
        found.each { |problem| puts "FAIL #{problem}" }
        found
      end
    end

    if problems.any?
      abort <<~MESSAGE

        Direct uploads from the origin(s) above will be blocked by CORS before they leave the browser.
        The rule the repo expects is config/gcs_cors.json; apply it with `bin/rails gcs:cors` (or in
        the Google Cloud console) and run this check again.
      MESSAGE
    end

    puts "\nDirect uploads from all #{results.size} origin(s) pass a browser preflight on #{bucket_name}."
  end
end
