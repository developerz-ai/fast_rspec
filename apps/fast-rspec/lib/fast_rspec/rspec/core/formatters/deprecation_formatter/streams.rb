# frozen_string_literal: true

module RSpec
  module Core
    module Formatters
      class DeprecationFormatter
        # For `config.raise_errors_for_deprecations!`.
        class RaiseErrorStream
          def puts(message)
            raise DeprecationError, message
          end

          def summarize(summary_stream, deprecation_count)
            summary_stream.puts "\n#{Helpers.pluralize(deprecation_count, 'deprecation')} found."
          end
        end

        # For `--deprecation-out FILE`.
        class FileStream
          def initialize(file)
            @file = file
            # Other processes may be appending to the same file.
            @file.sync = true
          end

          def puts(*)
            @file.puts(*)
          end

          def summarize(summary_stream, deprecation_count)
            path = @file.respond_to?(:path) ? @file.path : @file.inspect
            summary_stream.puts "\n#{Helpers.pluralize(deprecation_count, 'deprecation')} logged to #{path}"
            puts RAISE_ERROR_CONFIG_NOTICE
          end
        end
      end
    end
  end
end
