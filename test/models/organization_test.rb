# frozen_string_literal: true

require "test_helper"

# A tenant: a unique name, the timezone its screens render in, and its people.
class OrganizationTest < ActiveSupport::TestCase
  test "names are unique regardless of case" do
    duplicate = Organization.new(name: organizations(:acme).name.upcase)

    refute duplicate.valid?
    assert duplicate.errors[:name].any?
  end

  test "a name is required" do
    organization = Organization.new(name: "  ")

    refute organization.valid?
    assert organization.errors[:name].any?
  end

  test "the display timezone falls back to the default when blank or unknown" do
    organization = organizations(:acme)

    organization.time_zone = ""
    assert_equal Organization::DEFAULT_TIME_ZONE, organization.resolved_time_zone

    organization.time_zone = "Not/AZone"
    assert_equal Organization::DEFAULT_TIME_ZONE, organization.resolved_time_zone

    organization.time_zone = "Melbourne"
    assert_equal "Melbourne", organization.resolved_time_zone
  end

  test "removing the logo purges it on a successful save" do
    organization = organizations(:acme)
    organization.logo.attach(io: File.open(Rails.root.join("test/fixtures/files/small_image.png")),
                             filename: "logo.png", content_type: "image/png")

    organization.update!(remove_logo: "1")

    assert_not organization.reload.logo.attached?
  end

  test "a logo must be an accepted image type" do
    organization = organizations(:acme)
    organization.logo.attach(io: StringIO.new("not an image"), filename: "notes.txt", content_type: "text/plain")

    refute organization.valid?
    assert organization.errors[:logo].any?
  end

  test "deleting an organization takes its people with it" do
    organization = organizations(:globex)
    assert_difference -> { User.count }, -organization.users.count do
      organization.destroy
    end
  end
end
