# frozen_string_literal: true

require 'drb/drb'
require_relative 'base_bisect_formatter'

module RSpec
  module Core
    module Formatters
      # Used in the processes started by a bisect to talk to its server.
      class BisectDRbFormatter < BaseBisectFormatter
        def initialize(_output)
          config = RSpec.configuration
          @bisect_server = DRbObject.new_with_uri("druby://localhost:#{config.drb_port}")
          config.files_or_directories_to_run = @bisect_server.files_or_directories_to_run
          super(Set.new(@bisect_server.expected_failures))
        end

        def notify_results(results)
          @bisect_server.latest_run_results = results
        end
      end
    end
  end
end
