# frozen_string_literal: true

require "test_helper"
require "base64"

# The public DoshDeck landing page and its early-access interest form.
class LandingPageTest < ActionDispatch::IntegrationTest
  setup do
    ActionMailer::Base.deliveries.clear
  end

  def altcha_payload
    get altcha_challenge_path
    assert_response :success
    challenge = Altcha::V2::Challenge.from_h(JSON.parse(response.body))
    solution = Altcha::V2.solve_challenge(challenge)
    Base64.strict_encode64(Altcha::V2::Payload.new(challenge: challenge, solution: solution).to_json)
  end

  test "visitors see the DoshDeck landing page with sign in and interest form" do
    get root_path

    assert_response :success
    assert_select "title", text: /DoshDeck — Cash Flow Forecasting/
    assert_select "meta[name='robots'][content='index, follow']"
    assert_select "meta[name='description'][content*='cash-flow forecasting software for construction project teams']"
    assert_select "meta[name='keywords'][content*='cashflow tool']"
    assert_select "link[rel='canonical'][href='https://www.doshdeck.com/']"
    assert_select "meta[property='og:title'][content*='DoshDeck']"
    assert_select "meta[property='og:description'][content*='cash-flow forecasting']"
    assert_select "meta[property='og:url'][content='https://www.doshdeck.com/']"
    assert_select "meta[property='og:image'][content='https://www.doshdeck.com/og-image.png']"
    assert_select "meta[name='twitter:card'][content='summary_large_image']"
    assert_select "script[type='application/ld+json']", count: 1
    data = JSON.parse(css_select("script[type='application/ld+json']").first.text)
    graph = data["@graph"].index_by { |node| node["@type"] }
    assert_equal "DoshDeck", graph.dig("SoftwareApplication", "name")
    assert_equal "FinanceApplication", graph.dig("SoftwareApplication", "applicationCategory")
    assert_equal 7, graph.dig("FAQPage", "mainEntity").size
    assert_equal "https://www.doshdeck.com/", graph.dig("WebSite", "url")
    assert_select "h2", text: /Cash flow forecasting questions/
    assert_select "#faq details", count: 7
    assert File.exist?(Rails.root.join("public/og-image.png"))
    assert_select "h1", text: /Forecast the cash flow/
    assert_select "a[href=?]", sign_in_path, minimum: 1
    assert_select "footer a[href=?]", sign_up_path, text: "Create an account"
    assert_select "[data-controller='landing-demo']"
    assert_select "button.landing-dot", count: 7
    assert_select "button[aria-label='Show Summary screen'][aria-selected='true']"
    assert_select "article.landing-screen.is-active[aria-hidden='false']", count: 1
    assert_select "form[action=?]", interests_path do
      assert_select "input[name='interest[name]']"
      assert_select "input[name='interest[email]']"
      assert_select "input[name='interest[organization]']"
      assert_select "input[name='interest[role]']"
      assert_select "textarea[name='interest[message]']"
      assert_select "div.honeypot-field input[name='website']"
      assert_select "altcha-widget[challenge=?]", altcha_challenge_path
    end
  end

  test "submitting interest saves the lead and emails DoshDeck" do
    with_env("INTEREST_EMAIL" => nil, "CONTACT_EMAIL" => "doshdeck@gmail.com") do
      payload = altcha_payload
      assert_difference -> { Interest.count }, 1 do
        post interests_path, params: { interest: {
          name: "Pat Smith", email: "pat@example.com", organization: "Smith Builders",
          role: "Project manager", message: "Three commercial projects"
        }, altcha: payload }
      end
    end

    assert_redirected_to root_path(anchor: "interest")
    assert_match(/your interest has been sent/i, flash[:notice])
    interest = Interest.last
    assert_equal "Pat Smith", interest.name
    assert_equal "pat@example.com", interest.email
    assert_equal "Smith Builders", interest.organization

    mail = ActionMailer::Base.deliveries.last
    assert mail, "expected an interest notification email"
    assert_equal [ "doshdeck@gmail.com" ], mail.to
    assert_equal [ "pat@example.com" ], mail.reply_to
    assert_match(/New DoshDeck interest: Pat Smith/, mail.subject)
    assert_match(/Smith Builders/, mail.body.encoded)
  end

  test "an invalid interest form re-renders the landing page with errors" do
    payload = altcha_payload
    assert_no_difference -> { Interest.count } do
      post interests_path, params: { interest: { name: "Pat", email: "not-an-email" }, altcha: payload }
    end

    assert_response :unprocessable_entity
    assert_select "[role='alert']", text: /Email/
    assert_select "form[action=?]", interests_path
  end

  test "the honeypot silently ignores a bot submission" do
    assert_no_difference -> { Interest.count } do
      post interests_path, params: { website: "https://spam.example", interest: {
        name: "Bot", email: "bot@example.com"
      } }
    end
    assert_redirected_to root_path(anchor: "interest")
    assert_empty ActionMailer::Base.deliveries
  end

  test "the ALTCHA challenge endpoint returns a fresh signed challenge" do
    get altcha_challenge_path
    assert_response :success
    assert_equal "application/json", response.media_type
    assert_equal "no-store", response.headers["Cache-Control"]
    body = JSON.parse(response.body)
    assert_equal "PBKDF2/SHA-256", body.dig("parameters", "algorithm")
    assert body["signature"].present?
  end

  test "a submission without a valid ALTCHA solution is rejected" do
    assert_no_difference -> { Interest.count } do
      post interests_path, params: { interest: { name: "No Bot", email: "nobot@example.com" } }
    end
    assert_response :unprocessable_entity
    assert_select "[role='alert']", text: /verification challenge/i
    assert_empty ActionMailer::Base.deliveries

    assert_no_difference -> { Interest.count } do
      post interests_path, params: { interest: { name: "Bad Bot", email: "badbot@example.com" }, altcha: "not-valid" }
    end
    assert_response :unprocessable_entity
    assert_empty ActionMailer::Base.deliveries
  end

  test "non-HTML requests to the public landing page return 406 without raising" do
    get root_path(format: :json)
    assert_response :not_acceptable

    get root_path, headers: { "Accept" => "application/json" }
    assert_response :not_acceptable

    get root_path, headers: { "Accept" => "*/*" }
    assert_response :success
  end

  test "the sitemap lists the public landing page and robots points to it" do
    get sitemap_path

    assert_response :success
    assert_equal "application/xml", response.media_type
    assert_includes response.body, "<loc>https://www.doshdeck.com/</loc>"
    assert_includes response.body, "<changefreq>weekly</changefreq>"
    assert_match(/<lastmod>\d{4}-\d{2}-\d{2}<\/lastmod>/, response.body)

    robots = File.read(Rails.root.join("public/robots.txt"))
    assert_includes robots, "Sitemap: https://www.doshdeck.com/sitemap.xml"
    assert_includes robots, "Disallow: /projects"
    refute_match(/^Disallow: \/\s*$/, robots)
  end
end
