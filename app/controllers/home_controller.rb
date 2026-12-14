class HomeController < ApplicationController
  # The signed-in landing: a way into the admin area for staff and into the
  # account screens for everyone else. Visitors are sent to sign in.
  def index
    redirect_to sign_in_path if Current.user.nil?
  end
end
