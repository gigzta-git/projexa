# frozen_string_literal: true

require "test_helper"

# Public legal and contact pages and the fixed landing footer that links to them.
class PublicPagesTest < ActionDispatch::IntegrationTest
  test "the landing page has a fixed footer with legal, contact and account links" do
    get root_path

    assert_response :success
    assert_select "footer.fixed.bottom-0", minimum: 1
    assert_select "footer", text: /© #{Time.current.year} DoshDeck/
    assert_select "footer a[href=?]", terms_path, text: "Terms"
    assert_select "footer a[href=?]", privacy_path, text: "Privacy"
    assert_select "footer a[href=?]", refunds_path, text: "Refunds"
    assert_select "footer a[href=?]", contact_path, text: "Contact"
    assert_select "footer a[href=?]", sign_in_path, text: "Sign in"
    assert_select "footer a[href=?]", sign_up_path, text: "Create an account"
  end

  test "public terms, privacy, refunds and contact pages render with SEO metadata" do
    {
      terms_path => [ "Terms of Service", "https://www.doshdeck.com/terms" ],
      privacy_path => [ "Privacy Policy", "https://www.doshdeck.com/privacy" ],
      refunds_path => [ "Refunds", "https://www.doshdeck.com/refunds" ],
      contact_path => [ "Contact", "https://www.doshdeck.com/contact" ]
    }.each do |path, (heading, canonical)|
      get path
      assert_response :success
      assert_select "h1", text: heading
      assert_select "meta[name='robots'][content='index, follow']"
      assert_select "link[rel='canonical'][href=?]", canonical
    end
  end

  test "contact page links to email and the early-access form" do
    get contact_path

    assert_select "a[href='mailto:doshdeck@gmail.com']", minimum: 1
    assert_select "a[href=?]", root_path(anchor: "interest")
  end

  test "public legal and contact pages are in the sitemap" do
    get sitemap_path

    [ terms_path, privacy_path, refunds_path, contact_path ].each do |path|
      assert_includes response.body, "<loc>https://www.doshdeck.com#{path}</loc>"
    end
  end
end
