# Seeds are idempotent: running them twice keeps what is already there.
#
#   bin/rails db:seed
#
# A fresh install needs one account: the platform super admin, which belongs to no
# organization and creates nothing but other organizations' admins. Everything else
# starts at /sign_up, which creates an organization and its first admin.
#
# Credentials come from the environment so they can change without a deploy:
#
#   SUPER_ADMIN_USERNAME (default: "projexaadmin")
#   SUPER_ADMIN_EMAIL    (default: "projexaadmin@example.com")
#   SUPER_ADMIN_PASSWORD (default: "password")
#
# Set SEED_DEMO=1 for a second, ordinary organization with an admin and a member, so
# a fresh environment has something to sign in to for each role.
super_admin_username = ENV.fetch("SUPER_ADMIN_USERNAME", "projexaadmin")
super_admin = User.find_or_initialize_by(username: super_admin_username)
super_admin.email        = ENV.fetch("SUPER_ADMIN_EMAIL", "projexaadmin@example.com")
# Only set a password for a new account (or one without one): re-running seeds
# must not try to change an existing password, which needs the current one.
if super_admin.new_record? || super_admin.password_digest.blank?
  super_admin.password = ENV.fetch("SUPER_ADMIN_PASSWORD", "password")
  super_admin.password_confirmation = super_admin.password
end
super_admin.role         = :super_admin
super_admin.organization = nil
super_admin.save!
puts "Super admin ready: #{super_admin.username}"

if ENV["SEED_DEMO"] == "1"
  organization = Organization.find_or_create_by!(name: ENV.fetch("ORG_NAME", "Example Co"))
  organization.update!(time_zone: ENV.fetch("ORG_TIME_ZONE", Organization::DEFAULT_TIME_ZONE))

  admin_username = ENV.fetch("ORG_ADMIN_USERNAME", "admin")
  admin = User.find_or_initialize_by(username: admin_username)
  admin.email        = ENV.fetch("ORG_ADMIN_EMAIL", "admin@example.com")
  if admin.new_record? || admin.password_digest.blank?
    admin.password = ENV.fetch("ORG_ADMIN_PASSWORD", "password")
    admin.password_confirmation = admin.password
  end
  admin.role         = :admin
  admin.organization = organization
  admin.save!
  puts "Organization admin ready: #{admin.username} (#{organization.name})"

  member_username = ENV.fetch("ORG_MEMBER_USERNAME", "member")
  member = User.find_or_initialize_by(username: member_username)
  member.email        = ENV.fetch("ORG_MEMBER_EMAIL", "member@example.com")
  if member.new_record? || member.password_digest.blank?
    member.password = ENV.fetch("ORG_MEMBER_PASSWORD", "password")
    member.password_confirmation = member.password
  end
  member.role         = :member
  member.organization = organization
  member.save!
  puts "Organization member ready: #{member.username} (#{organization.name})"
end
