# frozen_string_literal: true

# Adds Pagy's `pagy` method to a controller. Index pages use it so a large org's
# history never loads (or renders) unbounded — see Pagy's initializer for the
# default page size.
module Paginatable
  extend ActiveSupport::Concern

  included do
    include Pagy::Method
  end
end
