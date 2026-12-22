# frozen_string_literal: true

module RSpec
  module Rails
    # `type: :model`
    module ModelExampleGroup
      extend ActiveSupport::Concern
      include RailsExampleGroup
    end
  end
end
