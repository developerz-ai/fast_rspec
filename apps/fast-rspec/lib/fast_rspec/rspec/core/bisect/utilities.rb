# frozen_string_literal: true

module RSpec
  module Core
    # Finds the smallest set of examples that reproduces an order-dependent failure.
    module Bisect
      ExampleSetDescriptor = Struct.new(:all_example_ids, :failed_example_ids)

      class BisectFailedError < StandardError
        def self.for_failed_spec_run(spec_output)
          new("Failed to get results from the spec run. Spec run output:\n\n#{spec_output}")
        end
      end

      # Tells the formatter about events it has a method for.
      class Notifier
        def initialize(formatter)
          @formatter = formatter
        end

        def publish(event, *)
          return unless @formatter.respond_to?(event)

          @formatter.__send__(event, Notifications::CustomNotification.for(*))
        end
      end

      # Carries results from a forked run back to its parent.
      class Channel
        def initialize
          @read_io, @write_io = IO.pipe.each(&:binmode)
        end

        def send(message)
          packet = Marshal.dump(message)
          @write_io.write("#{packet.bytesize}\n#{packet}")
        end

        def receive
          size = Integer(@read_io.gets)
          # Written by our own child process.
          Marshal.load(@read_io.read(size)) # rubocop:disable Security/MarshalLoad
        end

        def close
          [@read_io, @write_io].each(&:close)
        end
      end
    end
  end
end
