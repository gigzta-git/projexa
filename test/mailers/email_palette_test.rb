# frozen_string_literal: true

require "test_helper"

# Mail clients cannot read the CSS variables, so every email repeats the palette as
# literals. This pins them to app/assets/tailwind/application.css: navy band, teal
# action and links, slate ink, light page — and none of the previous product's colours.
class EmailPaletteTest < ActionMailer::TestCase
  PALETTE = {
    "navy (primary)" => "#14263D",
    "teal (accent)" => "#168C83",
    "teal ink (links)" => "#0F6F68",
    "body ink" => "#1F2D4A",
    "muted" => "#4A5568",
    "page background" => "#F3F4F8",
    "hairline" => "#C3CBD9"
  }.freeze

  # Palettes this project has left behind: the lime/forest original, and the pale
  # greys that failed contrast on white.
  RETIRED = %w[#C6F36B #1D3029 #14221A #111C19 #E8EDE7 #66756C #A8D94F #718096 #8995A5 #243447 #DFE5EC].freeze

  setup do
    @org = organizations(:acme)
    @admin = users(:admin_user)
    @invitee = User.new(email: "newcomer@example.com", username: "newcomer", role: :member,
                        organization: @org, invited_at: Time.current)
    @invitee.id = 7
  end

  def html_of(mail) = mail.html_part.body.decoded

  def emails
    {
      "invitation" => html_of(InvitationMailer.invite(@invitee, invited_by: @admin)),
      "email verification" => html_of(UserMailer.with(user: @admin).email_verification),
      "password reset" => html_of(UserMailer.with(user: @admin).password_reset)
    }
  end

  test "every email carries the app's palette" do
    emails.each do |name, html|
      PALETTE.each do |label, hex|
        assert_includes html.upcase, hex, "the #{name} email is missing #{label} (#{hex})"
      end
    end
  end

  test "no email carries the retired palette" do
    emails.each do |name, html|
      RETIRED.each do |hex|
        assert_not_includes html.upcase, hex, "the #{name} email still uses #{hex}"
      end
    end
  end

  test "a primary action is teal with light text, never a filled navy button" do
    invitation = emails["invitation"]

    assert_match(/background-color: #168C83; color: #FFFFFF;/, invitation,
                 "the call to action should be teal with white text")
  end
end
