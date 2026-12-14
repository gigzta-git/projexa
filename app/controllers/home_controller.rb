class HomeController < ApplicationController
  # The front door: whoever is signed in goes straight to where they belong — the
  # project they were last working in, or their landing page. Visitors sign in.
  def index
    return redirect_to sign_in_path if Current.user.nil?

    redirect_to home_path_for(Current.user)
  end
end
