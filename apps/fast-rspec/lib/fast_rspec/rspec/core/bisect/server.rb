# frozen_string_literal: true

require 'drb/drb'
require 'drb/acl'
require_relative 'utilities'

module RSpec
  module Core
    module Bisect
      # Exchanges ids and results with the processes started by ShellRunner. They connect
      # through BisectDRbFormatter.
      class Server
        LOCAL_ONLY = %w[deny all allow localhost allow 127.0.0.1 allow ::1].freeze

        # Set for the next run and read by it, except for the results, which it sets.
        attr_accessor :expected_failures, :files_or_directories_to_run, :latest_run_results

        def self.run
          server = new
          server.start
          yield server
        ensure
          server.stop
        end

        # The block runs the suite and returns its output.
        def capture_run_results(files_or_directories_to_run = [], expected_failures = [])
          self.expected_failures = expected_failures
          self.files_or_directories_to_run = files_or_directories_to_run
          self.latest_run_results = nil
          output = yield

          if latest_run_results.nil? || latest_run_results.all_example_ids.empty?
            raise BisectFailedError.for_failed_spec_run(output)
          end

          latest_run_results
        end

        def start
          DRb.install_acl(ACL.new(LOCAL_ONLY))
          @drb = DRb.start_service(nil, self)
        end

        def stop
          @drb.stop_service
        end

        def drb_port
          @drb_port ||= Integer(@drb.uri[/\d+$/])
        end
      end
    end
  end
end
