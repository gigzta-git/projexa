# frozen_string_literal: true

require "test_helper"

# The public DoshDeck landing page and its early-access interest form.
class LandingPageTest < ActionDispatch::IntegrationTest
  setup do
    ActionMailer::Base.deliveries.clear
  end

  test "visitors see the DoshDeck landing page with sign in and interest form" do
    get root_path

    assert_response :success
    assert_select "title", text: /DoshDeck/
    assert_select "meta[name='robots']", count: 0
    assert_select "h1", text: /Know where the cash lands/
    assert_select "a[href=?]", sign_in_path, minimum: 1
    assert_select "a[href=?]", sign_up_path, count: 0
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
    end
  end

  test "submitting interest saves the lead and emails DoshDeck" do
    with_env("INTEREST_EMAIL" => nil, "CONTACT_EMAIL" => "doshdeck@gmail.com") do
      assert_difference -> { Interest.count }, 1 do
        post interests_path, params: { interest: {
          name: "Pat Smith", email: "pat@example.com", organization: "Smith Builders",
          role: "Project manager", message: "Three commercial projects"
        } }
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
    assert_no_difference -> { Interest.count } do
      post interests_path, params: { interest: { name: "Pat", email: "not-an-email" } }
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
end
