class HomeController < ApplicationController
  skip_before_action :authenticate, only: :index

  # The front door: signed-in people go straight to where they belong — the
  # project they were last working in, or their landing page. Visitors see the
  # public CashPlaner landing page.
  def index
    if Current.user
      redirect_to home_path_for(Current.user)
    else
      @interest = Interest.new
      render :index
    end
  end
end
