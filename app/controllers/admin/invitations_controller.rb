# frozen_string_literal: true

module Admin
  # Bringing a teammate in without inventing a password for them: the account is
  # created pending, the email carries the only link that activates it.
  class InvitationsController < BaseController
    before_action :require_company_admin
    before_action :require_verified_email!, only: :create

    def new
      @invitation = current_organization.users.new(role: :member)
    end

    def create
      email = params.dig(:user, :email).to_s.strip.downcase
      if email.blank?
        return redirect_to new_admin_invitation_path, alert: "An email address is needed to invite someone."
      end

      # The link in the email is the whole invitation, so creating the account
      # without being able to send it would leave someone stuck and tell the admin
      # it worked. Say so instead.
      unless Projexa::MailSettings.configured?
        return redirect_to new_admin_invitation_path,
                           alert: "Invitations can't be sent yet — email isn't set up for this " \
                                  "installation, so nothing was created. An administrator needs to " \
                                  "add SMTP_USER and SMTP_PASSWORD, then try again."
      end

      organization = current_organization
      if (existing = organization.users.where("lower(email) = ?", email).first)
        # They haven't accepted yet, so "invite" means exactly one thing: send it
        # again. Refusing here was how a lost invitation became a dead end.
        if existing.invited?
          existing.send_invitation!(invited_by: Current.user)
          return redirect_to admin_users_path, notice: "Invitation re-sent to #{existing.email}."
        end

        return redirect_to admin_users_path,
                           alert: "#{email} is already part of #{organization.name} — they can reset " \
                                  "their password from the sign-in page."
      end

      user = organization.users.new(
        email: email,
        username: unique_username(email),
        role: requested_role,
        invited_at: Time.current
      )

      if user.save
        # invited_at is already set for the record; send the mail it stands for.
        InvitationMailer.invite(user, invited_by: Current.user).deliver_later
        redirect_to admin_users_path, notice: "Invitation sent to #{email}."
      else
        render :new, status: :unprocessable_entity
      end
    end

    private

    def requested_role
      requested = params.dig(:user, :role).to_s
      %w[admin member client].include?(requested) ? requested : "member"
    end

    # A starting username from the email, made unique against the organization.
    def unique_username(email)
      base = email.split("@").first.to_s.gsub(/[^a-zA-Z0-9_.]/, "")[0, 16].presence || "invitee"
      candidate = base
      n = 1
      while current_organization.users.where("lower(username) = ?", candidate.downcase).exists?
        n += 1
        candidate = "#{base}#{n}"
      end
      candidate
    end
  end
end
