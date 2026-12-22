# frozen_string_literal: true

# Issues a fresh ALTCHA proof-of-work challenge for the public interest form.
class AltchaController < ApplicationController
  skip_before_action :authenticate, :store_location

  def challenge
    response.headers["Cache-Control"] = "no-store"
    render json: Projexa::Altcha.challenge
  end
end
