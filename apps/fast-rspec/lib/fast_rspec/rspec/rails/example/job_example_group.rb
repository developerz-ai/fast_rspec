# frozen_string_literal: true

module RSpec
  module Rails
    # `type: :job`
    module JobExampleGroup
      if FeatureCheck.has_active_job?
        extend ActiveSupport::Concern
        include RailsExampleGroup
      end
    end
  end
end
