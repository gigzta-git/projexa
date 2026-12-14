# frozen_string_literal: true

# Which hostnames Rails answers for, resolved in config/environments/production.rb
# while the application is still booting — so it is plain Ruby, required by hand,
# and must not depend on anything being autoloaded yet.
#
# A bare string in `config.hosts` matches only that exact host, so a site that
# redirects apex → www (or the reverse) is blocked with a 403 on the host the
# browser lands on. Each name therefore contributes itself and its subdomain form.
module ProjexaConfig
  class AllowedHosts
    def self.call(env: ENV) = new(env: env).to_a

    def initialize(env: ENV)
      @env = env
    end

    def to_a
      names = [ primary, *extra ].compact.map { |host| normalise(host) }.reject(&:empty?)

      (names + names.map { |host| ".#{base_domain(host)}" } + [ ".onrender.com" ]).uniq
    end

    private

    attr_reader :env

    # Where the app thinks it lives: links in emails, and the host it answers for.
    def primary
      present(env["APP_HOST"]) || present(env["RENDER_EXTERNAL_HOSTNAME"]) || "localhost"
    end

    def extra
      env["ALLOWED_HOSTS"].to_s.split(",").map(&:strip).reject(&:empty?)
    end

    # "https://www.example.com:443/" → "www.example.com"
    def normalise(host)
      host.to_s.strip.sub(%r{\Ahttps?://}, "").split("/").first.to_s.split(":").first.to_s.downcase
    end

    # The domain a subdomain belongs to: "www.example.com" → "example.com", so the
    # dot-form accepts both apex and www.
    def base_domain(host)
      host.start_with?("www.") ? host.delete_prefix("www.") : host
    end

    def present(value) = value.to_s.strip.empty? ? nil : value
  end
end
